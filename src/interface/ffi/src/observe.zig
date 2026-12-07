// SPDX-License-Identifier: MPL-2.0
// Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
//
// observe v0: project upstream records into slot observations.
//
// This stage parses no prose and no deed. Its inputs are records other tools
// made (ultraplan §4.1, owner rulings of 2026-12-01):
// - reconcile-input/v0: docudactyl's docs-ingest bundle (file list and one
//   docmodel/v0 per prose file);
// - deed-facts/v0: fields read from the chora deed by scripts/deed-field.sh,
//   the estate's one shell reader for deeds (scripts/deed-facts.sh);
// - git-authors/v0: who committed to each file (scripts/git-authors.sh).
// A slot table, slot-table/v0, which is data, says which field of which
// record feeds which slot. Adding a slot is a table row, not code.
//
// Output is observations/v0: per slot, the observations found (value,
// surface, span, hash) and the gaps, a source the table names that the input
// does not provide, each with its reason. A gap is never filled by a guess.
//
// Slot classes are the reference's (src/core/Recon/Graph.idr, Kind and
// Scope); the table may use no other. Per-file slots expand to one slot per
// file, named "<slot>:<path>".
//
// Nothing here touches the filesystem or runs a process: callers pass bytes
// in and get bytes out, as in reconcile.zig. Output fields are in sorted key
// order with no whitespace; tests/observe_e2e.sh checks the result is JCS
// (RFC 8785) with hyperpolymath/ijson-jcs.

const std = @import("std");
const reconcile = @import("reconcile.zig");

pub const Error = error{ BadTable, BadInput } || reconcile.Error;

//------------------------------------------------------------------------------
// The slot table
//------------------------------------------------------------------------------

/// Kind and Scope mirror Recon.Graph's constructors, in the same order.
pub const Kind = enum { identity, licence, reference, symbol, claim, credit, authorship };
pub const Scope = enum { @"per-file", @"repo-wide" };

/// Comparison maps a slot may declare. The map is applied by the core, not
/// here; observe records which one the slot uses.
pub const Compare = enum { exact, casefold };

/// Where a source's values come from.
pub const From = enum {
    /// A deed field: `clause` (slash path, empty for the header) and `key`.
    deed,
    /// The title of one prose document, named by `path`.
    @"docmodel-title",
    /// The name half of the bundle's `owner/name`.
    @"repo-name",
    /// Each prose document's `attribution` entries (docudactyl#99).
    @"docmodel-attribution",
    /// Each file's git authors.
    @"git-authors",

    fn perFile(f: From) bool {
        return switch (f) {
            .@"docmodel-attribution", .@"git-authors" => true,
            .deed, .@"docmodel-title", .@"repo-name" => false,
        };
    }
};

pub const Source = struct {
    from: From,
    clause: ?[]const u8 = null,
    key: ?[]const u8 = null,
    path: ?[]const u8 = null,
};

pub const SlotDef = struct {
    name: []const u8,
    kind: Kind,
    scope: Scope,
    compare: Compare,
    /// One of the slot's own source kinds, or null: the authority comes from
    /// the table (and, later, the deed's anchor), never from observe.
    authority: ?From = null,
    sources: []const Source,
};

pub const Table = struct {
    schema: []const u8,
    slots: []const SlotDef,
};

fn optEql(a: ?[]const u8, b: ?[]const u8) bool {
    if (a == null or b == null) return a == null and b == null;
    return std.mem.eql(u8, a.?, b.?);
}

fn sameSource(a: Source, b: Source) bool {
    return a.from == b.from and optEql(a.clause, b.clause) and optEql(a.key, b.key) and optEql(a.path, b.path);
}

/// Parse and check a slot table. Fails closed on anything it cannot vouch for.
pub fn parseTable(arena: std.mem.Allocator, bytes: []const u8) Error!Table {
    const tb = std.json.parseFromSliceLeaky(Table, arena, bytes, .{
        .ignore_unknown_fields = false,
        .allocate = .alloc_always,
    }) catch return error.BadTable;
    if (!std.mem.eql(u8, tb.schema, "slot-table/v0")) return error.BadSchema;
    for (tb.slots, 0..) |s, i| {
        if (s.name.len == 0 or std.mem.indexOfScalar(u8, s.name, ':') != null) return error.BadTable;
        for (tb.slots[0..i]) |p| if (std.mem.eql(u8, p.name, s.name)) return error.BadTable;
        if (s.sources.len == 0) return error.BadTable;
        const per_file = s.scope == .@"per-file";
        for (s.sources, 0..) |src, j| {
            // The same source twice would record each observation twice.
            for (s.sources[0..j]) |q| if (sameSource(q, src)) return error.BadTable;
            // A per-file slot reads per-file sources only, and the reverse.
            if (src.from.perFile() != per_file) return error.BadTable;
            switch (src.from) {
                .deed => if (src.key == null or src.clause == null) return error.BadTable,
                .@"docmodel-title" => if (src.path == null) return error.BadTable,
                else => if (src.key != null or src.clause != null or src.path != null) return error.BadTable,
            }
        }
        if (s.authority) |a| {
            var named = false;
            for (s.sources) |src| named = named or src.from == a;
            if (!named) return error.BadTable;
        }
    }
    return tb;
}

//------------------------------------------------------------------------------
// Inputs other than the bundle
//------------------------------------------------------------------------------

pub const DeedFact = struct { clause: []const u8, key: []const u8, value: []const u8 };
pub const DeedFacts = struct {
    schema: []const u8,
    path: []const u8,
    sha256: []const u8,
    facts: []const DeedFact,
};

pub const FileAuthors = struct { path: []const u8, authors: []const []const u8 };
pub const GitAuthors = struct {
    schema: []const u8,
    rev: []const u8,
    files: []const FileAuthors,
};

/// Attribution entries as proposed in docudactyl#99. Read when present.
pub const AttributionEntry = struct {
    kind: []const u8,
    text: []const u8,
    span: ?reconcile.Span = null,
};

//------------------------------------------------------------------------------
// Output
//------------------------------------------------------------------------------

/// Output positions and spans: the same as reconcile's, with the fields
/// declared in sorted key order (col before line, end before start).
pub const PosOut = struct { col: u32, line: u32 };
pub const SpanOut = struct { end: PosOut, start: PosOut };

fn spanOut(s: ?reconcile.Span) ?SpanOut {
    const v = s orelse return null;
    return .{ .end = .{ .col = v.end.col, .line = v.end.line }, .start = .{ .col = v.start.col, .line = v.start.line } };
}

/// Fields are declared in sorted key order, so the stringified object is too.
pub const Observation = struct {
    hash: ?[]const u8,
    span: ?SpanOut,
    surface: []const u8,
    value: []const u8,
};

pub const Gap = struct {
    reason: []const u8,
    slot: []const u8,
    source: []const u8,
};

pub const SlotOut = struct {
    authority: ?[]const u8,
    compare: []const u8,
    kind: []const u8,
    name: []const u8,
    observations: []const Observation,
    scope: []const u8,
};

pub const Observations = struct {
    gaps: []const Gap,
    repo: []const u8,
    rev: []const u8,
    schema: []const u8 = "observations/v0",
    slots: []const SlotOut,
};

//------------------------------------------------------------------------------
// Projection
//------------------------------------------------------------------------------

const Ctx = struct {
    arena: std.mem.Allocator,
    bundle: reconcile.Bundle,
    /// Each docmodel's raw JSON object, for fields docmodel/v0 does not type
    /// (attribution). Keyed by path.
    raw_docs: std.StringHashMapUnmanaged(std.json.Value),
    deed: ?DeedFacts,
    authors: ?GitAuthors,
    gaps: std.ArrayList(Gap) = .empty,

    fn gap(c: *Ctx, slot: []const u8, source: []const u8, reason: []const u8) !void {
        try c.gaps.append(c.arena, .{ .reason = reason, .slot = slot, .source = source });
    }
};

fn hashOf(arena: std.mem.Allocator, algo: []const u8, h: []const u8) !?[]const u8 {
    if (h.len == 0) return null;
    return try std.fmt.allocPrint(arena, "{s}:{s}", .{ algo, h });
}

fn findDoc(docs: []const reconcile.DocModel, path: []const u8) ?reconcile.DocModel {
    for (docs) |d| if (std.mem.eql(u8, d.path, path)) return d;
    return null;
}

/// The span of the title: the level-0 heading whose text is the title.
fn titleSpan(d: reconcile.DocModel, title: []const u8) ?reconcile.Span {
    for (d.headings) |h| if (h.level == 0 and std.mem.eql(u8, h.text, title)) return h.span;
    return null;
}

fn repoWide(c: *Ctx, s: SlotDef, out: *std.ArrayList(Observation)) !void {
    for (s.sources) |src| switch (src.from) {
        .deed => {
            const label = try std.fmt.allocPrint(c.arena, "deed:{s}/{s}", .{ src.clause.?, src.key.? });
            const d = c.deed orelse {
                try c.gap(s.name, label, "no deed-facts input");
                continue;
            };
            var found = false;
            for (d.facts) |f| {
                if (!std.mem.eql(u8, f.clause, src.clause.?) or !std.mem.eql(u8, f.key, src.key.?)) continue;
                found = true;
                // deed-field.sh reports values, not spans: the span is null.
                try out.append(c.arena, .{ .hash = try hashOf(c.arena, "sha256", d.sha256), .span = null, .surface = d.path, .value = f.value });
            }
            if (!found) try c.gap(s.name, label, "the deed does not state this field");
        },
        .@"docmodel-title" => {
            const label = try std.fmt.allocPrint(c.arena, "docmodel-title:{s}", .{src.path.?});
            const d = findDoc(c.bundle.docs, src.path.?) orelse {
                try c.gap(s.name, label, "the bundle has no docmodel for this path");
                continue;
            };
            const title = d.title orelse {
                try c.gap(s.name, label, "the docmodel has no title");
                continue;
            };
            try out.append(c.arena, .{ .hash = try hashOf(c.arena, "sha256", d.sha256), .span = spanOut(titleSpan(d, title)), .surface = d.path, .value = title });
        },
        .@"repo-name" => {
            const r = c.bundle.repo;
            const slash = std.mem.lastIndexOfScalar(u8, r, '/') orelse return error.BadInput;
            try out.append(c.arena, .{ .hash = null, .span = null, .surface = try std.fmt.allocPrint(c.arena, "forge:{s}", .{r}), .value = r[slash + 1 ..] });
        },
        .@"docmodel-attribution", .@"git-authors" => unreachable, // parseTable keeps scopes apart
    };
}

/// One per-file slot per file any source speaks of, in path order.
fn perFile(c: *Ctx, s: SlotDef, slots: *std.ArrayList(SlotOut), authority: ?[]const u8) !void {
    var by_path: std.StringArrayHashMapUnmanaged(std.ArrayList(Observation)) = .empty;
    for (s.sources) |src| switch (src.from) {
        .@"docmodel-attribution" => {
            var any = false;
            for (c.bundle.docs) |d| {
                const raw = c.raw_docs.get(d.path) orelse continue;
                const field = raw.object.get("attribution") orelse continue;
                any = true;
                const entries = std.json.parseFromValueLeaky([]const AttributionEntry, c.arena, field, .{ .ignore_unknown_fields = true }) catch return error.BadInput;
                const gop = try by_path.getOrPut(c.arena, d.path);
                if (!gop.found_existing) gop.value_ptr.* = .empty;
                for (entries) |e| try gop.value_ptr.append(c.arena, .{ .hash = try hashOf(c.arena, "sha256", d.sha256), .span = spanOut(e.span), .surface = d.path, .value = e.text });
            }
            if (!any) try c.gap(s.name, "docmodel-attribution", "no docmodel carries an attribution field (docudactyl#99)");
        },
        .@"git-authors" => {
            const ga = c.authors orelse {
                try c.gap(s.name, "git-authors", "no git-authors input");
                continue;
            };
            for (ga.files) |f| {
                const gop = try by_path.getOrPut(c.arena, f.path);
                if (!gop.found_existing) gop.value_ptr.* = .empty;
                const surface = try std.fmt.allocPrint(c.arena, "git-log:{s}", .{f.path});
                for (f.authors) |a| try gop.value_ptr.append(c.arena, .{ .hash = try hashOf(c.arena, "git", ga.rev), .span = null, .surface = surface, .value = a });
            }
        },
        .deed, .@"docmodel-title", .@"repo-name" => unreachable,
    };
    const Sort = struct {
        keys: []const []const u8,
        pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
            return std.mem.lessThan(u8, ctx.keys[a], ctx.keys[b]);
        }
    };
    by_path.sort(Sort{ .keys = by_path.keys() });
    var it = by_path.iterator();
    while (it.next()) |kv| {
        try slots.append(c.arena, .{
            .authority = authority,
            .compare = @tagName(s.compare),
            .kind = @tagName(s.kind),
            .name = try std.fmt.allocPrint(c.arena, "{s}:{s}", .{ s.name, kv.key_ptr.* }),
            .observations = kv.value_ptr.items,
            .scope = @tagName(s.scope),
        });
    }
}

/// Project the inputs through the table. `deed_bytes` and `authors_bytes` may
/// be null; every source they would feed is then reported as a gap.
pub fn run(arena: std.mem.Allocator, table_bytes: []const u8, bundle_bytes: []const u8, deed_bytes: ?[]const u8, authors_bytes: ?[]const u8) Error![]u8 {
    const table = try parseTable(arena, table_bytes);
    const bundle = try reconcile.parseBundle(arena, bundle_bytes);

    var c: Ctx = .{ .arena = arena, .bundle = bundle, .raw_docs = .empty, .deed = null, .authors = null };
    const raw = try std.json.parseFromSliceLeaky(std.json.Value, arena, bundle_bytes, .{});
    const raw_docs = (raw.object.get("docs") orelse return error.BadInput).array.items;
    for (raw_docs) |d| {
        const p = (d.object.get("path") orelse return error.BadInput).string;
        try c.raw_docs.put(arena, p, d);
    }
    if (deed_bytes) |db| {
        const d = std.json.parseFromSliceLeaky(DeedFacts, arena, db, .{ .allocate = .alloc_always }) catch return error.BadInput;
        if (!std.mem.eql(u8, d.schema, "deed-facts/v0")) return error.BadSchema;
        c.deed = d;
    }
    if (authors_bytes) |ab| {
        const a = std.json.parseFromSliceLeaky(GitAuthors, arena, ab, .{ .allocate = .alloc_always }) catch return error.BadInput;
        if (!std.mem.eql(u8, a.schema, "git-authors/v0")) return error.BadSchema;
        if (!std.mem.eql(u8, a.rev, bundle.rev)) return error.BadInput; // one revision, or none
        c.authors = a;
    }

    var slots: std.ArrayList(SlotOut) = .empty;
    for (table.slots) |s| {
        const authority: ?[]const u8 = if (s.authority) |a| @tagName(a) else null;
        switch (s.scope) {
            .@"repo-wide" => {
                var obs: std.ArrayList(Observation) = .empty;
                try repoWide(&c, s, &obs);
                try slots.append(arena, .{
                    .authority = authority,
                    .compare = @tagName(s.compare),
                    .kind = @tagName(s.kind),
                    .name = s.name,
                    .observations = obs.items,
                    .scope = @tagName(s.scope),
                });
            },
            .@"per-file" => try perFile(&c, s, &slots, authority),
        }
    }
    const doc: Observations = .{ .gaps = c.gaps.items, .repo = bundle.repo, .rev = bundle.rev, .slots = slots.items };
    return std.json.Stringify.valueAlloc(arena, doc, .{});
}

//==============================================================================
// Tests
//==============================================================================

const t = std.testing;

const rev = "1111111111111111111111111111111111111111";

const bundle_json =
    \\{"schema":"reconcile-input/v0","repo":"o/recon","rev":"1111111111111111111111111111111111111111",
    \\ "files":["README.adoc","a.zig"],
    \\ "docs":[{"schema":"docmodel/v0","repo":"o/recon","rev":"1111111111111111111111111111111111111111",
    \\   "path":"README.adoc","format":"asciidoc","sha256":"aa","spdx":"CC-BY-SA-4.0","title":"Recon",
    \\   "headings":[{"level":0,"text":"Recon","id":null,"span":{"start":{"line":3,"col":1},"end":{"line":3,"col":8}}}],
    \\   "anchors":[],"links":[],"references":[]}]}
;

const table_json =
    \\{"schema":"slot-table/v0","slots":[
    \\ {"name":"identity.canonical-name","kind":"identity","scope":"repo-wide","compare":"casefold","authority":"deed",
    \\  "sources":[{"from":"deed","clause":"","key":"canonical-name"},{"from":"docmodel-title","path":"README.adoc"},{"from":"repo-name"}]},
    \\ {"name":"credit","kind":"credit","scope":"per-file","compare":"exact",
    \\  "sources":[{"from":"docmodel-attribution"},{"from":"git-authors"}]}]}
;

const deed_json =
    \\{"schema":"deed-facts/v0","path":"recon_chora.deed","sha256":"dd",
    \\ "facts":[{"clause":"","key":"canonical-name","value":"recon"}]}
;

const authors_json =
    \\{"schema":"git-authors/v0","rev":"1111111111111111111111111111111111111111",
    \\ "files":[{"path":"a.zig","authors":["A. Author"]},{"path":"README.adoc","authors":["A. Author","B. Other"]}]}
;

fn runT(arena: std.mem.Allocator, table: []const u8, bundle: []const u8, deed: ?[]const u8, authors: ?[]const u8) !std.json.Value {
    const out = try run(arena, table, bundle, deed, authors);
    return std.json.parseFromSliceLeaky(std.json.Value, arena, out, .{});
}

fn slotNamed(v: std.json.Value, name: []const u8) ?std.json.Value {
    for (v.object.get("slots").?.array.items) |s|
        if (std.mem.eql(u8, s.object.get("name").?.string, name)) return s;
    return null;
}

test "canonical name: one observation per source, with spans and hashes where they exist" {
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    const v = try runT(a.allocator(), table_json, bundle_json, deed_json, authors_json);
    const s = slotNamed(v, "identity.canonical-name").?;
    try t.expectEqualStrings("deed", s.object.get("authority").?.string);
    const obs = s.object.get("observations").?.array.items;
    try t.expectEqual(@as(usize, 3), obs.len);
    try t.expectEqualStrings("recon", obs[0].object.get("value").?.string);
    try t.expectEqualStrings("sha256:dd", obs[0].object.get("hash").?.string);
    try t.expectEqualStrings("Recon", obs[1].object.get("value").?.string);
    try t.expectEqual(@as(i64, 3), obs[1].object.get("span").?.object.get("start").?.object.get("line").?.integer);
    try t.expectEqualStrings("forge:o/recon", obs[2].object.get("surface").?.string);
    try t.expectEqualStrings("recon", obs[2].object.get("value").?.string);
}

test "per-file credit expands per file, in path order; the missing attribution is a gap" {
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    const v = try runT(a.allocator(), table_json, bundle_json, deed_json, authors_json);
    const r = slotNamed(v, "credit:README.adoc").?;
    try t.expectEqual(@as(usize, 2), r.object.get("observations").?.array.items.len);
    try t.expectEqualStrings("credit", r.object.get("kind").?.string);
    try t.expectEqualStrings("per-file", r.object.get("scope").?.string);
    try t.expect(slotNamed(v, "credit:a.zig") != null);
    const names = v.object.get("slots").?.array.items;
    try t.expectEqualStrings("credit:README.adoc", names[1].object.get("name").?.string);
    const gaps = v.object.get("gaps").?.array.items;
    try t.expectEqual(@as(usize, 1), gaps.len);
    try t.expectEqualStrings("docmodel-attribution", gaps[0].object.get("source").?.string);
}

test "attribution is read once docudactyl provides it" {
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    const with_attr = try std.mem.replaceOwned(u8, a.allocator(), bundle_json, "\"anchors\":[]",
        "\"attribution\":[{\"kind\":\"copyright\",\"text\":\"Copyright (c) A. Author\"}],\"anchors\":[]");
    const v = try runT(a.allocator(), table_json, with_attr, deed_json, null);
    const r = slotNamed(v, "credit:README.adoc").?;
    try t.expectEqualStrings("Copyright (c) A. Author", r.object.get("observations").?.array.items[0].object.get("value").?.string);
    const gaps = v.object.get("gaps").?.array.items;
    try t.expectEqual(@as(usize, 1), gaps.len);
    try t.expectEqualStrings("git-authors", gaps[0].object.get("source").?.string);
}

test "absent inputs are gaps, never guesses" {
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    const v = try runT(a.allocator(), table_json, bundle_json, null, null);
    const s = slotNamed(v, "identity.canonical-name").?;
    try t.expectEqual(@as(usize, 2), s.object.get("observations").?.array.items.len);
    try t.expectEqual(@as(usize, 3), v.object.get("gaps").?.array.items.len);
}

test "the table fails closed" {
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    const al = a.allocator();
    const bad = [_][]const u8{
        // unknown kind
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"vibe","scope":"repo-wide","compare":"exact","sources":[{"from":"repo-name"}]}]}
        ,
        // per-file slot reading a repo-wide source
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"credit","scope":"per-file","compare":"exact","sources":[{"from":"repo-name"}]}]}
        ,
        // repo-wide slot reading a per-file source (credit widened to the repo)
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"authorship","scope":"repo-wide","compare":"exact","sources":[{"from":"git-authors"}]}]}
        ,
        // authority that is not one of the slot's sources
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"identity","scope":"repo-wide","compare":"exact","authority":"deed","sources":[{"from":"repo-name"}]}]}
        ,
        // unknown field
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"identity","scope":"repo-wide","compare":"exact","sources":[{"from":"repo-name"}],"guess":true}]}
        ,
        // duplicate slot
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"identity","scope":"repo-wide","compare":"exact","sources":[{"from":"repo-name"}]},{"name":"x","kind":"identity","scope":"repo-wide","compare":"exact","sources":[{"from":"repo-name"}]}]}
        ,
        // deed source without a key
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"identity","scope":"repo-wide","compare":"exact","sources":[{"from":"deed","clause":""}]}]}
        ,
        // no sources
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"identity","scope":"repo-wide","compare":"exact","sources":[]}]}
        ,
        // the same source twice in one slot
        \\{"schema":"slot-table/v0","slots":[{"name":"x","kind":"identity","scope":"repo-wide","compare":"exact","sources":[{"from":"repo-name"},{"from":"repo-name"}]}]}
        ,
    };
    for (bad) |b| try t.expectError(error.BadTable, parseTable(al, b));
    try t.expectError(error.BadSchema, parseTable(al,
        \\{"schema":"slot-table/v9","slots":[]}
    ));
}

test "git authors must be for the bundle's revision" {
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    const other = try std.mem.replaceOwned(u8, a.allocator(), authors_json, rev, "2222222222222222222222222222222222222222");
    try t.expectError(error.BadInput, run(a.allocator(), table_json, bundle_json, null, other));
}

test "output keys are sorted and compact" {
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    const out = try run(a.allocator(), table_json, bundle_json, deed_json, authors_json);
    try t.expect(std.mem.startsWith(u8, out, "{\"gaps\":["));
    try t.expect(std.mem.indexOfScalar(u8, out, '\n') == null);
    try t.expect(std.mem.indexOf(u8, out, "\"schema\":\"observations/v0\",\"slots\":[") != null);
}

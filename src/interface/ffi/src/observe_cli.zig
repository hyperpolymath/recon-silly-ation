// SPDX-License-Identifier: MPL-2.0
// Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
//
// observe: command-line front end for observe v0.
//
//   observe --table SLOTS.json --bundle BUNDLE.json [--deed DEED-FACTS.json] [--authors GIT-AUTHORS.json]
//
// Projects docudactyl's reconcile-input/v0 bundle, deed facts and git
// authors through a slot-table/v0 into observations/v0 on stdout. A missing
// --deed or --authors makes every source it would feed a gap, never a guess.
// Exit 0 whenever it ran; exit 2 on a usage, read, parse or table error. It
// never writes to any file.

const std = @import("std");
const observe = @import("observe.zig");

const usage = "usage: observe --table SLOTS.json --bundle BUNDLE.json [--deed DEED-FACTS.json] [--authors GIT-AUTHORS.json]\n";
const max_input = 64 * 1024 * 1024;

fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    std.debug.print(fmt, args);
    std.process.exit(2);
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var paths = [_]?[]const u8{ null, null, null, null };
    const flags = [_][]const u8{ "--table", "--bundle", "--deed", "--authors" };
    var i: usize = 1;
    outer: while (i < args.len) : (i += 2) {
        if (i + 1 >= args.len) fail("{s}", .{usage});
        for (flags, 0..) |f, k| if (std.mem.eql(u8, args[i], f)) {
            if (paths[k] != null) fail("observe: {s} given twice\n", .{f});
            paths[k] = args[i + 1];
            continue :outer;
        };
        fail("{s}", .{usage});
    }

    const cwd = std.Io.Dir.cwd();
    var bytes = [_]?[]const u8{ null, null, null, null };
    for (paths, 0..) |p, k| if (p) |path| {
        bytes[k] = cwd.readFileAlloc(io, path, arena, .limited(max_input)) catch |e|
            fail("observe: cannot read {s}: {s}\n", .{ path, @errorName(e) });
    };
    const table = bytes[0] orelse fail("{s}", .{usage});
    const bundle = bytes[1] orelse fail("{s}", .{usage});

    const out = observe.run(arena, table, bundle, bytes[2], bytes[3]) catch |e|
        fail("observe: {s}\n", .{@errorName(e)});

    var buf: [4096]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &buf);
    try w.interface.print("{s}\n", .{out});
    try w.interface.flush();
}

// SPDX-License-Identifier: MPL-2.0
// Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
// recon_silly_ation FFI Implementation
//
// This module implements the C-compatible FFI declared in src/abi/Foreign.idr
// All types and layouts must match the Idris2 ABI definitions.
//

const std = @import("std");

// Version information (keep in sync with project)
const VERSION = "0.1.0";
const BUILD_INFO = "recon_silly_ation built with Zig " ++ @import("builtin").zig_version_string;

/// Thread-local error storage. Every message is a string literal, so it is
/// NUL-terminated and has static storage: recon_silly_ation_last_error hands
/// out its pointer without allocating, and the caller must not free it.
threadlocal var last_error: ?[:0]const u8 = null;

/// Set the last error message (a string literal)
fn setError(msg: [:0]const u8) void {
    last_error = msg;
}

/// Clear the last error
fn clearError() void {
    last_error = null;
}

//==============================================================================
// Core Types (must match src/abi/Types.idr)
//==============================================================================

/// Result codes (must match Idris2 Result type)
pub const Result = enum(c_int) {
    ok = 0,
    @"error" = 1,
    invalid_param = 2,
    out_of_memory = 3,
    null_pointer = 4,
};

/// Library handle (opaque to C callers; the real layout is `HandleImpl` below).
/// Zig's `opaque` types cannot themselves carry fields, so the state lives in
/// `HandleImpl` and we `@ptrCast`/`@alignCast` between the two at the FFI seam.
pub const Handle = opaque {};

const HandleImpl = struct {
    allocator: std.mem.Allocator,
    initialized: bool,
    // Add your fields here
};

fn toImpl(handle: *Handle) *HandleImpl {
    return @ptrCast(@alignCast(handle));
}

fn toHandle(impl: *HandleImpl) *Handle {
    return @ptrCast(impl);
}

//==============================================================================
// Library Lifecycle
//==============================================================================

/// Initialize the library
/// Returns a handle, or null on failure
export fn recon_silly_ation_init() ?*Handle {
    const allocator = std.heap.page_allocator;

    const impl = allocator.create(HandleImpl) catch {
        setError("Failed to allocate handle");
        return null;
    };

    // Initialize handle
    impl.* = .{
        .allocator = allocator,
        .initialized = true,
    };

    clearError();
    return toHandle(impl);
}

/// Free the library handle
export fn recon_silly_ation_free(handle: ?*Handle) void {
    const h = handle orelse return;
    const impl = toImpl(h);
    const allocator = impl.allocator;

    // Clean up resources
    impl.initialized = false;

    allocator.destroy(impl);
    clearError();
}

//==============================================================================
// Core Operations
//==============================================================================

/// Process data (example operation)
export fn recon_silly_ation_process(handle: ?*Handle, input: u32) Result {
    const h = handle orelse {
        setError("Null handle");
        return .null_pointer;
    };
    const impl = toImpl(h);

    if (!impl.initialized) {
        setError("Handle not initialized");
        return .@"error";
    }

    // Example processing logic
    _ = input;

    clearError();
    return .ok;
}

//==============================================================================
// String Operations
//==============================================================================

/// Free a string the library returned to the caller (today only the result
/// of recon_silly_ation_reconcile, allocated with the page allocator).
export fn recon_silly_ation_free_string(str: ?[*:0]const u8) void {
    const s = str orelse return;
    const allocator = std.heap.page_allocator;

    const slice = std.mem.span(s);
    allocator.free(slice);
}

//==============================================================================
// Reconcile (report-only, ADR 0002)
//==============================================================================

const reconcile = @import("reconcile.zig");

/// Run reconcile v0. `head` and optional `base` are reconcile-input/v0 JSON
/// bundles. Returns findings/v0 JSON, which the caller frees with
/// recon_silly_ation_free_string. Returns null on error; see last_error.
export fn recon_silly_ation_reconcile(
    head: ?[*]const u8,
    head_len: u32,
    base: ?[*]const u8,
    base_len: u32,
    pr: i64,
) ?[*:0]const u8 {
    const h = head orelse {
        setError("Null head buffer");
        return null;
    };
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const base_slice: ?[]const u8 = if (base) |b| b[0..base_len] else null;
    const out = reconcile.run(arena.allocator(), h[0..head_len], base_slice, pr) catch |e| {
        setError(switch (e) {
            error.BadSchema => "Input is not reconcile-input/v0 with docmodel/v0 docs",
            error.RepoMismatch => "Head and base bundles name different repos",
            error.OutOfMemory => "Out of memory",
            else => "Input is not valid JSON for reconcile-input/v0",
        });
        return null;
    };
    const result = std.heap.page_allocator.dupeZ(u8, out) catch {
        setError("Failed to allocate result");
        return null;
    };
    clearError();
    return result.ptr;
}

test {
    _ = reconcile;
    _ = @import("observe.zig");
}

test "reconcile export round trip" {
    const input =
        \\{"schema":"reconcile-input/v0","repo":"o/r","rev":"r1","files":["a.md"],"docs":[]}
    ;
    const out = recon_silly_ation_reconcile(input.ptr, input.len, null, 0, 1) orelse return error.NullResult;
    defer recon_silly_ation_free_string(out);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.span(out), "\"findings/v0\"") != null);
    try std.testing.expect(recon_silly_ation_reconcile(null, 0, null, 0, 0) == null);
    const bad = "{}";
    try std.testing.expect(recon_silly_ation_reconcile(bad.ptr, bad.len, null, 0, 0) == null);
}

//==============================================================================
// Error Handling
//==============================================================================

/// Get the last error message of the calling thread, or null if none.
/// Static storage: the caller must not free it.
export fn recon_silly_ation_last_error() ?[*:0]const u8 {
    const err = last_error orelse return null;
    return err.ptr;
}

//==============================================================================
// Version Information
//==============================================================================

/// Get the library version
export fn recon_silly_ation_version() [*:0]const u8 {
    return VERSION.ptr;
}

/// Get build information
export fn recon_silly_ation_build_info() [*:0]const u8 {
    return BUILD_INFO.ptr;
}

//==============================================================================
// Utility Functions
//==============================================================================

/// Check if handle is initialized
export fn recon_silly_ation_is_initialized(handle: ?*Handle) u32 {
    const h = handle orelse return 0;
    return if (toImpl(h).initialized) 1 else 0;
}

//==============================================================================
// Tests
//==============================================================================

test "lifecycle" {
    const handle = recon_silly_ation_init() orelse return error.InitFailed;
    defer recon_silly_ation_free(handle);

    try std.testing.expect(recon_silly_ation_is_initialized(handle) == 1);
}

test "error handling" {
    const result = recon_silly_ation_process(null, 0);
    try std.testing.expectEqual(Result.null_pointer, result);

    const err = recon_silly_ation_last_error();
    try std.testing.expect(err != null);
    try std.testing.expectEqualStrings("Null handle", std.mem.span(err.?));
    // Static storage: the same pointer every time, nothing to free.
    try std.testing.expectEqual(err, recon_silly_ation_last_error());

    // A successful call clears it.
    const handle = recon_silly_ation_init() orelse return error.InitFailed;
    defer recon_silly_ation_free(handle);
    try std.testing.expectEqual(Result.ok, recon_silly_ation_process(handle, 0));
    try std.testing.expect(recon_silly_ation_last_error() == null);
}

test "version" {
    const ver = recon_silly_ation_version();
    const ver_str = std.mem.span(ver);
    try std.testing.expectEqualStrings(VERSION, ver_str);
}

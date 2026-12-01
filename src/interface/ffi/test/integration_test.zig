// SPDX-License-Identifier: MPL-2.0
// Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
//
// FFI integration tests. They call the static library through the C header
// (include/recon_silly_ation.h, translated by build.zig), as a C or RefC
// consumer does, so a header declaration that disagrees with an export in
// name or arity fails here at compile or link time.

const std = @import("std");
const c = @import("recon_silly_ation");

test "lifecycle: init, initialised, free" {
    const h = c.recon_silly_ation_init() orelse return error.InitFailed;
    try std.testing.expectEqual(@as(u32, 1), c.recon_silly_ation_is_initialized(h));
    c.recon_silly_ation_free(h);
    // NULL is accepted by both.
    c.recon_silly_ation_free(null);
    try std.testing.expectEqual(@as(u32, 0), c.recon_silly_ation_is_initialized(null));
}

test "process: result codes match the header's enum" {
    try std.testing.expectEqual(@as(c_int, c.RECON_SILLY_ATION_NULL_POINTER), c.recon_silly_ation_process(null, 0));
    try std.testing.expectEqualStrings("Null handle", std.mem.span(c.recon_silly_ation_last_error().?));

    const h = c.recon_silly_ation_init() orelse return error.InitFailed;
    defer c.recon_silly_ation_free(h);
    try std.testing.expectEqual(@as(c_int, c.RECON_SILLY_ATION_OK), c.recon_silly_ation_process(h, 42));
    try std.testing.expect(c.recon_silly_ation_last_error() == null);
}

test "header enum values are the Result codes" {
    try std.testing.expectEqual(0, c.RECON_SILLY_ATION_OK);
    try std.testing.expectEqual(1, c.RECON_SILLY_ATION_ERROR);
    try std.testing.expectEqual(2, c.RECON_SILLY_ATION_INVALID_PARAM);
    try std.testing.expectEqual(3, c.RECON_SILLY_ATION_OUT_OF_MEMORY);
    try std.testing.expectEqual(4, c.RECON_SILLY_ATION_NULL_POINTER);
}

test "reconcile: findings returned, freed with free_string" {
    const head =
        \\{"schema":"reconcile-input/v0","repo":"o/r","rev":"r1","files":["a.md"],"docs":[]}
    ;
    const out = c.recon_silly_ation_reconcile(head.ptr, head.len, null, 0, 7) orelse return error.NullResult;
    defer c.recon_silly_ation_free_string(out);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.span(out), "\"findings/v0\"") != null);
}

test "reconcile: errors are NULL with a last_error" {
    try std.testing.expect(c.recon_silly_ation_reconcile(null, 0, null, 0, 0) == null);
    try std.testing.expectEqualStrings("Null head buffer", std.mem.span(c.recon_silly_ation_last_error().?));
    const bad = "{}";
    try std.testing.expect(c.recon_silly_ation_reconcile(bad.ptr, bad.len, null, 0, 0) == null);
    try std.testing.expect(c.recon_silly_ation_last_error() != null);
    c.recon_silly_ation_free_string(null);
}

test "version and build info are static, non-empty" {
    const v = std.mem.span(c.recon_silly_ation_version());
    try std.testing.expect(v.len > 0);
    try std.testing.expectEqual(c.recon_silly_ation_version(), c.recon_silly_ation_version());
    try std.testing.expect(std.mem.span(c.recon_silly_ation_build_info()).len > 0);
}

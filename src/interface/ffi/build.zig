// SPDX-License-Identifier: MPL-2.0
// Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
//
// recon-silly-ation FFI Build Configuration (Zig 0.16.0)
//
// Builds the FFI bridge (src/main.zig) as a static library and wires up
// `zig build test` to run both the in-source unit tests and the
// integration test suite.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Position-independent: the static library links into PIE executables
    // (the default on current toolchains, and what RefC produces), and the
    // shared library needs it anyway.
    const main_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .pic = true,
    });

    const lib = b.addLibrary(.{
        .name = "recon_silly_ation",
        .root_module = main_module,
        .linkage = .static,
    });
    // Self-contained for a C linker: std.json's float parsing calls
    // compiler-rt helpers (128-bit float compare and round) that a C
    // toolchain's libgcc does not provide.
    lib.bundle_compiler_rt = true;
    lib.installHeader(b.path("include/recon_silly_ation.h"), "recon_silly_ation.h");
    b.installArtifact(lib);

    // The shared library that Idris2's Chez backend loads at run time
    // (`%foreign "C:...,librecon_silly_ation"` in Abi/Foreign.idr).
    const shared = b.addLibrary(.{
        .name = "recon_silly_ation",
        .root_module = main_module,
        .linkage = .dynamic,
    });
    b.installArtifact(shared);

    // `reconcile` CLI: report-only consistency checks (ADR 0002).
    const cli_module = b.createModule(.{
        .root_source_file = b.path("src/reconcile_cli.zig"),
        .target = target,
        .optimize = optimize,
    });
    const cli = b.addExecutable(.{
        .name = "reconcile",
        .root_module = cli_module,
    });
    b.installArtifact(cli);

    // `observe` CLI: project upstream records into slot observations.
    const observe_module = b.createModule(.{
        .root_source_file = b.path("src/observe_cli.zig"),
        .target = target,
        .optimize = optimize,
    });
    const observe_cli = b.addExecutable(.{
        .name = "observe",
        .root_module = observe_module,
    });
    b.installArtifact(observe_cli);

    // `zig build test` — runs the in-source unit tests in src/main.zig.
    const main_tests = b.addTest(.{
        .root_module = main_module,
    });
    const run_main_tests = b.addRunArtifact(main_tests);

    // ... and the FFI integration test suite in test/integration_test.zig,
    // which calls the static library through the C header (translated
    // here), the way a C or RefC consumer does.
    const header = b.addTranslateC(.{
        .root_source_file = b.path("include/recon_silly_ation.h"),
        .target = target,
        .optimize = optimize,
    });
    const integration_module = b.createModule(.{
        .root_source_file = b.path("test/integration_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "recon_silly_ation", .module = header.createModule() }},
    });
    integration_module.linkLibrary(lib);
    const integration_tests = b.addTest(.{
        .root_module = integration_module,
    });
    const run_integration_tests = b.addRunArtifact(integration_tests);

    const test_step = b.step("test", "Run the FFI unit and integration tests");
    test_step.dependOn(&run_main_tests.step);
    test_step.dependOn(&run_integration_tests.step);
}

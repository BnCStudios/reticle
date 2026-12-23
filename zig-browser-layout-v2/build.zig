const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("zig_browser_layout_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const advanced_test_mod = b.createModule(.{
        .root_source_file = b.path("src/advanced_tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    const advanced_tests = b.addTest(.{
        .root_module = advanced_test_mod,
    });
    const run_advanced_tests = b.addRunArtifact(advanced_tests);

    const test_step = b.step("test", "Run zig-browser-layout-v2 unit tests");
    test_step.dependOn(&run_tests.step);
    test_step.dependOn(&run_advanced_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig formatting");
    fmt_step.dependOn(&fmt_check.step);

    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const freestanding_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const freestanding_obj = b.addObject(.{
        .name = "zig_browser_layout_v2_freestanding",
        .root_module = freestanding_mod,
    });
    const freestanding_step = b.step("freestanding", "Compile library for aarch64-freestanding ReleaseSafe");
    freestanding_step.dependOn(&freestanding_obj.step);

    _ = mod;
}

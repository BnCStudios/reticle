const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("zig_browser_html_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    test_mod.addImport("zig_browser_html_v2", mod);

    const track_bd_test_mod = b.createModule(.{
        .root_source_file = b.path("src/track_bd_tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    track_bd_test_mod.addImport("zig_browser_html_v2", mod);

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);

    const ext_tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_ext_tests = b.addRunArtifact(ext_tests);

    const track_bd_tests = b.addTest(.{
        .root_module = track_bd_test_mod,
    });
    const run_track_bd_tests = b.addRunArtifact(track_bd_tests);

    const test_step = b.step("test", "Run unit and integration tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_ext_tests.step);
    test_step.dependOn(&run_track_bd_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig formatting");
    fmt_step.dependOn(&fmt_check.step);

    const lib = b.addLibrary(.{
        .name = "zig_browser_html_v2",
        .root_module = mod,
    });
    b.installArtifact(lib);

    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
        .abi = .none,
    });
    const freestanding_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const freestanding_lib = b.addLibrary(.{
        .name = "zig_browser_html_v2_freestanding",
        .root_module = freestanding_mod,
    });
    const freestanding_step = b.step("freestanding", "Compile library for aarch64-freestanding");
    freestanding_step.dependOn(&freestanding_lib.step);
}

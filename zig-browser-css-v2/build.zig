const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const css_v2_mod = b.addModule("css_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const lib = b.addLibrary(.{
        .name = "zig_browser_css_v2",
        .root_module = css_v2_mod,
    });
    b.installArtifact(lib);

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "css_v2", .module = css_v2_mod },
        },
    });

    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const adv_test_mod = b.createModule(.{
        .root_source_file = b.path("src/advanced_tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "css_v2", .module = css_v2_mod },
        },
    });

    const adv_tests = b.addTest(.{
        .root_module = adv_test_mod,
    });
    const run_adv_tests = b.addRunArtifact(adv_tests);

    const track_at_test_mod = b.createModule(.{
        .root_source_file = b.path("src/track_at_tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "css_v2", .module = css_v2_mod },
        },
    });

    const track_at_tests = b.addTest(.{
        .root_module = track_at_test_mod,
    });
    const run_track_at_tests = b.addRunArtifact(track_at_tests);

    const modern_css_test_mod = b.createModule(.{
        .root_source_file = b.path("src/modern_css_tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "css_v2", .module = css_v2_mod },
        },
    });

    const modern_css_tests = b.addTest(.{
        .root_module = modern_css_test_mod,
    });
    const run_modern_css_tests = b.addRunArtifact(modern_css_tests);

    const test_step = b.step("test", "Run zig-browser-css-v2 unit tests");
    test_step.dependOn(&run_tests.step);
    test_step.dependOn(&run_adv_tests.step);
    test_step.dependOn(&run_track_at_tests.step);
    test_step.dependOn(&run_modern_css_tests.step);

    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const freestanding_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const freestanding_lib = b.addLibrary(.{
        .name = "zig_browser_css_v2_freestanding",
        .root_module = freestanding_mod,
    });
    const freestanding_step = b.step("freestanding", "Verify aarch64-freestanding compilation");
    freestanding_step.dependOn(&freestanding_lib.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("src"), b.path("build.zig") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig source formatting");
    fmt_step.dependOn(&fmt_check.step);
}

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const css_v2_mod = b.addModule("css_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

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

    const test_step = b.step("test", "Run zig-browser-css-v2 unit tests");
    test_step.dependOn(&run_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("src"), b.path("build.zig") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig source formatting");
    fmt_step.dependOn(&fmt_check.step);
}

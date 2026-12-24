const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const html_v2_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-html-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const css_v2_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const net_v1_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-net-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const dom_runtime_mod = b.addModule("dom_runtime_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = html_v2_mod },
            .{ .name = "css_v2", .module = css_v2_mod },
            .{ .name = "net_v1", .module = net_v1_mod },
        },
    });

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "dom_runtime_v2", .module = dom_runtime_mod },
            .{ .name = "html_v2", .module = html_v2_mod },
            .{ .name = "css_v2", .module = css_v2_mod },
            .{ .name = "net_v1", .module = net_v1_mod },
        },
    });

    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const track_bi_mod = b.createModule(.{
        .root_source_file = b.path("src/track_bi_tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "dom_runtime_v2", .module = dom_runtime_mod },
            .{ .name = "html_v2", .module = html_v2_mod },
            .{ .name = "css_v2", .module = css_v2_mod },
            .{ .name = "net_v1", .module = net_v1_mod },
        },
    });
    const track_bi_tests = b.addTest(.{
        .root_module = track_bi_mod,
    });
    const run_track_bi_tests = b.addRunArtifact(track_bi_tests);

    const test_step = b.step("test", "Run zig-browser-dom-runtime-v2 unit tests");
    test_step.dependOn(&run_tests.step);
    test_step.dependOn(&run_track_bi_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("src"), b.path("build.zig") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig source formatting");
    fmt_step.dependOn(&fmt_check.step);

    const fs_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const fs_html = b.createModule(.{
        .root_source_file = b.path("../zig-browser-html-v2/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_css = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-v2/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_net = b.createModule(.{
        .root_source_file = b.path("../zig-browser-net-v1/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "html_v2", .module = fs_html },
            .{ .name = "css_v2", .module = fs_css },
            .{ .name = "net_v1", .module = fs_net },
        },
    });
    const fs_obj = b.addObject(.{
        .name = "zig-browser-dom-runtime-v2-fs",
        .root_module = fs_mod,
    });
    const fs_step = b.step("freestanding", "Verify aarch64-freestanding compilation");
    fs_step.dependOn(&fs_obj.step);
}

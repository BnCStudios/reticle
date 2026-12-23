const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const html_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-html-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const css_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const font_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-font-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const layout_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const media_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-media-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const svg_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-svg-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const render_imports = [_]std.Build.Module.Import{
        .{ .name = "html_v2", .module = html_mod },
        .{ .name = "css_v2", .module = css_mod },
        .{ .name = "font_v1", .module = font_mod },
        .{ .name = "layout_v2", .module = layout_mod },
        .{ .name = "media_v1", .module = media_mod },
        .{ .name = "svg_v1", .module = svg_mod },
    };

    const mod = b.addModule("zig_browser_render_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &render_imports,
    });

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "render_v2", .module = mod },
            .{ .name = "html_v2", .module = html_mod },
            .{ .name = "css_v2", .module = css_mod },
            .{ .name = "font_v1", .module = font_mod },
            .{ .name = "layout_v2", .module = layout_mod },
            .{ .name = "media_v1", .module = media_mod },
            .{ .name = "svg_v1", .module = svg_mod },
        },
    });

    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const track_bb_mod = b.createModule(.{
        .root_source_file = b.path("src/track_bb_tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "render_v2", .module = mod },
            .{ .name = "layout_v2", .module = layout_mod },
        },
    });
    const track_bb_tests = b.addTest(.{
        .root_module = track_bb_mod,
    });
    const run_track_bb_tests = b.addRunArtifact(track_bb_tests);

    const track_bf_mod = b.createModule(.{
        .root_source_file = b.path("src/track_bf_tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "render_v2", .module = mod },
            .{ .name = "layout_v2", .module = layout_mod },
            .{ .name = "css_v2", .module = css_mod },
        },
    });
    const track_bf_tests = b.addTest(.{
        .root_module = track_bf_mod,
    });
    const run_track_bf_tests = b.addRunArtifact(track_bf_tests);

    const test_step = b.step("test", "Run zig-browser-render-v2 unit tests");
    test_step.dependOn(&run_tests.step);
    test_step.dependOn(&run_track_bb_tests.step);
    test_step.dependOn(&run_track_bf_tests.step);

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
    const fs_html = b.createModule(.{
        .root_source_file = b.path("../zig-browser-html-v2/src/root.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const fs_css = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-v2/src/root.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const fs_font = b.createModule(.{
        .root_source_file = b.path("../zig-browser-font-v1/src/root.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const fs_layout = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout-v2/src/root.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const fs_media = b.createModule(.{
        .root_source_file = b.path("../zig-browser-media-v1/src/root.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const fs_svg = b.createModule(.{
        .root_source_file = b.path("../zig-browser-svg-v1/src/root.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });

    const freestanding_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "html_v2", .module = fs_html },
            .{ .name = "css_v2", .module = fs_css },
            .{ .name = "font_v1", .module = fs_font },
            .{ .name = "layout_v2", .module = fs_layout },
            .{ .name = "media_v1", .module = fs_media },
            .{ .name = "svg_v1", .module = fs_svg },
        },
    });
    const freestanding_obj = b.addObject(.{
        .name = "zig_browser_render_v2_freestanding",
        .root_module = freestanding_mod,
    });
    const freestanding_step = b.step("freestanding", "Compile library for aarch64-freestanding ReleaseSafe");
    freestanding_step.dependOn(&freestanding_obj.step);
}

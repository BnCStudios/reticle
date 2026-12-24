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
    const net_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-net-v1/src/root.zig"),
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
    const dom_runtime_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-dom-runtime-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = html_mod },
            .{ .name = "css_v2", .module = css_mod },
            .{ .name = "net_v1", .module = net_mod },
        },
    });
    const render_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-render-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = html_mod },
            .{ .name = "css_v2", .module = css_mod },
            .{ .name = "font_v1", .module = font_mod },
            .{ .name = "layout_v2", .module = layout_mod },
            .{ .name = "media_v1", .module = media_mod },
            .{ .name = "svg_v1", .module = svg_mod },
        },
    });
    const js_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-js-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const devtools_mod = b.addModule("devtools_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = html_mod },
            .{ .name = "css_v2", .module = css_mod },
            .{ .name = "layout_v2", .module = layout_mod },
            .{ .name = "dom_runtime_v2", .module = dom_runtime_mod },
            .{ .name = "render_v2", .module = render_mod },
            .{ .name = "js_v2", .module = js_mod },
        },
    });

    const cli_mod = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "devtools_v2", .module = devtools_mod },
        },
    });
    const cli_exe = b.addExecutable(.{
        .name = "zig-browser-devtools",
        .root_module = cli_mod,
    });
    b.installArtifact(cli_exe);

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "devtools_v2", .module = devtools_mod },
            .{ .name = "dom_runtime_v2", .module = dom_runtime_mod },
            .{ .name = "render_v2", .module = render_mod },
            .{ .name = "js_v2", .module = js_mod },
        },
    });
    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run zig-browser-devtools-v2 unit tests");
    test_step.dependOn(&run_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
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
    const fs_font = b.createModule(.{
        .root_source_file = b.path("../zig-browser-font-v1/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_layout = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout-v2/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_media = b.createModule(.{
        .root_source_file = b.path("../zig-browser-media-v1/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_svg = b.createModule(.{
        .root_source_file = b.path("../zig-browser-svg-v1/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_dom_runtime = b.createModule(.{
        .root_source_file = b.path("../zig-browser-dom-runtime-v2/src/root.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "html_v2", .module = fs_html },
            .{ .name = "css_v2", .module = fs_css },
            .{ .name = "net_v1", .module = fs_net },
        },
    });
    const fs_render = b.createModule(.{
        .root_source_file = b.path("../zig-browser-render-v2/src/root.zig"),
        .target = fs_target,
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
    const fs_js = b.createModule(.{
        .root_source_file = b.path("../zig-browser-js-v2/src/root.zig"),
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
            .{ .name = "layout_v2", .module = fs_layout },
            .{ .name = "dom_runtime_v2", .module = fs_dom_runtime },
            .{ .name = "render_v2", .module = fs_render },
            .{ .name = "js_v2", .module = fs_js },
        },
    });
    const fs_obj = b.addObject(.{
        .name = "zig-browser-devtools-v2-fs",
        .root_module = fs_mod,
    });
    const fs_step = b.step("freestanding", "Verify aarch64-freestanding compilation");
    fs_step.dependOn(&fs_obj.step);
}

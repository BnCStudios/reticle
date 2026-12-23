const std = @import("std");

const Import = std.Build.Module.Import;

fn sibling(
    b: *std.Build,
    comptime package: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    imports: []const Import,
) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("../zig-browser-" ++ package ++ "/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
    });
}

/// The v2 engine with the same module graph as its own package.
fn engineModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const html: Import = .{ .name = "html_v2", .module = sibling(b, "html-v2", target, optimize, &.{}) };
    const css: Import = .{ .name = "css_v2", .module = sibling(b, "css-v2", target, optimize, &.{}) };
    const net: Import = .{ .name = "net_v1", .module = sibling(b, "net-v1", target, optimize, &.{}) };
    const font: Import = .{ .name = "font_v1", .module = sibling(b, "font-v1", target, optimize, &.{}) };
    const layout: Import = .{ .name = "layout_v2", .module = sibling(b, "layout-v2", target, optimize, &.{}) };
    const media: Import = .{ .name = "media_v1", .module = sibling(b, "media-v1", target, optimize, &.{}) };
    const svg: Import = .{ .name = "svg_v1", .module = sibling(b, "svg-v1", target, optimize, &.{}) };
    const js: Import = .{ .name = "js_v2", .module = sibling(b, "js-v2", target, optimize, &.{}) };
    const storage: Import = .{ .name = "storage_v2", .module = sibling(b, "storage-v2", target, optimize, &.{}) };
    const dom: Import = .{ .name = "dom_runtime_v2", .module = sibling(b, "dom-runtime-v2", target, optimize, &.{ html, css, net }) };
    const render: Import = .{ .name = "render_v2", .module = sibling(b, "render-v2", target, optimize, &.{ html, css, font, layout, media, svg }) };
    const devtools: Import = .{ .name = "devtools_v2", .module = sibling(b, "devtools-v2", target, optimize, &.{ html, css, layout, dom, render, js }) };
    return sibling(b, "engine-v2", target, optimize, &.{ dom, render, js, html, css, layout, media, net, storage, devtools });
}

fn pairedModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize });
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    // Tests default to Debug as usual, but a comparison should run the engine optimized.
    const optimize_chosen = b.user_input_options.contains("optimize") or b.graph.release_mode != .off;
    const paired_optimize: std.builtin.OptimizeMode = if (optimize_chosen) optimize else .safe;
    const chrome = b.option([]const u8, "chrome", "Absolute path to the pinned Chrome for Testing executable");
    const out = b.option([]const u8, "out", "Absolute path of the JSON report to write");
    const alter = b.option([]const u8, "alter-zig", "Alter this page on the Zig side only; the run fails unless it is reported as different");

    const styled = b.option([]const u8, "styled", "Absolute path to a zig-styled-browser built from zig-browser-styled-runtime-v3; adds its static pages");

    const core: Import = .{ .name = "paired", .module = pairedModule(b, target, optimize) };
    const engine: Import = .{ .name = "engine_v2", .module = engineModule(b, target, optimize) };

    const paired_core: Import = .{ .name = "paired", .module = pairedModule(b, target, paired_optimize) };
    const paired_engine: Import = .{ .name = "engine_v2", .module = engineModule(b, target, paired_optimize) };
    const child = b.addExecutable(.{ .name = "zig-browser-paired-engine", .root_module = b.createModule(.{
        .root_source_file = b.path("src/child.zig"),
        .target = target,
        .optimize = paired_optimize,
        .imports = &.{ paired_core, paired_engine },
    }) });
    const runner = b.addExecutable(.{ .name = "zig-browser-paired", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = paired_optimize,
        .imports = &.{paired_core},
    }) });
    b.installArtifact(child);
    b.installArtifact(runner);

    const paired_step = b.step("paired", "Compare the v2 engine with the pinned Chrome (-Dchrome, -Dout)");
    if (chrome != null and out != null and std.fs.path.isAbsolute(chrome.?) and std.fs.path.isAbsolute(out.?)) {
        const run = b.addRunArtifact(runner);
        run.addArgs(&.{ "--chrome", chrome.?, "--out", out.?, "--zig" });
        run.addArtifactArg(child);
        if (alter) |id| run.addArgs(&.{ "--alter-zig", id });
        if (styled) |path| run.addArgs(&.{ "--styled", path });
        run.stdio = .inherit;
        run.has_side_effects = true;
        paired_step.dependOn(&run.step);
    } else {
        paired_step.dependOn(&b.addFail("Supply absolute -Dchrome and -Dout").step);
    }

    const test_step = b.step("test", "Run zig-browser-paired-v1 tests");
    // The run tests start the real engine behind a script, and the runner itself.
    const paths = b.addOptions();
    paths.addOptionPath("engine", child.getEmittedBin());
    paths.addOptionPath("runner", runner.getEmittedBin());
    const suites = [_]struct { file: []const u8, imports: []const Import, linux_only: bool = false }{
        .{ .file = "src/tests.zig", .imports = &.{core} },
        .{ .file = "src/serve_tests.zig", .imports = &.{ core, engine } },
        .{ .file = "src/run_tests.zig", .imports = &.{ core, .{ .name = "paths", .module = paths.createModule() } }, .linux_only = true },
    };
    for (suites) |suite| {
        if (suite.linux_only and target.result.os.tag != .linux) continue;
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(suite.file),
            .target = target,
            .optimize = optimize,
            .imports = suite.imports,
        }) });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }

    const fmt_check = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true });
    b.step("fmt-check", "Check Zig formatting").dependOn(&fmt_check.step);

    const bare = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const bare_object = b.addObject(.{
        .name = "zig_browser_paired_v1_freestanding",
        .root_module = pairedModule(b, bare, .ReleaseSafe),
    });
    b.step("freestanding", "Compile the comparison library for aarch64-freestanding ReleaseSafe").dependOn(&bare_object.step);
}

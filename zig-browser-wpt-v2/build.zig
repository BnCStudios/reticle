const std = @import("std");

fn createStackModules(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) struct {
    html_v2: *std.Build.Module,
    css_v2: *std.Build.Module,
    font_v1: *std.Build.Module,
    layout_v2: *std.Build.Module,
    media_v1: *std.Build.Module,
    net_v1: *std.Build.Module,
    svg_v1: *std.Build.Module,
    render_v2: *std.Build.Module,
    js_v2: *std.Build.Module,
    dom_runtime_v2: *std.Build.Module,
    storage_v2: *std.Build.Module,
    devtools_v2: *std.Build.Module,
    engine_v2: *std.Build.Module,
} {
    const html_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-html-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const css_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const font_v1 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-font-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const layout_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const media_v1 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-media-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const net_v1 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-net-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const svg_v1 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-svg-v1/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const render_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-render-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = html_v2 },
            .{ .name = "css_v2", .module = css_v2 },
            .{ .name = "font_v1", .module = font_v1 },
            .{ .name = "layout_v2", .module = layout_v2 },
            .{ .name = "media_v1", .module = media_v1 },
            .{ .name = "svg_v1", .module = svg_v1 },
        },
    });
    const js_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-js-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const dom_runtime_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-dom-runtime-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = html_v2 },
            .{ .name = "css_v2", .module = css_v2 },
            .{ .name = "net_v1", .module = net_v1 },
        },
    });
    const storage_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-storage-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const devtools_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-devtools-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = html_v2 },
            .{ .name = "css_v2", .module = css_v2 },
            .{ .name = "layout_v2", .module = layout_v2 },
            .{ .name = "dom_runtime_v2", .module = dom_runtime_v2 },
            .{ .name = "render_v2", .module = render_v2 },
            .{ .name = "js_v2", .module = js_v2 },
        },
    });
    const engine_v2 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-engine-v2/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "dom_runtime_v2", .module = dom_runtime_v2 },
            .{ .name = "render_v2", .module = render_v2 },
            .{ .name = "js_v2", .module = js_v2 },
            .{ .name = "html_v2", .module = html_v2 },
            .{ .name = "css_v2", .module = css_v2 },
            .{ .name = "layout_v2", .module = layout_v2 },
            .{ .name = "media_v1", .module = media_v1 },
            .{ .name = "net_v1", .module = net_v1 },
            .{ .name = "storage_v2", .module = storage_v2 },
            .{ .name = "devtools_v2", .module = devtools_v2 },
        },
    });

    return .{
        .html_v2 = html_v2,
        .css_v2 = css_v2,
        .font_v1 = font_v1,
        .layout_v2 = layout_v2,
        .media_v1 = media_v1,
        .net_v1 = net_v1,
        .svg_v1 = svg_v1,
        .render_v2 = render_v2,
        .js_v2 = js_v2,
        .dom_runtime_v2 = dom_runtime_v2,
        .storage_v2 = storage_v2,
        .devtools_v2 = devtools_v2,
        .engine_v2 = engine_v2,
    };
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const stack = createStackModules(b, target, optimize);

    const wpt_mod = b.addModule("zig_browser_wpt_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "html_v2", .module = stack.html_v2 },
            .{ .name = "css_v2", .module = stack.css_v2 },
            .{ .name = "layout_v2", .module = stack.layout_v2 },
            .{ .name = "svg_v1", .module = stack.svg_v1 },
            .{ .name = "render_v2", .module = stack.render_v2 },
            .{ .name = "js_v2", .module = stack.js_v2 },
            .{ .name = "dom_runtime_v2", .module = stack.dom_runtime_v2 },
            .{ .name = "storage_v2", .module = stack.storage_v2 },
            .{ .name = "devtools_v2", .module = stack.devtools_v2 },
            .{ .name = "engine_v2", .module = stack.engine_v2 },
        },
    });

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wpt_v2", .module = wpt_mod },
        },
    });

    const exe = b.addExecutable(.{
        .name = "zig-browser-wpt-v2",
        .root_module = exe_mod,
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    const json_out = b.option(bool, "json", "Output scorecard as JSON") orelse false;
    if (json_out) {
        run_cmd.addArg("--json");
    }
    const deterministic = b.option(bool, "deterministic", "Output deterministic scorecard without benchmarks") orelse false;
    const deterministic_alias = b.option(bool, "parity", "Older name for -Ddeterministic") orelse false;
    if (deterministic or deterministic_alias) {
        run_cmd.addArg("--deterministic");
    }
    if (b.option([]const u8, "baseline", "Path to a saved JSON baseline scorecard for regression gating")) |baseline_path| {
        run_cmd.addArg("--baseline");
        run_cmd.addArg(baseline_path);
    }
    const run_step = b.step("run", "Run the authored-case scorecard and benchmarks");
    run_step.dependOn(&run_cmd.step);

    const regenerate_baseline = b.addRunArtifact(exe);
    regenerate_baseline.addArg("--baseline-json");
    const write_baseline = b.addUpdateSourceFiles();
    write_baseline.addCopyFileToSource(regenerate_baseline.captureStdOut(.{}), "src/baseline_scorecard.json");
    const update_baseline_step = b.step("update-baseline", "Regenerate src/baseline_scorecard.json; fails if any case fails");
    update_baseline_step.dependOn(&write_baseline.step);

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wpt_v2", .module = wpt_mod },
        },
    });

    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run authored-case, fixture, scorecard, and benchmark tests");
    test_step.dependOn(&run_tests.step);

    const verify_refs_step = b.step("verify-refs", "Check related_upstream blob IDs against pinned WPT and Test262 checkouts");
    const wpt_source = b.option([]const u8, "wpt-source", "WPT checkout for verify-refs");
    const test262_source = b.option([]const u8, "test262-source", "Test262 checkout for verify-refs");
    if (wpt_source != null and test262_source != null) {
        const verify_refs = b.addExecutable(.{
            .name = "verify-refs",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/verify_refs.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "wpt_v2", .module = wpt_mod },
                },
            }),
        });
        const run_verify_refs = b.addRunArtifact(verify_refs);
        run_verify_refs.addArgs(&.{ wpt_source.?, test262_source.? });
        run_verify_refs.has_side_effects = true;
        verify_refs_step.dependOn(&run_verify_refs.step);
    } else {
        verify_refs_step.dependOn(&b.addFail("verify-refs requires -Dwpt-source=<dir> and -Dtest262-source=<dir>").step);
    }

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig source formatting");
    fmt_step.dependOn(&fmt_check.step);

    const fs_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const fs_stack = createStackModules(b, fs_target, .ReleaseSafe);
    const fs_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "html_v2", .module = fs_stack.html_v2 },
            .{ .name = "css_v2", .module = fs_stack.css_v2 },
            .{ .name = "layout_v2", .module = fs_stack.layout_v2 },
            .{ .name = "svg_v1", .module = fs_stack.svg_v1 },
            .{ .name = "render_v2", .module = fs_stack.render_v2 },
            .{ .name = "js_v2", .module = fs_stack.js_v2 },
            .{ .name = "dom_runtime_v2", .module = fs_stack.dom_runtime_v2 },
            .{ .name = "storage_v2", .module = fs_stack.storage_v2 },
            .{ .name = "devtools_v2", .module = fs_stack.devtools_v2 },
            .{ .name = "engine_v2", .module = fs_stack.engine_v2 },
        },
    });
    const fs_obj = b.addObject(.{
        .name = "zig_browser_wpt_v2_freestanding",
        .root_module = fs_mod,
    });
    const fs_step = b.step("freestanding", "Verify aarch64-freestanding ReleaseSafe compilation");
    fs_step.dependOn(&fs_obj.step);
}

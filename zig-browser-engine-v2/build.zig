const std = @import("std");

const SiblingModules = struct {
    html_v2: *std.Build.Module,
    css_v2: *std.Build.Module,
    net_v1: *std.Build.Module,
    font_v1: *std.Build.Module,
    layout_v2: *std.Build.Module,
    media_v1: *std.Build.Module,
    svg_v1: *std.Build.Module,
    dom_runtime_v2: *std.Build.Module,
    render_v2: *std.Build.Module,
    js_v2: *std.Build.Module,
    storage_v2: *std.Build.Module,
    devtools_v2: *std.Build.Module,
};

fn createSiblingModules(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) SiblingModules {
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
    const net_v1 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-net-v1/src/root.zig"),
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
    const svg_v1 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-svg-v1/src/root.zig"),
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

    return .{
        .html_v2 = html_v2,
        .css_v2 = css_v2,
        .net_v1 = net_v1,
        .font_v1 = font_v1,
        .layout_v2 = layout_v2,
        .media_v1 = media_v1,
        .svg_v1 = svg_v1,
        .dom_runtime_v2 = dom_runtime_v2,
        .render_v2 = render_v2,
        .js_v2 = js_v2,
        .storage_v2 = storage_v2,
        .devtools_v2 = devtools_v2,
    };
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const sib = createSiblingModules(b, target, optimize);

    const engine_imports = [_]std.Build.Module.Import{
        .{ .name = "dom_runtime_v2", .module = sib.dom_runtime_v2 },
        .{ .name = "render_v2", .module = sib.render_v2 },
        .{ .name = "js_v2", .module = sib.js_v2 },
        .{ .name = "html_v2", .module = sib.html_v2 },
        .{ .name = "css_v2", .module = sib.css_v2 },
        .{ .name = "layout_v2", .module = sib.layout_v2 },
        .{ .name = "media_v1", .module = sib.media_v1 },
        .{ .name = "net_v1", .module = sib.net_v1 },
        .{ .name = "storage_v2", .module = sib.storage_v2 },
        .{ .name = "devtools_v2", .module = sib.devtools_v2 },
    };

    const engine_mod = b.addModule("zig_browser_engine_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &engine_imports,
    });

    const lib = b.addLibrary(.{
        .name = "zig-browser-engine-v2",
        .root_module = engine_mod,
    });
    b.installArtifact(lib);

    if (target.result.os.tag != .freestanding) {
        const exe_mod = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "engine_v2", .module = engine_mod },
            },
        });
        const exe = b.addExecutable(.{
            .name = "zig-browser-engine",
            .root_module = exe_mod,
        });
        b.installArtifact(exe);

        const run_cmd = b.addRunArtifact(exe);
        run_cmd.step.dependOn(b.getInstallStep());
        const run_step = b.step("run", "Run the zig-browser-engine CLI");
        run_step.dependOn(&run_cmd.step);
    }

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine_mod },
            .{ .name = "dom_runtime_v2", .module = sib.dom_runtime_v2 },
            .{ .name = "render_v2", .module = sib.render_v2 },
            .{ .name = "js_v2", .module = sib.js_v2 },
            .{ .name = "layout_v2", .module = sib.layout_v2 },
            .{ .name = "media_v1", .module = sib.media_v1 },
            .{ .name = "storage_v2", .module = sib.storage_v2 },
            .{ .name = "devtools_v2", .module = sib.devtools_v2 },
        },
    });
    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const modern_test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests_modern_dom_css.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine_mod },
            .{ .name = "layout_v2", .module = sib.layout_v2 },
        },
    });
    const modern_tests = b.addTest(.{
        .root_module = modern_test_mod,
    });
    const run_modern_tests = b.addRunArtifact(modern_tests);

    const input_test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests_input.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine_mod },
            .{ .name = "dom_runtime_v2", .module = sib.dom_runtime_v2 },
            .{ .name = "devtools_v2", .module = sib.devtools_v2 },
        },
    });
    const input_tests = b.addTest(.{
        .root_module = input_test_mod,
    });
    const run_input_tests = b.addRunArtifact(input_tests);
    const input_test_step = b.step("test-input", "Run input and agent tests only");
    input_test_step.dependOn(&run_input_tests.step);

    const dispatch_test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests_dispatch.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine_mod },
            .{ .name = "dom_runtime_v2", .module = sib.dom_runtime_v2 },
            .{ .name = "js_v2", .module = sib.js_v2 },
        },
    });
    const run_dispatch_tests = b.addRunArtifact(b.addTest(.{ .root_module = dispatch_test_mod }));
    b.step("test-dispatch", "Run event dispatch failure tests only").dependOn(&run_dispatch_tests.step);

    const csp_test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests_csp.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine_mod },
        },
    });
    const run_csp_tests = b.addRunArtifact(b.addTest(.{ .root_module = csp_test_mod }));
    b.step("test-csp", "Run Content-Security-Policy tests only").dependOn(&run_csp_tests.step);

    const focus_test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests_focus.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine_mod },
            .{ .name = "devtools_v2", .module = sib.devtools_v2 },
        },
    });
    const run_focus_tests = b.addRunArtifact(b.addTest(.{ .root_module = focus_test_mod }));
    b.step("test-focus", "Run script focus and validation focus tests only").dependOn(&run_focus_tests.step);

    const test_step = b.step("test", "Run zig-browser-engine-v2 tests");
    test_step.dependOn(&run_tests.step);
    test_step.dependOn(&run_modern_tests.step);
    test_step.dependOn(&run_input_tests.step);
    test_step.dependOn(&run_dispatch_tests.step);
    test_step.dependOn(&run_csp_tests.step);
    test_step.dependOn(&run_focus_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig formatting");
    fmt_step.dependOn(&fmt_check.step);

    const fs_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const fs_sib = createSiblingModules(b, fs_target, .ReleaseSafe);
    const fs_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "dom_runtime_v2", .module = fs_sib.dom_runtime_v2 },
            .{ .name = "render_v2", .module = fs_sib.render_v2 },
            .{ .name = "js_v2", .module = fs_sib.js_v2 },
            .{ .name = "html_v2", .module = fs_sib.html_v2 },
            .{ .name = "css_v2", .module = fs_sib.css_v2 },
            .{ .name = "layout_v2", .module = fs_sib.layout_v2 },
            .{ .name = "media_v1", .module = fs_sib.media_v1 },
            .{ .name = "net_v1", .module = fs_sib.net_v1 },
            .{ .name = "storage_v2", .module = fs_sib.storage_v2 },
            .{ .name = "devtools_v2", .module = fs_sib.devtools_v2 },
        },
    });
    const fs_obj = b.addObject(.{
        .name = "zig_browser_engine_v2_freestanding",
        .root_module = fs_mod,
    });
    const fs_step = b.step("freestanding", "Compile library for aarch64-freestanding ReleaseSafe");
    fs_step.dependOn(&fs_obj.step);
}

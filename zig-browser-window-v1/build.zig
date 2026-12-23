const std = @import("std");

const pages = [_][]const u8{ "start.html", "results.html", "help.html", "later.html", "held.html" };

fn sessionModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const engine = b.dependency("engine_v2", .{ .target = target, .optimize = optimize }).module("zig_browser_engine_v2");
    return b.createModule(.{
        .root_source_file = b.path("src/session.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine },
            .{ .name = "net_v1", .module = engine.import_table.get("net_v1").? },
        },
    });
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const checks = b.createModule(.{
        .root_source_file = b.path("tests/checks.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "session", .module = sessionModule(b, target, optimize) }},
    });
    for (pages) |name| checks.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/pages/{s}", .{name})) });
    const test_step = b.step("test", "Check input translation, frame confirmation, refusals and loopback navigation, and compile the Windows programs; needs no desktop");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "window-checks", .root_module = checks })).step);

    const format = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src"), b.path("tests") }, .check = true });
    b.step("fmt-check", "Check Zig formatting").dependOn(&format.step);

    const window_step = b.step("window", "Build the Windows window program, its input process and its desktop proof");
    // They are Windows programs on every host, so a change that breaks them
    // fails the tests everywhere.
    const windows = if (target.result.os.tag == .windows) target else b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows });
    const burin = b.lazyDependency("burin", .{ .target = windows, .optimize = optimize, .sluice = false }) orelse return;

    // The declarations and screen capture of the older engine line's pilot.
    const win32 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-styled-runtime-v3/src/owned_form_win32.zig"),
        .target = windows,
        .optimize = optimize,
    });
    inline for (.{ "user32", "gdi32", "dwmapi" }) |library| win32.linkSystemLibrary(library, .{});
    const desktop = b.createModule(.{
        .root_source_file = b.path("src/desktop.zig"),
        .target = windows,
        .optimize = optimize,
        .imports = &.{.{ .name = "win32", .module = win32 }},
    });

    const program = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = windows,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "session", .module = sessionModule(b, windows, optimize) }},
    });
    program.addIncludePath(burin.path("include"));
    program.addIncludePath(burin.path("hosts/windows"));
    program.addCSourceFiles(.{
        .root = burin.path("hosts/windows"),
        .files = &.{ "burin_win32_host.c", "burin_win32_tray.c", "burin_win32_uia.c" },
        .flags = &.{ "-std=c11", "-DBURIN_WIN32_SEPARATE_TUS" },
    });
    // The host calls into it. It also brings DejaVu Sans Bold outlines into the
    // program; see the README.
    program.linkLibrary(burin.artifact("burin"));

    const input = b.createModule(.{ .root_source_file = b.path("tests/input.zig"), .target = windows, .optimize = optimize });
    const proof = b.createModule(.{ .root_source_file = b.path("tests/proof.zig"), .target = windows, .optimize = optimize });
    for (pages) |name| proof.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/pages/{s}", .{name})) });
    inline for (.{
        .{ "zig-browser-window", program },
        .{ "zig-browser-window-input", input },
        .{ "zig-browser-window-proof", proof },
    }) |entry| {
        entry[1].addImport("desktop", desktop);
        const compiled = b.addExecutable(.{ .name = entry[0], .root_module = entry[1] });
        test_step.dependOn(&compiled.step);
        window_step.dependOn(&b.addInstallArtifact(compiled, .{}).step);
    }
}

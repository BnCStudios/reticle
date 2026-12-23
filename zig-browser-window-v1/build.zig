const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const engine = b.dependency("engine_v2", .{ .target = target, .optimize = optimize }).module("zig_browser_engine_v2");
    const session = b.createModule(.{
        .root_source_file = b.path("src/session.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine_v2", .module = engine },
            .{ .name = "net_v1", .module = engine.import_table.get("net_v1").? },
        },
    });
    const pages = [_][]const u8{ "start.html", "results.html", "help.html", "later.html", "held.html" };

    const checks = b.createModule(.{
        .root_source_file = b.path("tests/checks.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "session", .module = session }},
    });
    for (pages) |name| checks.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/pages/{s}", .{name})) });
    const test_step = b.step("test", "Check input translation, frame confirmation, refusals and loopback navigation; needs no desktop");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "window-checks", .root_module = checks })).step);

    const format = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src"), b.path("tests") }, .check = true });
    b.step("fmt-check", "Check Zig formatting").dependOn(&format.step);

    const window_step = b.step("window", "Build the Windows window program, its input process and its desktop proof");
    if (target.result.os.tag != .windows) {
        window_step.dependOn(&b.addFail("the window program needs a Windows target").step);
        return;
    }
    const burin = b.lazyDependency("burin", .{ .target = target, .optimize = optimize, .sluice = false }) orelse return;

    // The declarations and screen capture of the older engine line's pilot.
    const win32 = b.createModule(.{
        .root_source_file = b.path("../zig-browser-styled-runtime-v3/src/owned_form_win32.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "user32", "gdi32", "dwmapi" }) |library| win32.linkSystemLibrary(library, .{});
    const desktop = b.createModule(.{
        .root_source_file = b.path("src/desktop.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "win32", .module = win32 }},
    });

    const program = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "session", .module = session }},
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

    const input = b.createModule(.{ .root_source_file = b.path("tests/input.zig"), .target = target, .optimize = optimize });
    const proof = b.createModule(.{ .root_source_file = b.path("tests/proof.zig"), .target = target, .optimize = optimize });
    for (pages) |name| proof.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/pages/{s}", .{name})) });
    inline for (.{
        .{ "zig-browser-window", program },
        .{ "zig-browser-window-input", input },
        .{ "zig-browser-window-proof", proof },
    }) |entry| {
        entry[1].addImport("desktop", desktop);
        const compiled = b.addExecutable(.{ .name = entry[0], .root_module = entry[1] });
        window_step.dependOn(&b.addInstallArtifact(compiled, .{}).step);
    }
}

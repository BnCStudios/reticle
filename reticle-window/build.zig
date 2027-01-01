const std = @import("std");
const package = @import("browser_build");

const pages = [_][]const u8{ "start.html", "results.html", "help.html", "later.html", "held.html" };

fn sessionModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("src/session.zig"),
        .target = target,
        .optimize = optimize,
        .imports = package.modules(b, &.{ "engine", "host", "render", "layout", "storage", "dom_runtime" }, target, optimize),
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
    checks.addAnonymousImport("clipboard_text", .{ .root_source_file = b.path("src/clipboard_text.zig") });
    for (pages) |name| checks.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/pages/{s}", .{name})) });
    const filters = b.option([]const []const u8, "test-filter", "Run only tests whose full name contains this") orelse &.{};
    const tests: std.Build.TestOptions = .{ .name = "window-checks", .root_module = checks, .filters = filters };
    const test_step = b.step("test", "Check the browser without a desktop, and compile the programs for Windows and for this system");
    const unit_step = b.step("unit", "Only the checks of `test`, without the programs");
    unit_step.dependOn(&b.addRunArtifact(b.addTest(tests)).step);
    test_step.dependOn(unit_step);

    // The checks of how the window waits are in its own file. They need neither Burin nor a compositor.
    const linux_tests: ?std.Build.TestOptions = if (target.result.os.tag == .linux) .{
        .name = "linux-window-checks",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/platform_linux.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "session", .module = sessionModule(b, target, optimize) }},
        }),
        .filters = filters,
    } else null;
    if (linux_tests) |options| unit_step.dependOn(&b.addRunArtifact(b.addTest(options)).step);

    // Without Burin's host, which needs the SDK of a Mac. So it finds what a Mac would say about the Zig part.
    const check_step = b.step("check", "Find compile errors in the program and its tests, without machine code");
    // Tests of its own: those of `unit` are run, so they are linked.
    check_step.dependOn(&b.addTest(tests).step);
    if (linux_tests) |options| check_step.dependOn(&b.addTest(options).step);
    if (hostOf(target)) |_| check_step.dependOn(&b.addExecutable(.{ .name = "reticle-window", .root_module = programModule(b, target, optimize) }).step);

    package.formatCheck(b, &.{ "src", "tests" });

    const window_step = b.step("window", "Build the browser for the target; for Windows also its input process and its desktop proof");
    const windows = if (target.result.os.tag == .windows) target else b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows });
    // The Windows programs are compiled on every host, so a change that breaks them fails the tests everywhere.
    for (windowsPrograms(b, windows, optimize) orelse return) |program| {
        test_step.dependOn(&program.step);
        if (target.result.os.tag == .windows) window_step.dependOn(&b.addInstallArtifact(program, .{}).step);
    }
    if (target.result.os.tag == .windows) return;
    const program = nativeProgram(b, target, optimize) orelse return;
    test_step.dependOn(&program.step);
    window_step.dependOn(&b.addInstallArtifact(program, .{}).step);
}

fn hostOf(target: std.Build.ResolvedTarget) ?[]const u8 {
    return switch (target.result.os.tag) {
        .windows => "hosts/windows",
        .linux => "hosts/linux",
        .macos => "hosts/macos",
        else => null,
    };
}

fn programModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const program = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "session", .module = sessionModule(b, target, optimize) }},
    });
    if (target.result.os.tag == .windows) program.addImport("desktop", desktopModule(b, target, optimize));
    return program;
}

fn desktopModule(b: *std.Build, windows: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const win32 = b.createModule(.{
        .root_source_file = b.path("src/win32.zig"),
        .target = windows,
        .optimize = optimize,
    });
    inline for (.{ "user32", "gdi32", "dwmapi" }) |dll| win32.linkSystemLibrary(dll, .{});
    return b.createModule(.{
        .root_source_file = b.path("src/desktop.zig"),
        .target = windows,
        .optimize = optimize,
        .imports = &.{.{ .name = "win32", .module = win32 }},
    });
}

/// The program with Burin's desktop host for its system. Null until Burin is there, or for a system
/// without one.
fn hostedModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) ?*std.Build.Module {
    const host = hostOf(target) orelse return null;
    const burin = b.lazyDependency("burin", .{ .target = target, .optimize = optimize, .sluice = false }) orelse return null;
    const program = programModule(b, target, optimize);
    program.addIncludePath(burin.path("include"));
    program.addIncludePath(burin.path(host));
    switch (target.result.os.tag) {
        .windows => program.addCSourceFiles(.{
            .root = burin.path(host),
            .files = &.{ "burin_win32_host.c", "burin_win32_tray.c", "burin_win32_uia.c" },
            .flags = &.{ "-std=c11", "-DBURIN_WIN32_SEPARATE_TUS" },
        }),
        .linux => {
            program.addCSourceFile(.{ .file = burin.path("hosts/linux/burin_linux_tray.c"), .flags = &.{ "-std=c11", "-DBURIN_LINUX_SEPARATE_TUS" } });
            // `platform_linux.zig` says why its host looks up symbols there.
            program.addCSourceFile(.{ .file = burin.path("hosts/linux/burin_wayland.c"), .flags = &.{
                "-std=c11", "-DBURIN_LINUX_SEPARATE_TUS", "-DBURIN_LINUX_HOST_NO_MAIN", "-Ddlsym=reticle_window_find_symbol",
            } });
            inline for (.{ "dl", "m", "pthread" }) |name| program.linkSystemLibrary(name, .{});
        },
        .macos => {
            // `platform_macos.zig` has this method, which gives the host its shader.
            program.addCSourceFile(.{ .file = burin.path("hosts/macos/burin_macos.m"), .flags = &.{
                "-fobjc-arc", "-DBURIN_MACOS_HOST_NO_MAIN", "-DstringWithContentsOfFile=reticleShaderOfFile",
            } });
            const shader = b.createModule(.{ .root_source_file = b.path("src/macos_shader.zig"), .target = target, .optimize = optimize });
            shader.addAnonymousImport("uber.metal", .{ .root_source_file = burin.path("shaders/uber.metal") });
            program.addObject(b.addObject(.{ .name = "macos-shader", .root_module = shader }));
            inline for (.{ "Cocoa", "Metal", "MetalKit", "QuartzCore", "CoreText", "CoreGraphics", "Foundation" }) |name| program.linkFramework(name, .{});
            program.linkSystemLibrary("objc", .{});
        },
        else => unreachable,
    }
    // The host calls into it. It also brings DejaVu Sans Bold outlines into the program; see the README.
    program.linkLibrary(burin.artifact("burin"));
    return program;
}

fn nativeProgram(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) ?*std.Build.Step.Compile {
    return b.addExecutable(.{ .name = "reticle-window", .root_module = hostedModule(b, target, optimize) orelse return null });
}

/// The browser, the process that makes input for its proof, and the proof.
fn windowsPrograms(b: *std.Build, windows: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) ?[3]*std.Build.Step.Compile {
    const program = nativeProgram(b, windows, optimize) orelse return null;
    const desktop = desktopModule(b, windows, optimize);
    const input = b.createModule(.{ .root_source_file = b.path("tests/input.zig"), .target = windows, .optimize = optimize });
    const proof = b.createModule(.{ .root_source_file = b.path("tests/proof.zig"), .target = windows, .optimize = optimize });
    for (pages) |name| proof.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/pages/{s}", .{name})) });
    for ([_]*std.Build.Module{ input, proof }) |module| module.addImport("desktop", desktop);
    return .{
        program,
        b.addExecutable(.{ .name = "reticle-window-input", .root_module = input }),
        b.addExecutable(.{ .name = "reticle-window-proof", .root_module = proof }),
    };
}

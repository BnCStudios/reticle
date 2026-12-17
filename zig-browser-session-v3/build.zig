const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const dom_mod = b.createModule(.{
        .root_source_file = b.path("../zig-headless/src/dom.zig"),
        .target = target,
        .optimize = optimize,
    });
    const form_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-live-form/src/live_form.zig"),
        .target = target,
        .optimize = optimize,
    });
    form_mod.addImport("dom", dom_mod);

    // 1. Offline replay fixture CLI (zero network I/O, freestanding session core).
    const replay_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    replay_mod.addImport("live_form", form_mod);
    const replay_cli = b.addExecutable(.{
        .name = "zig-browser-session",
        .root_module = replay_mod,
    });
    b.installArtifact(replay_cli);

    // 2. Freestanding boundary object for offline session.zig (aarch64-freestanding).
    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const fs_dom_mod = b.createModule(.{
        .root_source_file = b.path("../zig-headless/src/dom.zig"),
        .target = freestanding_target,
        .optimize = optimize,
    });
    const fs_form_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-live-form/src/live_form.zig"),
        .target = freestanding_target,
        .optimize = optimize,
    });
    fs_form_mod.addImport("dom", fs_dom_mod);
    const fs_session_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = freestanding_target,
        .optimize = optimize,
    });
    fs_session_mod.addImport("live_form", fs_form_mod);
    const fs_obj = b.addObject(.{
        .name = "zig-browser-session-freestanding",
        .root_module = fs_session_mod,
    });

    // 3. Live Sluice loopback session CLI (pinned Sluice HTTP/1.1 + bounded redirects).
    const sluice = b.dependency("sluice", .{
        .target = target,
        .optimize = optimize,
        .profile = .core,
    });
    const loopback_mod = b.createModule(.{
        .root_source_file = b.path("src/loopback_main.zig"),
        .target = target,
        .optimize = optimize,
    });
    loopback_mod.addImport("live_form", form_mod);
    loopback_mod.addImport("sluice_client", sluice.module("client"));
    loopback_mod.addImport("sluice_core_io", sluice.module("core_io"));
    loopback_mod.addImport("sluice_http_wire", sluice.module("http_wire"));
    const loopback_cli = b.addExecutable(.{
        .name = "zig-browser-session-loopback",
        .root_module = loopback_mod,
    });
    b.installArtifact(loopback_cli);

    // Native Zig unit tests for loopback_session.zig (SSRF policy, redirect confinement, headers).
    const unit_mod = b.createModule(.{
        .root_source_file = b.path("src/loopback_session.zig"),
        .target = target,
        .optimize = optimize,
    });
    unit_mod.addImport("live_form", form_mod);
    unit_mod.addImport("sluice_client", sluice.module("client"));
    unit_mod.addImport("sluice_core_io", sluice.module("core_io"));
    unit_mod.addImport("sluice_http_wire", sluice.module("http_wire"));
    const unit_tests = b.addTest(.{ .root_module = unit_mod });
    const run_unit_tests = b.addRunArtifact(unit_tests);

    // Offline replay fixture CLI test suite (18 scenarios, zero network).
    const check_replay_cli = b.addSystemCommand(&.{ "python3", "test_cli.py" });
    check_replay_cli.addArtifactArg(replay_cli);

    // Live Sluice loopback TCP integration suite (dual local HTTPServers).
    const check_loopback_cli = b.addSystemCommand(&.{ "python3", "tests/loopback_session_test.py" });
    check_loopback_cli.addArtifactArg(loopback_cli);

    const freestanding_step = b.step("freestanding", "Compile offline session core for aarch64-freestanding");
    freestanding_step.dependOn(&fs_obj.step);

    const test_step = b.step("test", "Run native unit tests, offline replay CLI suite, and live loopback CLI suite");
    test_step.dependOn(&run_unit_tests.step);
    test_step.dependOn(&check_replay_cli.step);
    test_step.dependOn(&check_loopback_cli.step);

    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") },
        .check = true,
    });

    const audit = b.step("audit", "Check formatting, freestanding boundary, unit tests, replay CLI, and live loopback CLI");
    audit.dependOn(&fmt.step);
    audit.dependOn(freestanding_step);
    audit.dependOn(test_step);
}

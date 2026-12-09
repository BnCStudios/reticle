const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const evidence = b.addExecutable(.{ .name = "zig-browser-evidence", .root_module = b.createModule(.{
        .root_source_file = b.path("src/evidence.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    evidence.root_module.addImport("sinebar", b.dependency("sinebar", .{
        .target = target,
        .optimize = optimize,
    }).module("sinebar"));
    b.installArtifact(evidence);

    const form = b.createModule(.{
        .root_source_file = b.path("../zig-browser-live-form/src/live_form.zig"),
        .target = target,
        .optimize = optimize,
    });
    form.addImport("dom", b.createModule(.{
        .root_source_file = b.path("../zig-headless/src/dom.zig"),
        .target = target,
        .optimize = optimize,
    }));
    const browser = b.addExecutable(.{ .name = "zig-browser-session", .root_module = b.createModule(.{
        .root_source_file = b.path("../zig-browser-session-v3/src/main.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    browser.root_module.addImport("live_form", form);
    b.installArtifact(browser);

    const exercises = b.addSystemCommand(&.{ "python3", "test_replay.py" });
    exercises.addArtifactArg(browser);
    exercises.addArtifactArg(evidence);
    const test_step = b.step("test", "Record and verify actual native browser runs");
    test_step.dependOn(&exercises.step);
    const fmt = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true });
    const audit = b.step("audit", "Check formatting and fresh-process SBTR fixture replay");
    audit.dependOn(&fmt.step);
    audit.dependOn(test_step);
}

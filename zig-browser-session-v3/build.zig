const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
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
    module.addImport("live_form", form);
    const cli = b.addExecutable(.{ .name = "zig-browser-session", .root_module = module });
    b.installArtifact(cli);
    const test_step = b.step("test", "Check action and navigation via the installed CLI entry point");
    const check_cli = b.addSystemCommand(&.{ "python3", "test_cli.py" });
    check_cli.addArtifactArg(cli);
    test_step.dependOn(&check_cli.step);
    const fmt = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true });
    const audit = b.step("audit", "Check formatting and test the CLI");
    audit.dependOn(&fmt.step);
    audit.dependOn(test_step);
}

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const cli = b.addExecutable(.{ .name = "zig-browser-events", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.installArtifact(cli);
    const unit = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const cli_check = b.addSystemCommand(&.{ "python3", "-B", "test_cli.py" });
    cli_check.addArtifactArg(cli);
    const test_step = b.step("test", "Exercise the native event core and CLI");
    test_step.dependOn(&b.addRunArtifact(unit).step);
    test_step.dependOn(&cli_check.step);
    const audit = b.step("audit", "Check formatting and run tests");
    audit.dependOn(test_step);
    audit.dependOn(&b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true }).step);
}

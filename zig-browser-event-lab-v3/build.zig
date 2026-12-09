const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const cli = b.addExecutable(.{ .name = "zig-event-lab", .root_module = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.installArtifact(cli);
    const unit = b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/event.zig"),
        .target = target,
        .optimize = optimize,
    }) }));
    const cli_test = b.addSystemCommand(&.{ "python3", "test/test_cli.py" });
    cli_test.setCwd(b.path("."));
    cli_test.addArtifactArg(cli);
    const test_step = b.step("test", "Verify typed listener bridge with actual native CLI and Node");
    test_step.dependOn(&unit.step);
    test_step.dependOn(&cli_test.step);
    const fmt = b.addFmt(.{ .paths = &.{ b.path("src"), b.path("build.zig") }, .check = true });
    const audit = b.step("audit", "Build, test and check formatting");
    audit.dependOn(test_step);
    audit.dependOn(&fmt.step);
}

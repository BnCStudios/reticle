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
    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const freestanding_obj = b.addObject(.{
        .name = "zig-browser-events-freestanding",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/freestanding.zig"),
            .target = freestanding_target,
            .optimize = optimize,
        }),
    });
    const unit = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const cli_check = b.addSystemCommand(&.{ "python3", "-B", "test_cli.py" });
    cli_check.addArtifactArg(cli);
    const freestanding_step = b.step("freestanding", "Compile event core for aarch64-freestanding");
    freestanding_step.dependOn(&freestanding_obj.step);
    const test_step = b.step("test", "Exercise the native event core and CLI");
    test_step.dependOn(&b.addRunArtifact(unit).step);
    test_step.dependOn(&cli_check.step);
    const audit = b.step("audit", "Check formatting, freestanding boundary, and tests");
    audit.dependOn(freestanding_step);
    audit.dependOn(test_step);
    audit.dependOn(&b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true }).step);
}

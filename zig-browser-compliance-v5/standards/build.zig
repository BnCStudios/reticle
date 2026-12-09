const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.createModule(.{
        .root_source_file = b.path("harness.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addImport("vm", b.createModule(.{
        .root_source_file = b.path("../../zig-browser-js-core-v4/src/vm.zig"),
        .target = target,
        .optimize = optimize,
    }));
    b.installArtifact(b.addExecutable(.{ .name = "zig-test262-subset", .root_module = module }));
}

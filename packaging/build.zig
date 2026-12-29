//! Tests of the installers against a server on this machine. The program that they install there is a small stand-in.
const std = @import("std");
const package = @import("browser_build");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    package.formatCheck(b, &.{"src"});

    const stand_in = b.addExecutable(.{ .name = "stand-in", .root_module = b.createModule(.{
        .root_source_file = b.path("src/stand_in.zig"),
        .target = target,
        .optimize = optimize,
        .strip = true,
    }) });
    const site = b.createModule(.{
        .root_source_file = b.dependency("host", .{ .target = target, .optimize = optimize }).path("src/test_server.zig"),
        .target = target,
        .optimize = optimize,
    });
    const paths = b.addOptions();
    paths.addOptionPath("program", stand_in.getEmittedBin());
    const tests = b.addTest(.{
        .name = "packaging-tests",
        .filters = b.option([]const []const u8, "test-filter", "Run only tests whose full name contains this") orelse &.{},
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "site", .module = site }},
        }),
    });
    tests.root_module.addOptions("paths", paths);
    const run = b.addRunArtifact(tests);
    run.setCwd(b.path("."));
    for ([_][]const u8{ "install.sh", "install.ps1", "npm/package.json", "npm/reticle.js" }) |file| run.addFileInput(b.path(file));
    b.step("test", "Run the installers of this system").dependOn(&run.step);
}

const std = @import("std");
const package = @import("browser_build");
const Import = std.Build.Module.Import;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_step = b.step("test", "Run every test, some of them against the built program");
    package.formatCheck(b, &.{"src"});

    const realtime: Import = .{ .name = "realtime", .module = b.dependency("sluice", .{ .target = target, .optimize = optimize }).module("realtime") };
    const punch: Import = .{ .name = "punch", .module = b.dependency("punch", .{ .target = target, .optimize = optimize }).module("punch") };
    const used = package.modules(b, &.{ "dom_runtime", "engine", "host", "mcp", "pdf", "render", "storage" }, target, optimize);
    const imports = std.mem.concat(b.allocator, Import, &.{ used, &.{ realtime, punch } }) catch @panic("OOM");

    const program = b.addExecutable(.{ .name = "reticle", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = if (optimize == .debug) null else true,
        .imports = imports,
    }) });
    b.installArtifact(program);
    const run = b.addRunArtifact(program);
    run.addPassthruArgs();
    b.step("run", "Run the program with the arguments after --").dependOn(&run.step);

    const paths = b.addOptions();
    paths.addOptionPath("program", program.getEmittedBin());
    const site = b.createModule(.{ .root_source_file = b.dependency("host", .{ .target = target, .optimize = optimize }).path("src/test_server.zig"), .target = target, .optimize = optimize });
    const tests = b.addTest(.{
        .name = "cli-tests",
        .filters = b.option([]const []const u8, "test-filter", "Run only tests whose full name contains this") orelse &.{},
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
            .imports = std.mem.concat(b.allocator, Import, &.{ imports, package.modules(b, &.{"media"}, target, optimize), &.{.{ .name = "site", .module = site }} }) catch @panic("OOM"),
        }),
    });
    tests.root_module.addOptions("paths", paths);
    // Each holds the whole engine and takes up to 3 GB to compile, so they take turns.
    tests.step.dependOn(&program.step);
    test_step.dependOn(&b.addRunArtifact(tests).step);
}

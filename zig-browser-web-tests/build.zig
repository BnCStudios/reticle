const std = @import("std");

const package = @import("browser_build");
const Import = std.Build.Module.Import;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core: Import = .{ .name = "web_tests", .module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    }) };
    const engine = package.modules(b, &.{ "engine", "dom_runtime" }, target, optimize);
    const paired = b.dependency("paired", .{ .target = target, .optimize = optimize });
    const driver = [_]Import{
        .{ .name = "paired", .module = paired.module("paired") },
        .{ .name = "launch", .module = paired.module("launch") },
    };

    const child = b.addExecutable(.{ .name = "zig-browser-web-tests-engine", .root_module = b.createModule(.{
        .root_source_file = b.path("src/child.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core, engine[0], engine[1] },
    }) });
    const runner = b.addExecutable(.{ .name = "zig-browser-web-tests", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core, driver[0], driver[1] },
    }) });
    const compare = b.addExecutable(.{ .name = "zig-browser-web-tests-compare", .root_module = b.createModule(.{
        .root_source_file = b.path("src/compare_main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{core},
    }) });
    b.installArtifact(child);
    const install_runner = b.addInstallArtifact(runner, .{});
    b.getInstallStep().dependOn(&install_runner.step);
    b.step("runner", "Build only the program that runs the tests, for the host with Chrome").dependOn(&install_runner.step);
    b.installArtifact(compare);

    const test_step = b.step("test", "Run the runner's own tests; no checkout, browser or network beyond this machine");
    const suites = [_]struct { file: []const u8, imports: []const Import }{
        .{ .file = "src/tests.zig", .imports = &.{core} },
        .{ .file = "src/engine_tests.zig", .imports = &.{ core, engine[0], engine[1] } },
        .{ .file = "src/server_tests.zig", .imports = &.{core} },
        .{ .file = "src/spawn_tests.zig", .imports = &.{core} },
    };
    for (suites) |suite| {
        const tests = b.addTest(.{ .name = std.fs.path.stem(suite.file), .root_module = b.createModule(.{
            .root_source_file = b.path(suite.file),
            .target = target,
            .optimize = optimize,
            .imports = suite.imports,
        }) });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }

    package.formatCheck(b, &.{"src"});
}

const std = @import("std");
const package = @import("browser_build");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_step = b.step("test", "Run every test, one of them over stdio against a built program");
    package.formatCheck(b, &.{ "src", "tests" });
    const turret = b.lazyDependency("turret", .{ .target = target, .optimize = optimize }) orelse return;

    // Stands in for `zig-browser-host`, whose names and types it has.
    const host = b.createModule(.{
        .root_source_file = b.path("tests/host.zig"),
        .target = target,
        .optimize = optimize,
        .imports = package.modules(b, &.{ "engine", "fetch", "storage" }, target, optimize),
    });
    const module = b.addModule("mcp", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = package.modules(b, &.{ "engine", "devtools", "dom_runtime", "layout", "storage" }, target, optimize),
    });
    module.addImport("turret", turret.module("turret"));
    module.addImport("host", host);

    const program = b.addExecutable(.{ .name = "zig-browser-mcp-test", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/serve.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "mcp", .module = module }, .{ .name = "host", .module = host } },
    }) });
    const paths = b.addOptions();
    paths.addOptionPath("program", program.getEmittedBin());

    // Each of these holds the whole engine, and compiling it takes up to 3 GB, so they take turns.
    var previous = &program.step;
    const own = b.addTest(.{ .name = "mcp", .root_module = module });
    own.step.dependOn(previous);
    previous = &own.step;
    test_step.dependOn(&b.addRunArtifact(own).step);
    for ([_][]const u8{ "tests/tools.zig", "tests/stdio.zig" }) |file| {
        const root = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = package.modules(b, &.{"media"}, target, optimize),
        });
        root.addImport("mcp", module);
        root.addImport("host", host);
        root.addImport("turret", turret.module("turret"));
        root.addOptions("paths", paths);
        const tests = b.addTest(.{ .name = std.fs.path.stem(file), .root_module = root });
        tests.step.dependOn(previous);
        previous = &tests.step;
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }
}

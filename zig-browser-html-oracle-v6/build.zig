const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    const dom = b.createModule(.{
        .root_source_file = b.path("../zig-headless/src/dom.zig"),
        .target = target,
        .optimize = optimize,
    });
    root.addImport("dom", dom);
    root.addImport("js_vm", b.createModule(.{
        .root_source_file = b.path("../zig-browser-js-core-v4/src/vm.zig"),
        .target = target,
        .optimize = optimize,
    }));
    const app = b.addExecutable(.{ .name = "zig-html-tree", .root_module = root });
    b.installArtifact(app);
    const audit = b.step("audit", "Verify strict parser and browser tree contracts and formatting");
    const tests = b.step("test", "Run the parser and browser tree tests");
    audit.dependOn(tests);
    const native = b.addRunArtifact(b.addTest(.{ .root_module = dom }));
    tests.dependOn(&native.step);
    const browser = b.createModule(.{ .root_source_file = b.path("src/browser_tree.zig"), .target = target, .optimize = optimize });
    browser.addImport("dom", dom);
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = browser })).step);
    const serialization = b.createModule(.{ .root_source_file = b.path("src/serialize.zig"), .target = target, .optimize = optimize });
    serialization.addImport("dom", dom);
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = serialization })).step);
    const bytes = b.createModule(.{ .root_source_file = b.path("src/html_bytes.zig"), .target = target, .optimize = optimize });
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = bytes })).step);
    audit.dependOn(&b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true }).step);
}

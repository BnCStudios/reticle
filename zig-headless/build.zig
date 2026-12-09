const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dom = b.addModule("dom", .{ .root_source_file = b.path("src/dom.zig"), .target = target, .optimize = optimize });
    const burin = b.dependency("burin", .{ .target = target, .optimize = optimize, .sluice = false }).module("burin");
    const http_wire = b.dependency("sluice", .{ .target = target, .optimize = optimize, .profile = .core }).module("http_wire");
    const sinebar = b.dependency("sinebar", .{ .target = target, .optimize = optimize }).module("sinebar");
    const response = b.addModule("response", .{ .root_source_file = b.path("src/response.zig"), .target = target, .optimize = optimize });
    response.addImport("http_wire", http_wire);
    response.addImport("dom", dom);
    const preview = b.addModule("preview", .{ .root_source_file = b.path("src/preview.zig"), .target = target, .optimize = optimize });
    preview.addImport("burin", burin);
    preview.addImport("dom", dom);
    const exe = b.addExecutable(.{ .name = "zig-headless", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    exe.root_module.addImport("dom", dom);
    exe.root_module.addImport("response", response);
    exe.root_module.addImport("preview", preview);
    b.installArtifact(exe);

    const dom_tests = b.addRunArtifact(b.addTest(.{ .root_module = dom }));
    const test_dom = b.step("test-dom", "Test bounded local HTML parsing");
    test_dom.dependOn(&dom_tests.step);
    const replay = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/dom_test.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    replay.root_module.addImport("dom", dom);
    replay.root_module.addImport("sinebar", sinebar);
    test_dom.dependOn(&b.addRunArtifact(replay).step);
    const test_response = b.step("test-response", "Test Sluice HTTP response fixture ingestion");
    test_response.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = response })).step);
    const cli_test = b.addRunArtifact(exe);
    cli_test.addArgs(&.{ "inspect", "fixtures/hello.html" });
    cli_test.expectStdOutEqual(@embedFile("fixtures/hello.expected.json"));
    const http_test = b.addRunArtifact(exe);
    http_test.addArgs(&.{ "inspect-http", "fixtures/hello.http" });
    http_test.expectStdOutEqual(@embedFile("fixtures/hello.expected.json"));
    const svg_test = b.addRunArtifact(exe);
    svg_test.addArgs(&.{ "preview-svg", "fixtures/hello.html" });
    svg_test.expectStdOutEqual(@embedFile("fixtures/hello.expected.svg"));
    const test_cli = b.step("test-cli", "Test executable on a fixture");
    test_cli.dependOn(&cli_test.step);
    test_cli.dependOn(&http_test.step);
    test_cli.dependOn(&svg_test.step);

    const tests = b.step("test", "Run all tests");
    tests.dependOn(test_dom);
    tests.dependOn(test_cli);
    tests.dependOn(test_response);
    const fmt = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src"), b.path("tools") }, .check = true });
    const boundaries = b.step("audit-boundaries", "Check formatting and compile consumer boundaries");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&exe.step);
    const free_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const free_dom = b.createModule(.{ .root_source_file = b.path("src/dom.zig"), .target = free_target, .optimize = .ReleaseSafe });
    const free_gate = b.addObject(.{ .name = "dom-boundary", .root_module = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = free_target,
        .optimize = .ReleaseSafe,
    }) });
    free_gate.root_module.addImport("dom", free_dom);
    boundaries.dependOn(&free_gate.step);
    const audit_map = b.addExecutable(.{ .name = "audit-map", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/audit_map.zig"),
        .target = b.graph.host,
        .optimize = .Debug,
    }) });
    b.step("audit-map", "Print a live package map and test counts (informational)").dependOn(&b.addRunArtifact(audit_map).step);
    const audit = b.step("audit", "Run tests and enforced invariants");
    audit.dependOn(tests);
    audit.dependOn(boundaries);
}

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sluice = b.dependency("sluice", .{ .target = target, .optimize = optimize, .profile = .core });
    const mod = b.createModule(.{ .root_source_file = b.path("src/main.zig"), .target = target, .optimize = optimize });
    mod.addImport("client", sluice.module("client"));
    mod.addImport("http_wire", sluice.module("http_wire"));
    const cli = b.addExecutable(.{ .name = "sluice-loopback", .root_module = mod });
    b.installArtifact(cli);

    const socket_test = b.addSystemCommand(&.{ "python3", "tests/socket_test.py" });
    socket_test.addArtifactArg(cli);
    b.step("test-loopback", "Test Sluice against a one-shot TCP fixture").dependOn(&socket_test.step);
    b.step("test", "Run all tests").dependOn(&socket_test.step);
    const fmt = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") }, .check = true });
    const boundaries = b.step("audit-boundaries", "Check formatting and build the only transport consumer");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&cli.step);
    const map = b.addSystemCommand(&.{ "python3", "tests/audit_map.py" });
    b.step("audit-map", "Map source and tests to their verification targets").dependOn(&map.step);
    const audit = b.step("audit", "Run production-boundary and live socket checks");
    audit.dependOn(boundaries);
    audit.dependOn(&socket_test.step);
}

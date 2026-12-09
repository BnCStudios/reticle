const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const options = .{ .target = target, .optimize = optimize };
    const burin = b.dependency("burin", .{ .target = target, .optimize = optimize, .sluice = false }).module("burin");
    const parser_options: std.Build.Module.CreateOptions = .{
        .root_source_file = b.path("../zig-headless/src/dom.zig"),
        .target = target,
        .optimize = optimize,
    };
    const form = b.createModule(.{
        .root_source_file = b.path("../zig-browser-live-form/src/live_form.zig"),
        .target = target,
        .optimize = optimize,
    });
    form.addImport("dom", b.createModule(parser_options));
    const layout = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout/layout.zig"),
        .target = target,
        .optimize = optimize,
    });

    const paint = b.createModule(.{
        .root_source_file = b.path("../zig-browser-painted-frame/src/painted_frame.zig"),
        .target = target,
        .optimize = optimize,
    });
    paint.addImport("burin", burin);
    paint.addImport("live_form", form);
    paint.addImport("flow_layout", layout);

    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = options.target,
        .optimize = options.optimize,
    });
    root.addImport("live_form", form);
    root.addImport("painted_frame", paint);
    const sluice = b.dependency("sluice", .{ .target = target, .optimize = optimize, .profile = .core });
    const transport = b.createModule(.{ .root_source_file = b.path("../zig-browser-runtime-v3/src/transport.zig"), .target = target, .optimize = optimize });
    transport.addImport("client", sluice.module("client"));
    transport.addImport("http_wire", sluice.module("http_wire"));
    root.addImport("transport", transport);
    const cli = b.addExecutable(.{ .name = "zig-browser-history", .root_module = root });
    b.installArtifact(cli);
    const integration = b.addSystemCommand(&.{ "python3", "tests/history_test.py" });
    integration.addArtifactArg(cli);
    const tests = b.step("test", "Test the public entry point against real loopback sockets");
    tests.dependOn(&integration.step);
    const formatting = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") }, .check = true });
    const audit = b.step("audit", "Check formatting and run integration tests");
    audit.dependOn(tests);
    audit.dependOn(&formatting.step);
}

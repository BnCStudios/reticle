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
        .root_source_file = b.path("src/painted_frame.zig"),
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
    const cli = b.addExecutable(.{ .name = "painted-frame", .root_module = root });
    b.installArtifact(cli);
    const integration = b.addRunArtifact(b.addTest(.{ .root_module = paint }));
    const geometry = b.addRunArtifact(cli);
    geometry.addArg("geometry");
    geometry.setStdIn(.{ .bytes = @embedFile("fixtures/volunteer.html") });
    geometry.expectStdOutEqual("{\"schema\":1,\"generation\":1,\"viewport\":{\"width\":450,\"height\":240,\"scroll_y\":0},\"actions\":[{\"id\":9,\"rect\":{\"x\":16,\"y\":142,\"width\":418,\"height\":34}}]}\n");
    const svg = b.addRunArtifact(cli);
    svg.addArg("svg");
    svg.setStdIn(.{ .bytes = @embedFile("fixtures/volunteer.html") });
    svg.expectExitCode(0);
    const tests = b.step("test", "Verify projection and public CLI");
    tests.dependOn(&integration.step);
    tests.dependOn(&geometry.step);
    tests.dependOn(&svg.step);

    const formatting = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") }, .check = true });
    const audit = b.step("audit", "Run the integration and formatting checks");
    audit.dependOn(tests);
    audit.dependOn(&formatting.step);
}

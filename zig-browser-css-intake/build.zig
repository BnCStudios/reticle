const std = @import("std");

fn core(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const module = b.createModule(.{ .root_source_file = b.path("src/intake.zig"), .target = target, .optimize = optimize });
    const paths = .{
        .{ "dom", "../zig-headless/src/dom.zig" },
        .{ "cascade", "../zig-browser-style/src/cascade.zig" },
        .{ "layout", "../zig-browser-layout/layout.zig" },
    };
    inline for (paths) |dependency| {
        module.addImport(dependency[0], b.createModule(.{ .root_source_file = b.path(dependency[1]), .target = target, .optimize = optimize }));
    }
    return module;
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = core(b, target, optimize);
    const cli = b.addExecutable(.{ .name = "zig-css-intake", .root_module = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    cli.root_module.addImport("intake", module);
    b.installArtifact(cli);
    const native = b.addRunArtifact(b.addTest(.{ .root_module = module }));
    const cli_tests = b.addSystemCommand(&.{ "python3", "test/test_cli.py" });
    cli_tests.setCwd(b.path("."));
    cli_tests.addArtifactArg(cli);
    const test_step = b.step("test", "Test real HTML to computed style to layout and JSON");
    test_step.dependOn(&native.step);
    test_step.dependOn(&cli_tests.step);
    const check = b.addFmt(.{ .paths = &.{ b.path("src"), b.path("build.zig") }, .check = true });
    const audit = b.step("audit", "Run the tests and require clean formatting");
    audit.dependOn(test_step);
    audit.dependOn(&check.step);
    const pure_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const pure = b.addObject(.{ .name = "css-intake-boundary", .root_module = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = pure_target,
        .optimize = .ReleaseSafe,
    }) });
    pure.root_module.addImport("intake", core(b, pure_target, .ReleaseSafe));
    audit.dependOn(&pure.step);
}

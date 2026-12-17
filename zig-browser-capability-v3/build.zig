const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const caisson_mod = b.dependency("caisson", .{
        .target = target,
        .optimize = optimize,
    }).module("caisson");

    const boundary = b.addModule("boundary", .{
        .root_source_file = b.path("src/boundary.zig"),
        .target = target,
        .optimize = optimize,
    });
    boundary.addImport("caisson", caisson_mod);

    const exe = b.addExecutable(.{
        .name = "zig-browser-capability",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.addImport("boundary", boundary);
    b.installArtifact(exe);

    const boundary_tests = b.addRunArtifact(b.addTest(.{ .root_module = boundary }));
    const test_capability = b.step("test-capability", "Test fail-closed value-blind Caisson capability boundary");
    test_capability.dependOn(&boundary_tests.step);

    const cli_demo = b.addRunArtifact(exe);
    cli_demo.addArgs(&.{"demo"});
    const test_cli = b.step("test-cli", "Run native capability boundary CLI on synthetic fixtures");
    test_cli.dependOn(&cli_demo.step);

    const tests = b.step("test", "Run all capability boundary tests");
    tests.dependOn(test_capability);
    tests.dependOn(test_cli);

    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") },
        .check = true,
    });

    const boundaries = b.step("audit-boundaries", "Check formatting and freestanding compile boundary");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&exe.step);

    const free_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const free_caisson = b.dependency("caisson", .{
        .target = free_target,
        .optimize = .ReleaseSafe,
    }).module("caisson");
    const free_boundary = b.createModule(.{
        .root_source_file = b.path("src/boundary.zig"),
        .target = free_target,
        .optimize = .ReleaseSafe,
    });
    free_boundary.addImport("caisson", free_caisson);

    const free_gate = b.addObject(.{
        .name = "capability-boundary",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/freestanding.zig"),
            .target = free_target,
            .optimize = .ReleaseSafe,
        }),
    });
    free_gate.root_module.addImport("boundary", free_boundary);
    boundaries.dependOn(&free_gate.step);

    const audit = b.step("audit", "Run tests and enforced capability boundaries");
    audit.dependOn(tests);
    audit.dependOn(boundaries);
}

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const isolation = b.addModule("isolation", .{
        .root_source_file = b.path("src/isolation.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "zig-browser-worker",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.addImport("isolation", isolation);
    b.installArtifact(exe);

    const isolation_tests = b.addRunArtifact(b.addTest(.{ .root_module = isolation }));
    const test_worker = b.step("test-worker", "Test worker origin/session isolation and bounded transactional commits");
    test_worker.dependOn(&isolation_tests.step);

    const cli_demo = b.addRunArtifact(exe);
    cli_demo.addArgs(&.{"demo"});
    const test_cli = b.step("test-cli", "Run native worker isolation CLI on synthetic fixtures");
    test_cli.dependOn(&cli_demo.step);

    const tests = b.step("test", "Run all worker isolation tests");
    tests.dependOn(test_worker);
    tests.dependOn(test_cli);

    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") },
        .check = true,
    });

    const boundaries = b.step("audit-boundaries", "Check formatting and freestanding compile boundary");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&exe.step);

    const free_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const free_isolation = b.createModule(.{
        .root_source_file = b.path("src/isolation.zig"),
        .target = free_target,
        .optimize = .ReleaseSafe,
    });
    const free_gate = b.addObject(.{
        .name = "worker-isolation-boundary",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/freestanding.zig"),
            .target = free_target,
            .optimize = .ReleaseSafe,
        }),
    });
    free_gate.root_module.addImport("isolation", free_isolation);
    boundaries.dependOn(&free_gate.step);

    const audit = b.step("audit", "Run tests and enforced worker isolation boundaries");
    audit.dependOn(tests);
    audit.dependOn(boundaries);
}

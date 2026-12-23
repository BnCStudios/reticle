const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const storage_mod = b.addModule("storage_v2", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "storage_v2", .module = storage_mod },
        },
    });
    const tests = b.addTest(.{
        .root_module = test_mod,
    });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run zig-browser-storage-v2 unit tests");
    test_step.dependOn(&run_tests.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig source formatting");
    fmt_step.dependOn(&fmt_check.step);

    const fs_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const fs_mod = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = fs_target,
        .optimize = .ReleaseSafe,
    });
    const fs_obj = b.addObject(.{
        .name = "zig-browser-storage-v2-fs",
        .root_module = fs_mod,
    });
    const fs_step = b.step("freestanding", "Verify aarch64-freestanding compilation");
    fs_step.dependOn(&fs_obj.step);
}

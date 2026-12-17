const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const scoreboard_mod = b.addModule("browser_scoreboard", .{
        .root_source_file = b.path("src/scoreboard.zig"),
        .target = target,
        .optimize = optimize,
    });

    const main_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "scoreboard", .module = scoreboard_mod },
        },
    });

    const exe = b.addExecutable(.{
        .name = "zig-browser-scoreboard",
        .root_module = main_mod,
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    const matrix_step = b.step("matrix", "Emit the exact-head Chromium scoreboard matrix JSON");
    matrix_step.dependOn(&run_cmd.step);

    const scoreboard_tests = b.addRunArtifact(b.addTest(.{ .root_module = scoreboard_mod }));
    const main_tests = b.addRunArtifact(b.addTest(.{ .root_module = main_mod }));
    const test_step = b.step("test", "Run scoreboard unit tests");
    test_step.dependOn(&scoreboard_tests.step);
    test_step.dependOn(&main_tests.step);

    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const freestanding_core = b.createModule(.{
        .root_source_file = b.path("src/scoreboard.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const freestanding_verify = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "scoreboard", .module = freestanding_core },
        },
    });
    const freestanding_obj = b.addObject(.{
        .name = "scoreboard-freestanding-proof",
        .root_module = freestanding_verify,
    });
    const freestanding_step = b.step("freestanding", "Verify aarch64-freestanding compilation of scoreboard core");
    freestanding_step.dependOn(&freestanding_obj.step);

    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig formatting across build.zig and src/");
    fmt_step.dependOn(&fmt.step);

    const audit_step = b.step("audit", "Run formatting, unit tests, freestanding proof, and matrix smoke check");
    audit_step.dependOn(fmt_step);
    audit_step.dependOn(test_step);
    audit_step.dependOn(freestanding_step);
    audit_step.dependOn(matrix_step);
}

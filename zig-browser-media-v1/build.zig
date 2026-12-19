const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const media_mod = b.addModule("media", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = media_mod;

    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
    });
    const freestanding_obj = b.addObject(.{
        .name = "zig-browser-media-freestanding",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/freestanding.zig"),
            .target = freestanding_target,
            .optimize = optimize,
        }),
    });

    const unit = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const freestanding_step = b.step("freestanding", "Compile media decoder core for aarch64-freestanding");
    freestanding_step.dependOn(&freestanding_obj.step);

    const test_step = b.step("test", "Run media decoder unit and adversarial tests");
    test_step.dependOn(&b.addRunArtifact(unit).step);

    const fmt_check_step = b.step("fmt-check", "Verify Zig formatting");
    const fmt_check = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true });
    fmt_check_step.dependOn(&fmt_check.step);

    const audit = b.step("audit", "Check formatting, freestanding boundary, and tests");
    audit.dependOn(freestanding_step);
    audit.dependOn(test_step);
    audit.dependOn(fmt_check_step);
}

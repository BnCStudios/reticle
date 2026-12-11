const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("browser_layout", .{
        .root_source_file = b.path("layout.zig"),
        .target = target,
        .optimize = optimize,
    });
    const test_run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
    const focused = b.step("test-layout", "Test layout, clipping and action geometry");
    focused.dependOn(&test_run.step);
    b.step("test", "Run all tests").dependOn(focused);
    const verify = b.createModule(.{
        .root_source_file = b.path("freestanding.zig"),
        .target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding }),
        .optimize = .ReleaseSafe,
    });
    const probe = b.addObject(.{ .name = "layout-boundary-proof", .root_module = verify });
    const fmt = b.addFmt(.{
        .paths = &.{b.path(".")},
        .exclude_paths = &.{ b.path(".zig-cache"), b.path("zig-out") },
        .check = true,
    });
    b.step("audit-format", "Check formatting across the layout package").dependOn(&fmt.step);
    const boundaries = b.step("audit-boundaries", "Check formatting and compile without an OS");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&probe.step);
    const audit = b.step("audit", "Run layout tests and boundary checks");
    audit.dependOn(focused);
    audit.dependOn(boundaries);
    const map = b.addSystemCommand(&.{ "wc", "-l", "layout.zig", "freestanding.zig", "build.zig" });
    map.setCwd(b.path("."));
    b.step("audit-map", "Print live source line counts, without enforcing limits").dependOn(&map.step);
}

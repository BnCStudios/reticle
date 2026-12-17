const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const cascade_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/cascade.zig"),
        .target = target,
        .optimize = optimize,
    });
    const layout_mod = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout/layout.zig"),
        .target = target,
        .optimize = optimize,
    });
    const styled_flow_mod = b.addModule("browser_styled_flow", .{
        .root_source_file = b.path("styled_flow.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "cascade", .module = cascade_mod },
            .{ .name = "layout", .module = layout_mod },
        },
    });

    const test_run = b.addRunArtifact(b.addTest(.{ .root_module = styled_flow_mod }));
    const focused = b.step("test-styled-flow", "Test CSS cascade to bounded layout styled flow integration");
    focused.dependOn(&test_run.step);
    b.step("test", "Run all tests").dependOn(focused);

    const freestanding_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const freestanding_cascade = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/cascade.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const freestanding_layout = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout/layout.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
    });
    const freestanding_sf = b.createModule(.{
        .root_source_file = b.path("styled_flow.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "cascade", .module = freestanding_cascade },
            .{ .name = "layout", .module = freestanding_layout },
        },
    });
    const verify = b.createModule(.{
        .root_source_file = b.path("freestanding.zig"),
        .target = freestanding_target,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "styled_flow", .module = freestanding_sf },
        },
    });
    const probe = b.addObject(.{ .name = "styled-flow-boundary-proof", .root_module = verify });

    const fmt = b.addFmt(.{
        .paths = &.{b.path(".")},
        .exclude_paths = &.{ b.path(".zig-cache"), b.path("zig-out") },
        .check = true,
    });
    b.step("audit-format", "Check formatting across the styled-flow package").dependOn(&fmt.step);

    const boundaries = b.step("audit-boundaries", "Check formatting and compile without an OS");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&probe.step);

    const audit = b.step("audit", "Run styled-flow tests and boundary checks");
    audit.dependOn(focused);
    audit.dependOn(boundaries);
}

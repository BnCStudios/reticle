const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const sluice_dep = b.dependency("sluice", .{
        .target = target,
        .optimize = optimize,
        .profile = .core,
    });
    const burin_dep = b.dependency("burin", .{
        .target = target,
        .optimize = optimize,
        .sluice = false,
    });

    const root_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "burin", .module = burin_dep.module("burin") },
            .{ .name = "sluice_client", .module = sluice_dep.module("client") },
            .{ .name = "sluice_core_io", .module = sluice_dep.module("core_io") },
            .{ .name = "sluice_http_wire", .module = sluice_dep.module("http_wire") },
        },
    });

    const exe = b.addExecutable(.{
        .name = "zig-browser-display-v1",
        .root_module = root_mod,
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the real-web display pipeline CLI");
    run_step.dependOn(&run_cmd.step);

    const test_step = b.step("test", "Run all unit and end-to-end display pipeline tests");
    const test_files = [_][]const u8{
        "src/url.zig",
        "src/html.zig",
        "src/css.zig",
        "src/layout.zig",
        "src/paint.zig",
        "src/fetch.zig",
        "src/pipeline.zig",
    };

    for (test_files) |tf| {
        const tmod = b.createModule(.{
            .root_source_file = b.path(tf),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "burin", .module = burin_dep.module("burin") },
                .{ .name = "sluice_client", .module = sluice_dep.module("client") },
                .{ .name = "sluice_core_io", .module = sluice_dep.module("core_io") },
                .{ .name = "sluice_http_wire", .module = sluice_dep.module("http_wire") },
            },
        });
        const unit_tests = b.addTest(.{
            .root_module = tmod,
        });
        const run_tests = b.addRunArtifact(unit_tests);
        test_step.dependOn(&run_tests.step);
    }

    const fmt_step = b.step("fmt-check", "Verify Zig formatting");
    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    fmt_step.dependOn(&fmt.step);
}

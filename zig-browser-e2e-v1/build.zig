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
    const sinebar_dep = b.dependency("sinebar", .{
        .target = target,
        .optimize = optimize,
    });

    const display_paint_mod = b.createModule(.{
        .root_source_file = b.path("src/display_paint.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "burin", .module = burin_dep.module("burin") },
        },
    });

    const replay_oracle_mod = b.createModule(.{
        .root_source_file = b.path("src/replay_oracle.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sinebar", .module = sinebar_dep.module("sinebar") },
            .{ .name = "display_paint", .module = display_paint_mod },
        },
    });

    const loopback_fetch_mod = b.createModule(.{
        .root_source_file = b.path("src/loopback_fetch.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sluice_client", .module = sluice_dep.module("client") },
            .{ .name = "sluice_core_io", .module = sluice_dep.module("core_io") },
            .{ .name = "sluice_http_wire", .module = sluice_dep.module("http_wire") },
        },
    });

    const exe = b.addExecutable(.{
        .name = "zig-browser-e2e",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "loopback_fetch", .module = loopback_fetch_mod },
                .{ .name = "display_paint", .module = display_paint_mod },
                .{ .name = "replay_oracle", .module = replay_oracle_mod },
            },
        }),
    });
    b.installArtifact(exe);

    const test_unit_step = b.step("test-unit", "Run unit tests for display_paint, replay_oracle, and loopback_fetch");
    test_unit_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .name = "test-display-paint",
        .root_module = display_paint_mod,
    })).step);
    test_unit_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .name = "test-replay-oracle",
        .root_module = replay_oracle_mod,
    })).step);
    test_unit_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .name = "test-loopback-fetch",
        .root_module = loopback_fetch_mod,
    })).step);

    const run_e2e = b.addSystemCommand(&.{ "python3", "tests/e2e_loopback_test.py" });
    run_e2e.addArtifactArg(exe);
    const test_e2e_step = b.step("test-e2e", "Run live loopback Sluice -> Burin -> Sinebar E2E test");
    test_e2e_step.dependOn(&run_e2e.step);

    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("src") },
        .check = true,
    });
    const fmt_step = b.step("fmt-check", "Check Zig formatting");
    fmt_step.dependOn(&fmt_check.step);

    const fs_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
        .abi = .none,
    });
    const burin_fs_dep = b.dependency("burin", .{
        .target = fs_target,
        .optimize = optimize,
        .sluice = false,
    });
    const sinebar_fs_dep = b.dependency("sinebar", .{
        .target = fs_target,
        .optimize = optimize,
    });
    const display_paint_fs_mod = b.createModule(.{
        .root_source_file = b.path("src/display_paint.zig"),
        .target = fs_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "burin", .module = burin_fs_dep.module("burin") },
        },
    });
    const replay_oracle_fs_mod = b.createModule(.{
        .root_source_file = b.path("src/replay_oracle.zig"),
        .target = fs_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sinebar", .module = sinebar_fs_dep.module("sinebar") },
            .{ .name = "display_paint", .module = display_paint_fs_mod },
        },
    });
    const fs_obj = b.addObject(.{
        .name = "zig_browser_e2e_freestanding",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/freestanding.zig"),
            .target = fs_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "display_paint", .module = display_paint_fs_mod },
                .{ .name = "replay_oracle", .module = replay_oracle_fs_mod },
            },
        }),
    });
    _ = fs_obj.getEmittedBin();
    const fs_step = b.step("freestanding", "Compile aarch64-freestanding Burin + Sinebar verification core");
    fs_step.dependOn(&fs_obj.step);

    const audit_step = b.step("audit", "Run full unit, live E2E, formatting, and freestanding verification");
    audit_step.dependOn(test_unit_step);
    audit_step.dependOn(test_e2e_step);
    audit_step.dependOn(fmt_step);
    audit_step.dependOn(fs_step);
}

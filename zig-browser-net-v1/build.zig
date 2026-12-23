const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const net_mod = b.addModule("zig_browser_net", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "zig-browser-net-v1",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "zig_browser_net", .module = net_mod },
            },
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the zig-browser-net-v1 CLI");
    run_step.dependOn(&run_cmd.step);

    const test_step = b.step("test", "Run all unit and loopback network integration tests");
    const test_files = [_][]const u8{
        "src/policy.zig",
        "src/decode.zig",
        "src/cookies.zig",
        "src/url.zig",
        "src/cache.zig",
        "src/client.zig",
        "src/forms.zig",
        "src/http_wire.zig",
        "src/cors.zig",
        "src/streaming.zig",
        "src/tests_track_bh.zig",
        "src/root.zig",
    };

    for (test_files) |tf| {
        const unit_tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(tf),
                .target = target,
                .optimize = optimize,
            }),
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

    const freestanding_step = b.step("freestanding", "Verify aarch64-freestanding compilation");
    const freestanding_obj = b.addObject(.{
        .name = "zig-browser-net-freestanding",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/freestanding.zig"),
            .target = b.resolveTargetQuery(.{
                .cpu_arch = .aarch64,
                .os_tag = .freestanding,
            }),
            .optimize = .ReleaseSafe,
        }),
    });
    freestanding_step.dependOn(&freestanding_obj.step);
}

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const fixtures = b.addOptions();
    fixtures.addOption([]const u8, "manifest", @embedFile("manifest.json"));
    fixtures.addOption([]const u8, "alpha_start", @embedFile("pages/alpha-start.html"));
    fixtures.addOption([]const u8, "alpha_details", @embedFile("pages/alpha-details.html"));
    fixtures.addOption([]const u8, "beta_start", @embedFile("pages/beta-start.html"));

    const cli = b.addExecutable(.{
        .name = "navigation-fixture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    cli.root_module.addOptions("fixtures", fixtures);
    b.installArtifact(cli);

    const sluice = b.dependency("sluice", .{ .target = target, .optimize = optimize, .profile = .core });
    const loopback_cli = b.addExecutable(.{
        .name = "navigation-loopback",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/loopback_cli.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    loopback_cli.root_module.addImport("client", sluice.module("client"));
    loopback_cli.root_module.addImport("http_wire", sluice.module("http_wire"));
    b.installArtifact(loopback_cli);

    const tests = b.step("test", "Run native and CLI tests");
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "test-document", "Check bounded fixture parsing", "src/document.zig" },
        .{ "test-navigation", "Check commits, redirects and isolation", "src/navigation.zig" },
        .{ "test-corpus", "Check embedded scenario contract", "src/corpus.zig" },
    }) |entry| {
        const mod = b.createModule(.{
            .root_source_file = b.path(entry[2]),
            .target = target,
            .optimize = optimize,
        });
        mod.addOptions("fixtures", fixtures);
        const run_test = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
        const focused_step = b.step(entry[0], entry[1]);
        focused_step.dependOn(&run_test.step);
        tests.dependOn(focused_step);
    }

    const loopback_nav_mod = b.createModule(.{
        .root_source_file = b.path("src/loopback_nav.zig"),
        .target = target,
        .optimize = optimize,
    });
    loopback_nav_mod.addImport("client", sluice.module("client"));
    loopback_nav_mod.addImport("http_wire", sluice.module("http_wire"));
    const run_loopback_unit = b.addRunArtifact(b.addTest(.{ .root_module = loopback_nav_mod }));
    const loopback_unit_step = b.step("test-loopback-nav", "Check loopback navigation unit invariants");
    loopback_unit_step.dependOn(&run_loopback_unit.step);
    tests.dependOn(loopback_unit_step);

    const run_loopback_cli = b.addSystemCommand(&.{ "python3", "tests/loopback_nav_test.py" });
    run_loopback_cli.addArtifactArg(loopback_cli);
    const loopback_cli_step = b.step("test-loopback-cli", "Test live Sluice loopback navigation, redirects, Back/Forward and session isolation");
    loopback_cli_step.dependOn(&run_loopback_cli.step);
    tests.dependOn(loopback_cli_step);

    const run_cli = b.addRunArtifact(cli);
    b.step("run", "Run the navigation fixture executable").dependOn(&run_cli.step);
    const smoke = b.addRunArtifact(cli);
    smoke.expectStdOutEqual("{\"cases_passed\":4,\"request_events\":9,\"external_io_operations\":0,\"credential_provider_calls\":0,\"back_steps\":1}\n");
    tests.dependOn(&smoke.step);

    const format = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") }, .check = true });
    const free_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const freestanding = b.addObject(.{
        .name = "navigation-boundary",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/freestanding.zig"),
            .target = free_target,
            .optimize = .ReleaseSafe,
        }),
    });
    const boundaries = b.step("audit-boundaries", "Check formatting and compile the freestanding navigator");
    boundaries.dependOn(&format.step);
    boundaries.dependOn(&freestanding.step);
    const audit = b.step("audit", "Verify formatting, tests and executable output");
    audit.dependOn(tests);
    audit.dependOn(boundaries);
}

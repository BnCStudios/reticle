const std = @import("std");

const package = @import("browser_build");
const Import = std.Build.Module.Import;

pub fn build(b: *std.Build) void {
    const lib = package.library(b, .{
        .name = "paired",
        .tests = &.{ "src/tests.zig", "src/benchmark_tests.zig" },
        .freestanding = "src/root.zig",
    });
    // Starts Chrome for other packages, too.
    _ = b.addModule("launch", .{
        .root_source_file = b.path("src/launch.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = &.{lib.imports[0]},
    });
    const target = lib.target;
    const optimize = lib.optimize;
    // Tests default to Debug as usual, but a comparison should run the engine optimized.
    const optimize_chosen = b.user_input_options.contains("optimize") or b.graph.release_mode != .off;
    const paired_optimize: std.builtin.OptimizeMode = if (optimize_chosen) optimize else .safe;
    const chrome = b.option([]const u8, "chrome", "Absolute path to the pinned Chrome for Testing executable");
    const out = b.option([]const u8, "out", "Absolute path of the JSON report to write");
    const alter = b.option([]const u8, "alter-zig", "Alter this page on the Zig side only; the run fails unless it is reported as different");

    const paired_core: Import = .{ .name = "paired", .module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = paired_optimize,
    }) };
    const child = b.addExecutable(.{ .name = "zig-browser-paired-engine", .root_module = b.createModule(.{
        .root_source_file = b.path("src/child.zig"),
        .target = target,
        .optimize = paired_optimize,
        .imports = &.{ paired_core, package.modules(b, &.{"engine"}, target, paired_optimize)[0] },
    }) });
    const runner = b.addExecutable(.{ .name = "zig-browser-paired", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = paired_optimize,
        .imports = &.{paired_core},
    }) });
    const timer = b.addExecutable(.{ .name = "zig-browser-benchmark", .root_module = b.createModule(.{
        .root_source_file = b.path("src/benchmark_main.zig"),
        .target = target,
        .optimize = paired_optimize,
        .imports = &.{paired_core},
    }) });
    b.installArtifact(child);
    b.installArtifact(runner);
    b.installArtifact(timer);

    const paired_step = b.step("paired", "Compare our engine with the pinned Chrome (-Dchrome, -Dout)");
    if (chrome != null and out != null and std.fs.path.isAbsolute(chrome.?) and std.fs.path.isAbsolute(out.?)) {
        const run = b.addRunArtifact(runner);
        run.addArgs(&.{ "--chrome", chrome.?, "--out", out.?, "--zig" });
        run.addArtifactArg(child);
        if (alter) |id| run.addArgs(&.{ "--alter-zig", id });
        run.stdio = .inherit;
        run.has_side_effects = true;
        paired_step.dependOn(&run.step);
    } else {
        paired_step.dependOn(&b.addFail("Supply absolute -Dchrome and -Dout").step);
    }

    const paired_out = b.option([]const u8, "paired-out", "Absolute path of the paired report that a benchmark writes beside its own");
    const benchmark_step = b.step("benchmark", "Time both browsers on the pages that are equal (-Dchrome, -Dout, -Dpaired-out; options after --)");
    if (chrome != null and out != null and paired_out != null and
        std.fs.path.isAbsolute(chrome.?) and std.fs.path.isAbsolute(out.?) and std.fs.path.isAbsolute(paired_out.?))
    {
        const run = b.addRunArtifact(timer);
        run.addArgs(&.{ "--chrome", chrome.?, "--out", out.?, "--paired-out", paired_out.?, "--zig" });
        run.addArtifactArg(child);
        if (alter) |id| run.addArgs(&.{ "--alter-zig", id });
        run.addPassthruArgs();
        run.stdio = .inherit;
        run.has_side_effects = true;
        benchmark_step.dependOn(&run.step);
    } else {
        benchmark_step.dependOn(&b.addFail("Supply absolute -Dchrome, -Dout and -Dpaired-out").step);
    }

    // These start the real engine behind a script, and the runner itself.
    const paths = b.addOptions();
    paths.addOptionPath("engine", child.getEmittedBin());
    paths.addOptionPath("runner", runner.getEmittedBin());
    paths.addOptionPath("benchmark", timer.getEmittedBin());
    const suites = [_]struct { file: []const u8, import: Import, linux_only: bool = false }{
        .{ .file = "src/serve_tests.zig", .import = package.modules(b, &.{"engine"}, target, optimize)[0] },
        .{ .file = "src/run_tests.zig", .import = .{ .name = "paths", .module = paths.createModule() }, .linux_only = true },
        .{ .file = "src/measure_tests.zig", .import = .{ .name = "paths", .module = paths.createModule() }, .linux_only = true },
    };
    for (suites) |suite| {
        if (suite.linux_only and target.result.os.tag != .linux) continue;
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(suite.file),
            .target = target,
            .optimize = optimize,
            .imports = &.{ lib.imports[0], suite.import },
        }) });
        lib.test_step.dependOn(&b.addRunArtifact(tests).step);
    }
}

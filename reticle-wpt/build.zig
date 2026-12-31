const std = @import("std");
const scaling_plan = @import("src/scaling_plan.zig");

pub fn build(b: *std.Build) void {
    const lib = @import("browser_build").library(b, .{
        .name = "wpt",
        .uses = &.{ "html", "css", "layout", "svg", "render", "js", "dom_runtime", "storage", "devtools", "engine", "media" },
    });

    const program = b.addExecutable(.{ .name = "reticle-wpt", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = lib.imports,
    }) });
    b.installArtifact(program);

    const run = b.addRunArtifact(program);
    if (b.option(bool, "json", "Print the scorecard as JSON") orelse false) run.addArg("--json");
    if (b.option(bool, "deterministic", "Leave the benchmarks out of the scorecard") orelse false) run.addArg("--deterministic");
    if (b.option([]const u8, "baseline", "Saved JSON scorecard to compare with")) |path| run.addArgs(&.{ "--baseline", path });
    b.step("run", "Run the authored cases and benchmarks").dependOn(&run.step);

    const regenerate = b.addRunArtifact(program);
    regenerate.addArg("--baseline-json");
    const write = b.addUpdateSourceFiles();
    write.addCopyFileToSource(regenerate.captureStdOut(.{}), "src/baseline_scorecard.json");
    b.step("update-baseline", "Regenerate src/baseline_scorecard.json; fails if any case fails").dependOn(&write.step);

    const verify = b.step("verify-refs", "Check related_upstream blob IDs against pinned WPT and Test262 checkouts");
    const wpt_source = b.option([]const u8, "wpt-source", "WPT checkout for verify-refs");
    const test262_source = b.option([]const u8, "test262-source", "Test262 checkout for verify-refs");
    if (wpt_source != null and test262_source != null) {
        const run_verify = b.addRunArtifact(b.addExecutable(.{ .name = "verify-refs", .root_module = b.createModule(.{
            .root_source_file = b.path("src/verify_refs.zig"),
            .target = lib.target,
            .optimize = lib.optimize,
            .imports = lib.imports,
        }) }));
        run_verify.addArgs(&.{ wpt_source.?, test262_source.? });
        run_verify.has_side_effects = true;
        verify.dependOn(&run_verify.step);
    } else {
        verify.dependOn(&b.addFail("verify-refs requires -Dwpt-source=<dir> and -Dtest262-source=<dir>").step);
    }

    // A program and not a test, as it makes the allocator log errors and a test that does so fails.
    const checked = b.addRunArtifact(b.addExecutable(.{ .name = "scaling-checked-test", .root_module = b.createModule(.{
        .root_source_file = b.path("src/scaling_checked_test.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
    }) }));
    checked.expectStdErrMatch("Double free detected");
    checked.expectExitCode(0);
    lib.test_step.dependOn(&checked.step);

    addScalingBench(b, b.addExecutable(.{ .name = "reticle-scaling-bench", .root_module = b.createModule(.{
        .root_source_file = b.path("src/scaling_bench.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = lib.imports,
    }) }));
}

/// Each point has a process with limits of its own, so that none can take the others or the
/// computer down with it. They run one after another, as they are timed.
fn addScalingBench(b: *std.Build, program: *std.Build.Step.Compile) void {
    const step = b.step("scaling-bench", "Time all packages at growing and absurd sizes, on Linux (--json after -- for lines of JSON)");
    const only = b.option([]const u8, "scaling-only", "Run only the scaling cases whose name contains this, such as html/") orelse "";
    const seconds = b.option(u32, "scaling-seconds", "Time limit of a scaling point (default: 10)") orelse 10;
    const mib = b.option(u32, "scaling-mib", "Memory limit of a scaling point in MiB (default: 3072)") orelse 3072;
    if (b.graph.host.result.os.tag != .linux) return step.dependOn(&b.addFail("scaling-bench needs Linux").step);

    const report = b.addRunArtifact(program);
    report.addArg("--report");
    report.stdio = .inherit;
    report.has_side_effects = true;
    step.dependOn(&report.step);
    var before: ?*std.Build.Step = null;
    for (&scaling_plan.cases) |*case| {
        if (std.mem.indexOf(u8, case.id, only) == null) continue;
        for (case.points) |point| {
            const n = b.fmt("{d}", .{point.n});
            // The program stops itself at its limits if it can. The ones here are a bit higher.
            // `timeout` returns 124 only if the time was over, and 125 to 127 if it could not start
            // the program. A point must not run without its limits, so then the build fails.
            const run = b.addSystemCommand(&.{
                "sh",                          "-c",
                \\start=$(date +%s)
                \\(
                \\  ulimit -c 0 && ulimit -v "$1" || exit 125
                \\  echo 1000 >/proc/self/oom_score_adj
                \\  shift
                \\  exec timeout "$@" 2>&1
                \\)
                \\code=$?
                \\case $code in 125|126|127) echo "cannot start a point with its limits (exit code $code)" >&2; exit 1 ;; esac
                \\echo; echo "exit $code $(($(date +%s) - start))"
                ,
                "scaling-bench",               b.fmt("{d}", .{(@as(u64, mib) + 1024) * 1024}),
                b.fmt("{d}", .{seconds + 10}),
            });
            run.addArtifactArg(program);
            run.addArgs(&.{ "--point", case.id, n, b.fmt("{d}", .{seconds}), b.fmt("{d}", .{mib}) });
            run.has_side_effects = true;
            if (before) |step_before| run.step.dependOn(step_before);
            before = &run.step;
            report.addArgs(&.{ case.id, n });
            report.addFileArg(run.captureStdOut(.{}));
        }
    }
    report.addPassthruArgs();
}

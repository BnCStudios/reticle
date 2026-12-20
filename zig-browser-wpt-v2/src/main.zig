//! CLI runner for `zig build run`: executes all conformance suites, regression-diff gate
//! against an independent versioned baseline manifest (`--baseline <path>` or embedded
//! `baseline_scorecard.json`), full-page fixtures, and micro-benchmarks, outputting a Markdown
//! (default) or JSON (`--json`) scorecard. Pass `--parity` to emit the deterministic
//! commit-pinned parity scorecard without wall-clock benchmark timings.

const std = @import("std");
const wpt = @import("wpt_v2");

fn awakeNowNs(ctx: ?*anyopaque) u64 {
    const io_ptr: *const std.Io = @ptrCast(@alignCast(ctx.?));
    const ts = std.Io.Clock.awake.now(io_ptr.*);
    const ns = ts.toNanoseconds();
    return if (ns <= 0) 0 else @intCast(ns);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var json_mode = false;
    var parity_only = false;
    var baseline_path: ?[]const u8 = null;
    var arg_it = try init.minimal.args.iterateAllocator(allocator);
    defer arg_it.deinit();
    _ = arg_it.next(); // skip argv[0]
    while (arg_it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--json")) {
            json_mode = true;
        } else if (std.mem.eql(u8, arg, "--parity")) {
            parity_only = true;
        } else if (std.mem.eql(u8, arg, "--baseline")) {
            baseline_path = arg_it.next() orelse return error.MissingBaselinePath;
        }
    }

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    var baseline = if (baseline_path) |path| blk: {
        const raw = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(2 * 1024 * 1024));
        defer allocator.free(raw);
        break :blk try wpt.scorecard.parseBaselineJson(allocator, raw, .{});
    } else try wpt.loadPinnedBaseline(allocator);
    defer baseline.deinit();

    var gate = try wpt.scorecard.evaluateGate(allocator, &report, baseline.entries, .{
        .strict_untracked_cases = true,
        .require_upstream_path = true,
    });
    defer gate.deinit();

    const formatted = if (parity_only)
        if (json_mode)
            try wpt.scorecard.formatJsonScorecard(allocator, &report, &gate)
        else
            try wpt.scorecard.formatMarkdownScorecard(allocator, &report, &gate)
    else blk: {
        const fixture_metrics = try wpt.fixtures.runAllFixtures(allocator);
        const bench_results = try wpt.bench.runBenchmarks(allocator, @ptrCast(@constCast(&io)), awakeNowNs, .{});
        break :blk if (json_mode)
            try wpt.runner.formatJsonReport(allocator, &report, &fixture_metrics, &bench_results)
        else
            try wpt.runner.formatMarkdownReport(allocator, &report, &fixture_metrics, &bench_results);
    };
    defer allocator.free(formatted);

    var out_buf: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    try stdout.interface.writeAll(formatted);
    try stdout.interface.flush();

    if (report.hasUnexpectedFailures() or !gate.passed) {
        return error.ConformanceRegression;
    }
}

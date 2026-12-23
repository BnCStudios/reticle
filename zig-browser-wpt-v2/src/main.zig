//! CLI runner for `zig build run`: executes all authored cases, regression-diff gate
//! against an independent versioned baseline manifest (`--baseline <path>` or embedded
//! `baseline_scorecard.json`), full-page fixtures, and micro-benchmarks, outputting a Markdown
//! (default) or JSON (`--json`) scorecard. Pass `--deterministic` (or its older
//! spelling `--parity`) to omit wall-clock benchmark timings. Without `--baseline`, the embedded
//! baseline must also equal the regenerated one byte for byte. `--baseline-json` prints only that
//! regenerated baseline; `zig build update-baseline` uses it.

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
    var deterministic = false;
    var baseline_json = false;
    var baseline_path: ?[]const u8 = null;
    var arg_it = try init.minimal.args.iterateAllocator(allocator);
    defer arg_it.deinit();
    _ = arg_it.next(); // skip argv[0]
    while (arg_it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--json")) {
            json_mode = true;
        } else if (std.mem.eql(u8, arg, "--deterministic") or std.mem.eql(u8, arg, "--parity")) {
            deterministic = true;
        } else if (std.mem.eql(u8, arg, "--baseline-json")) {
            baseline_json = true;
        } else if (std.mem.eql(u8, arg, "--baseline")) {
            baseline_path = arg_it.next() orelse return error.MissingBaselinePath;
        }
    }

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    var out_buf: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);

    const regenerated = try wpt.formatBaselineJson(allocator, &report);
    defer allocator.free(regenerated);
    if (baseline_json) {
        // A failing case must never be written into the baseline.
        if (report.hasUnexpectedFailures()) return error.BaselineRegression;
        try stdout.interface.writeAll(regenerated);
        return stdout.interface.flush();
    }
    const mismatch = if (baseline_path == null)
        wpt.scorecard.findBaselineMismatch(wpt.pinned_baseline_json, regenerated)
    else
        null;
    if (mismatch) |m| std.debug.print("{f}", .{m});

    var baseline = if (baseline_path) |path| blk: {
        const raw = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(2 * 1024 * 1024));
        defer allocator.free(raw);
        break :blk try wpt.scorecard.parseBaselineJson(allocator, raw, .{});
    } else try wpt.loadPinnedBaseline(allocator);
    defer baseline.deinit();

    var gate = try wpt.scorecard.evaluateGate(allocator, &report, baseline.entries, .{
        .strict_untracked_cases = true,
    });
    defer gate.deinit();

    const formatted = if (deterministic)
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

    try stdout.interface.writeAll(formatted);
    try stdout.interface.flush();

    if (report.hasUnexpectedFailures() or !gate.passed or mismatch != null) {
        return error.BaselineRegression;
    }
}

//! CLI runner for `zig build run`: executes all conformance suites, full-page fixtures,
//! and micro-benchmarks, outputting a Markdown (default) or JSON (`--json`) scorecard.

const std = @import("std");
const wpt = @import("wpt_v2");

fn awakeNowNs(ctx: ?*anyopaque) u64 {
    const io_ptr: *const std.Io = @ptrCast(@alignCast(ctx.?));
    const ts = std.Io.Clock.awake.now(io_ptr.*);
    if (ts.nanoseconds <= 0) return 0;
    return @intCast(ts.nanoseconds);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var json_mode = false;
    var arg_it = try init.minimal.args.iterateAllocator(allocator);
    defer arg_it.deinit();
    _ = arg_it.next(); // skip argv[0]
    while (arg_it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--json")) {
            json_mode = true;
        }
    }

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    const fixture_metrics = try wpt.fixtures.runAllFixtures(allocator);
    const bench_results = try wpt.bench.runBenchmarks(allocator, @ptrCast(@constCast(&io)), awakeNowNs, .{});

    const formatted = if (json_mode)
        try wpt.runner.formatJsonReport(allocator, &report, &fixture_metrics, &bench_results)
    else
        try wpt.runner.formatMarkdownReport(allocator, &report, &fixture_metrics, &bench_results);
    defer allocator.free(formatted);

    var out_buf: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    try stdout.interface.writeAll(formatted);
    try stdout.interface.flush();

    if (report.hasUnexpectedFailures()) {
        return error.ConformanceRegression;
    }
}

//! Unit and integration tests verifying zero leaks, zero unexpected failures,
//! deterministic fixture PNGs, benchmarks, OOM resilience, and Markdown/JSON reports.

const std = @import("std");
const wpt = @import("wpt_v2");

fn dummyClock(_: ?*anyopaque) u64 {
    return 1_000_000;
}

test "all conformance suites pass with zero unexpected failures or xpass" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    try std.testing.expect(report.totals.pass >= 125);
    try std.testing.expectEqual(@as(u32, 0), report.totals.xfail);
    try std.testing.expectEqual(@as(u32, 0), report.totals.fail);
    try std.testing.expectEqual(@as(u32, 0), report.totals.xpass);
    try std.testing.expect(!report.hasUnexpectedFailures());
}

test "all five multi-component fixtures render deterministically with valid PNGs" {
    const allocator = std.testing.allocator;

    const metrics = try wpt.fixtures.runAllFixtures(allocator);
    try std.testing.expectEqual(@as(usize, 5), metrics.len);
    for (metrics) |m| {
        try std.testing.expect(m.deterministic);
        try std.testing.expect(m.layout_nodes > 4);
        try std.testing.expect(m.display_commands > 0);
        try std.testing.expect(m.png_bytes > 64);
        try std.testing.expect(m.png_hash != 0);
    }
}

test "micro-benchmarks execute cleanly with zero leaks" {
    const allocator = std.testing.allocator;

    const results = try wpt.bench.runBenchmarks(allocator, null, dummyClock, .{
        .html_iters = 2,
        .css_iters = 2,
        .layout_iters = 2,
        .render_iters = 1,
        .js_iters = 2,
        .dom_iters = 2,
    });
    try std.testing.expectEqual(@as(usize, 6), results.len);
    for (results) |b| {
        try std.testing.expect(b.iterations >= 1);
        try std.testing.expect(b.checksum > 0);
    }
}

test "Markdown and JSON scorecard formatters produce structured output" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();
    const metrics = try wpt.fixtures.runAllFixtures(allocator);
    const benches = try wpt.bench.runBenchmarks(allocator, null, dummyClock, .{
        .html_iters = 1,
        .css_iters = 1,
        .layout_iters = 1,
        .render_iters = 1,
        .js_iters = 1,
        .dom_iters = 1,
    });

    const md = try wpt.runner.formatMarkdownReport(allocator, &report, &metrics, &benches);
    defer allocator.free(md);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Conformance Summary") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "Storage & Security") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "DevTools Protocol (CDP)") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Documented Spec Gaps (XFail)") == null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Multi-Component Web Fixtures") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Micro-Benchmarks") != null);

    const json = try wpt.runner.formatJsonReport(allocator, &report, &metrics, &benches);
    defer allocator.free(json);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"totals\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"storage_security\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"devtools\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"subsystems\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"fixtures\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"benchmarks\"") != null);
}

fn oomReportAndSuiteWorkload(allocator: std.mem.Allocator) anyerror!void {
    var report = wpt.SuiteReport.init(allocator);
    defer report.deinit();

    const sample_cases = [_]wpt.TestCase{
        wpt.suite_html.cases[0],
        wpt.suite_css.cases[0],
        wpt.suite_css.cases[17],
        wpt.suite_layout.cases[0],
        wpt.suite_js.cases[14],
        wpt.suite_js.cases[25],
    };
    try wpt.runner.runCases(allocator, &sample_cases, &report);

    const md = try wpt.runner.formatMarkdownReport(allocator, &report, &.{}, &.{});
    defer allocator.free(md);
    const json = try wpt.runner.formatJsonReport(allocator, &report, &.{}, &.{});
    defer allocator.free(json);
}

test "FailingAllocator OOM sweep across runner, formatters, and core suites has zero leaks" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomReportAndSuiteWorkload, .{});
}

//! Pure-Zig 0.17.1 real-web conformance, visual-regression, and micro-benchmark harness.

const std = @import("std");

pub const runner = @import("runner.zig");
pub const suite_html = @import("suite_html.zig");
pub const suite_css = @import("suite_css.zig");
pub const suite_layout = @import("suite_layout.zig");
pub const suite_render = @import("suite_render.zig");
pub const suite_js = @import("suite_js.zig");
pub const suite_dom = @import("suite_dom.zig");
pub const suite_storage = @import("suite_storage.zig");
pub const suite_devtools = @import("suite_devtools.zig");
pub const fixtures = @import("fixtures.zig");
pub const bench = @import("bench.zig");

pub const Subsystem = runner.Subsystem;
pub const Outcome = runner.Outcome;
pub const TestCase = runner.TestCase;
pub const CaseResult = runner.CaseResult;
pub const SuiteReport = runner.SuiteReport;
pub const FixtureMetric = runner.FixtureMetric;
pub const BenchmarkResult = runner.BenchmarkResult;

pub fn runAllSuites(allocator: std.mem.Allocator) !SuiteReport {
    var report = SuiteReport.init(allocator);
    errdefer report.deinit();

    try runner.runCases(allocator, &suite_html.cases, &report);
    try runner.runCases(allocator, &suite_css.cases, &report);
    try runner.runCases(allocator, &suite_layout.cases, &report);
    try runner.runCases(allocator, &suite_render.cases, &report);
    try runner.runCases(allocator, &suite_js.cases, &report);
    try runner.runCases(allocator, &suite_dom.cases, &report);
    try runner.runCases(allocator, &suite_storage.cases, &report);
    try runner.runCases(allocator, &suite_devtools.cases, &report);
    try runner.runCases(allocator, &fixtures.cases, &report);

    return report;
}

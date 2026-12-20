//! Pure-Zig 0.17.1 commit-pinned WPT & Test262 conformance, parity scorecard,
//! regression-diff gate, visual-regression, and micro-benchmark harness.

const std = @import("std");

pub const runner = @import("runner.zig");
pub const scorecard = @import("scorecard.zig");
pub const suite_html = @import("suite_html.zig");
pub const suite_css = @import("suite_css.zig");
pub const suite_layout = @import("suite_layout.zig");
pub const suite_render = @import("suite_render.zig");
pub const suite_js = @import("suite_js.zig");
pub const suite_dom = @import("suite_dom.zig");
pub const suite_storage = @import("suite_storage.zig");
pub const suite_devtools = @import("suite_devtools.zig");
pub const suite_engine = @import("suite_engine.zig");
pub const fixtures = @import("fixtures.zig");
pub const bench = @import("bench.zig");

pub const pinned_repo_commit = runner.pinned_repo_commit;
pub const pinned_repo_branch = runner.pinned_repo_branch;
pub const scorecard_schema_version = runner.scorecard_schema_version;

pub const UpstreamSuite = runner.UpstreamSuite;
pub const Subsystem = runner.Subsystem;
pub const Outcome = runner.Outcome;
pub const TestCase = runner.TestCase;
pub const CaseResult = runner.CaseResult;
pub const SuiteReport = runner.SuiteReport;
pub const FixtureMetric = runner.FixtureMetric;
pub const BenchmarkResult = runner.BenchmarkResult;

pub const all_suite_slices = [_][]const TestCase{
    &suite_html.cases,
    &suite_css.cases,
    &suite_layout.cases,
    &suite_render.cases,
    &suite_js.cases,
    &suite_dom.cases,
    &suite_storage.cases,
    &suite_devtools.cases,
    &suite_engine.cases,
    &fixtures.cases,
};

pub fn runAllSuites(allocator: std.mem.Allocator) !SuiteReport {
    var report = SuiteReport.init(allocator);
    errdefer report.deinit();

    for (all_suite_slices) |slice| {
        try runner.runCases(allocator, slice, &report);
    }

    return report;
}

/// Independent, versioned commit-pinned baseline scorecard snapshot embedded at compile time.
pub const pinned_baseline_json: []const u8 = @embedFile("baseline_scorecard.json");

/// Load and validate the independent committed baseline manifest (checks schema_version and pinned_commit).
pub fn loadPinnedBaseline(allocator: std.mem.Allocator) scorecard.ParseError!scorecard.ParsedBaseline {
    return scorecard.parseBaselineJson(allocator, pinned_baseline_json, .{});
}

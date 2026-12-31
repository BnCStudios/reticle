//! Pure-Zig 0.17.1 hand-written WPT-style and Test262-style cases, scorecard,
//! regression-diff gate, visual-regression, and micro-benchmark harness.
//!
//! Module map
//! - suite_css, suite_layout, suite_render, suite_js: the case tables, in report order. The cases
//!   are in the files with the same prefix, one per concern.
//! - suite_html, suite_dom, suite_storage, suite_devtools, suite_engine, fixtures: cases and their table.
//! - runner: case types and the run loop. scorecard: report formats, baseline and gate.
//! - refs, verify_refs: pinned upstream files. bench: micro-benchmarks. main: the command line.
//! - scaling_*: the scaling benchmark, a program of its own that starts in scaling_bench.

const std = @import("std");

pub const refs = @import("refs.zig");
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

pub const scorecard_schema_version = runner.scorecard_schema_version;

pub const CaseStyle = runner.CaseStyle;
pub const RowClass = runner.RowClass;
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

/// Independent, versioned baseline scorecard snapshot embedded at compile time.
pub const pinned_baseline_json: []const u8 = @embedFile("baseline_scorecard.json");

/// Load and validate the independent committed baseline manifest (checks schema_version and upstream pins).
pub fn loadPinnedBaseline(allocator: std.mem.Allocator) scorecard.ParseError!scorecard.ParsedBaseline {
    return scorecard.parseBaselineJson(allocator, pinned_baseline_json, .{});
}

/// The bytes `baseline_scorecard.json` must hold for `report`: the deterministic JSON scorecard
/// gated against the registered cases themselves, so it does not depend on the committed file.
/// `zig build update-baseline` writes this.
pub fn formatBaselineJson(allocator: std.mem.Allocator, report: *const SuiteReport) ![]u8 {
    const manifest = try scorecard.buildManifestFromSuites(allocator, &all_suite_slices);
    defer allocator.free(manifest);
    var gate = try scorecard.evaluateGate(allocator, report, manifest, .{ .strict_untracked_cases = true });
    defer gate.deinit();
    return scorecard.formatJsonScorecard(allocator, report, &gate);
}

//! Unit and integration tests verifying zero leaks, zero unexpected failures,
//! commit-pinned manifest parity against an independent baseline snapshot,
//! regression-diff gate checking, provenance-drift detection, hostile JSON resilience,
//! deterministic fixture PNGs, benchmarks, OOM resilience, and Markdown/JSON scorecards.

const std = @import("std");
const wpt = @import("wpt_v2");

fn dummyClock(_: ?*anyopaque) u64 {
    return 1_000_000;
}

test "all conformance suites pass with zero unexpected failures, zero xpass, and valid upstream metadata" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    try std.testing.expectEqual(@as(u32, 163), report.totals.pass);
    try std.testing.expectEqual(@as(u32, 0), report.totals.xfail);
    try std.testing.expectEqual(@as(u32, 0), report.totals.fail);
    try std.testing.expectEqual(@as(u32, 0), report.totals.xpass);
    try std.testing.expect(!report.hasUnexpectedFailures());

    // Every single case must carry a non-empty explicit upstream path (zero silent skips or toy cases).
    var has_malformed_media = false;
    var has_repeating_radial = false;
    for (report.results.items) |r| {
        try std.testing.expect(r.id.len > 0);
        try std.testing.expect(r.upstream_path.len > 0);
        if (std.mem.eql(u8, r.id, "css/media-malformed-fail-closed")) has_malformed_media = true;
        if (std.mem.eql(u8, r.id, "render/repeating-radial-gradient-rings")) has_repeating_radial = true;
    }
    try std.testing.expect(has_malformed_media);
    try std.testing.expect(has_repeating_radial);

    // Verify commit pin matches latest zig HEAD.
    try std.testing.expectEqualStrings("951b65f9df687f23402ce9689cff47a08f517315", wpt.pinned_repo_commit);
    try std.testing.expectEqualStrings("zig", wpt.pinned_repo_branch);

    // Every subsystem including engine must have executed cases.
    for (0..wpt.runner.Subsystem.count) |i| {
        try std.testing.expect(report.by_subsystem[i].total() > 0);
    }
}

test "independent committed baseline and regression-diff gate pass cleanly and catch missing cases" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    var baseline = try wpt.loadPinnedBaseline(allocator);
    defer baseline.deinit();
    try std.testing.expectEqual(wpt.scorecard_schema_version, baseline.schema_version);
    try std.testing.expectEqualStrings(wpt.pinned_repo_commit, baseline.pinned_commit);
    try std.testing.expectEqual(report.results.items.len, baseline.entries.len);

    var verdict = try wpt.scorecard.evaluateGate(allocator, &report, baseline.entries, .{
        .strict_untracked_cases = true,
        .require_upstream_path = true,
    });
    defer verdict.deinit();
    try std.testing.expect(verdict.passed);
    try std.testing.expectEqual(@as(usize, 0), verdict.findings.items.len);
    try std.testing.expectEqual(@as(u32, 0), verdict.regressions);
    try std.testing.expectEqual(@as(u32, 0), verdict.missing_cases);
    try std.testing.expectEqual(@as(u32, 0), verdict.duplicate_ids);
    try std.testing.expectEqual(@as(u32, 0), verdict.invalid_metadata);

    // Determinism check: two scorecards from identical reports produce identical digests and JSON.
    const json1 = try wpt.scorecard.formatJsonScorecard(allocator, &report, &verdict);
    defer allocator.free(json1);
    const json2 = try wpt.scorecard.formatJsonScorecard(allocator, &report, &verdict);
    defer allocator.free(json2);
    try std.testing.expectEqualStrings(json1, json2);

    const md = try wpt.scorecard.formatMarkdownScorecard(allocator, &report, &verdict);
    defer allocator.free(md);
    try std.testing.expect(std.mem.indexOf(u8, md, wpt.pinned_repo_commit) != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "PASS") != null);

    // Dropping a case from the report must fail the gate with MISSING_CASE against the independent baseline.
    var truncated = wpt.SuiteReport.init(allocator);
    defer truncated.deinit();
    for (report.results.items[1..]) |r| {
        try truncated.record(r);
    }
    var miss_verdict = try wpt.scorecard.evaluateGate(allocator, &truncated, baseline.entries, .{
        .strict_untracked_cases = true,
        .require_upstream_path = true,
    });
    defer miss_verdict.deinit();
    try std.testing.expect(!miss_verdict.passed);
    try std.testing.expectEqual(@as(u32, 1), miss_verdict.missing_cases);
}

test "regression-diff gate detects regressions, missing cases, unexpected xpass, duplicates, and provenance drift" {
    const allocator = std.testing.allocator;

    const baseline = [_]wpt.scorecard.BaselineEntry{
        .{ .id = "case/pass-now-fail", .subsystem = .html5, .source_suite = .wpt, .expected = .pass, .upstream_path = "wpt/a.html" },
        .{ .id = "case/silent-skip", .subsystem = .html5, .source_suite = .wpt, .expected = .pass, .upstream_path = "wpt/b.html" },
        .{ .id = "case/xfail-now-pass", .subsystem = .css, .source_suite = .wpt, .expected = .xfail, .upstream_path = "wpt/c.html" },
        .{ .id = "case/dup", .subsystem = .js_engine, .source_suite = .test262, .expected = .pass, .upstream_path = "wpt/d.html" },
        .{ .id = "case/provenance-drift", .subsystem = .css, .source_suite = .wpt, .expected = .pass, .upstream_path = "wpt/css/original.html" },
    };

    var report = wpt.SuiteReport.init(allocator);
    defer report.deinit();

    // 1. Regression (expected pass, got fail)
    try report.record(.{
        .subsystem = .html5,
        .id = "case/pass-now-fail",
        .name = "regressed",
        .upstream_path = "wpt/a.html",
        .source_suite = .wpt,
        .outcome = .fail,
        .detail = "boom",
    });
    // 2. case/silent-skip omitted intentionally -> must flag missing_case
    // 3. Unexpected XPass
    try report.record(.{
        .subsystem = .css,
        .id = "case/xfail-now-pass",
        .name = "xpass",
        .upstream_path = "wpt/c.html",
        .source_suite = .wpt,
        .outcome = .xpass,
        .detail = "unexpectedly passed",
    });
    // 4. Duplicate ID + invalid empty upstream_path
    try report.record(.{
        .subsystem = .js_engine,
        .id = "case/dup",
        .name = "dup1",
        .upstream_path = "wpt/d.html",
        .source_suite = .test262,
        .outcome = .pass,
        .detail = "",
    });
    try report.record(.{
        .subsystem = .js_engine,
        .id = "case/dup",
        .name = "dup2",
        .upstream_path = "",
        .source_suite = .test262,
        .outcome = .pass,
        .detail = "",
    });
    // 5. Same ID passing, but upstream_path, source_suite, and subsystem all drifted -> INVALID_METADATA
    try report.record(.{
        .subsystem = .js_engine,
        .id = "case/provenance-drift",
        .name = "drifted",
        .upstream_path = "test262/replaced.js",
        .source_suite = .test262,
        .outcome = .pass,
        .detail = null,
    });

    var verdict = try wpt.scorecard.evaluateGate(allocator, &report, &baseline, .{});
    defer verdict.deinit();

    try std.testing.expect(!verdict.passed);
    try std.testing.expectEqual(@as(u32, 1), verdict.regressions);
    try std.testing.expectEqual(@as(u32, 1), verdict.missing_cases);
    try std.testing.expectEqual(@as(u32, 1), verdict.unexpected_xpasses);
    try std.testing.expectEqual(@as(u32, 1), verdict.duplicate_ids);
    // 1 empty upstream_path on dup2 + 3 provenance drift findings on case/provenance-drift
    try std.testing.expectEqual(@as(u32, 4), verdict.invalid_metadata);

    const gate_json = try wpt.scorecard.formatGateJson(allocator, &verdict);
    defer allocator.free(gate_json);
    try std.testing.expect(std.mem.indexOf(u8, gate_json, "\"passed\":false") != null);
    try std.testing.expect(std.mem.indexOf(u8, gate_json, "\"MISSING_CASE\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, gate_json, "\"REGRESSION\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, gate_json, "\"INVALID_METADATA\"") != null);

    const gate_md = try wpt.scorecard.formatGateMarkdown(allocator, &verdict);
    defer allocator.free(gate_md);
    try std.testing.expect(std.mem.indexOf(u8, gate_md, "FAIL") != null);
}

test "parseBaselineJson validates schema_version, pinned_commit, non-empty fields, and rejects hostile inputs" {
    const allocator = std.testing.allocator;

    var report = wpt.SuiteReport.init(allocator);
    defer report.deinit();
    try wpt.runner.runCases(allocator, wpt.suite_engine.cases[0..2], &report);

    const manifest = try wpt.scorecard.buildManifestFromSuites(allocator, &.{wpt.suite_engine.cases[0..2]});
    defer allocator.free(manifest);
    var verdict = try wpt.scorecard.evaluateGate(allocator, &report, manifest, .{});
    defer verdict.deinit();

    const json = try wpt.scorecard.formatJsonScorecard(allocator, &report, &verdict);
    defer allocator.free(json);

    var parsed = try wpt.scorecard.parseBaselineJson(allocator, json, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(wpt.scorecard_schema_version, parsed.schema_version);
    try std.testing.expectEqual(@as(usize, 2), parsed.entries.len);
    try std.testing.expectEqualStrings(wpt.suite_engine.cases[0].id, parsed.entries[0].id);
    try std.testing.expectEqual(wpt.scorecard.ExpectedOutcome.pass, parsed.entries[0].expected);

    // Unrelated commit SHA must be rejected with CommitPinMismatch.
    const bad_commit_json = try std.mem.replaceOwned(
        u8,
        allocator,
        json,
        wpt.pinned_repo_commit,
        "0000000000000000000000000000000000000000",
    );
    defer allocator.free(bad_commit_json);
    try std.testing.expectError(
        error.CommitPinMismatch,
        wpt.scorecard.parseBaselineJson(allocator, bad_commit_json, .{}),
    );

    // Incompatible schema_version must be rejected with UnsupportedSchemaVersion.
    const bad_schema_json = try std.mem.replaceOwned(
        u8,
        allocator,
        json,
        "\"schema_version\": 2",
        "\"schema_version\": 999",
    );
    defer allocator.free(bad_schema_json);
    try std.testing.expectError(
        error.UnsupportedSchemaVersion,
        wpt.scorecard.parseBaselineJson(allocator, bad_schema_json, .{}),
    );

    // Empty id or empty upstream_path must be rejected with InvalidCaseEntry.
    const empty_id_json =
        "{\"schema_version\":2,\"pinned_commit\":\"951b65f9df687f23402ce9689cff47a08f517315\",\"cases\":[{\"id\":\"\",\"upstream_path\":\"wpt/a.html\",\"source_suite\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}";
    try std.testing.expectError(
        error.InvalidCaseEntry,
        wpt.scorecard.parseBaselineJson(allocator, empty_id_json, .{}),
    );

    const empty_path_json =
        "{\"schema_version\":2,\"pinned_commit\":\"951b65f9df687f23402ce9689cff47a08f517315\",\"cases\":[{\"id\":\"html5/a\",\"upstream_path\":\"\",\"source_suite\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}";
    try std.testing.expectError(
        error.InvalidCaseEntry,
        wpt.scorecard.parseBaselineJson(allocator, empty_path_json, .{}),
    );

    // Hostile / malformed JSON inputs must fail closed without panicking or leaking.
    const hostile_inputs = [_][]const u8{
        "",
        "null",
        "{}",
        "{\"pinned_commit\":\"951b65f9df687f23402ce9689cff47a08f517315\",\"cases\":[]}",
        "{\"schema_version\":2,\"pinned_commit\":\"951b65f9df687f23402ce9689cff47a08f517315\",\"cases\": \"not-an-array\"}",
        "{\"schema_version\":2,\"pinned_commit\":\"951b65f9df687f23402ce9689cff47a08f517315\",\"cases\": [{\"id\": 123}]}",
        "{\"schema_version\":2,\"pinned_commit\":\"951b65f9df687f23402ce9689cff47a08f517315\",\"cases\": [{\"id\": \"unterminated",
        "[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[",
    };
    for (hostile_inputs) |bad| {
        const res = wpt.scorecard.parseBaselineJson(allocator, bad, .{});
        try std.testing.expect(std.meta.isError(res));
    }
}

test "all five multi-component fixtures render deterministically with valid PNGs" {
    const allocator = std.testing.allocator;

    const m1 = try wpt.fixtures.runAllFixtures(allocator);
    const m2 = try wpt.fixtures.runAllFixtures(allocator);

    for (m1, m2) |a, b| {
        try std.testing.expectEqualStrings(a.name, b.name);
        try std.testing.expectEqual(a.png_hash, b.png_hash);
        try std.testing.expectEqual(a.png_bytes, b.png_bytes);
        try std.testing.expect(a.deterministic);
        try std.testing.expect(a.png_bytes > 100);
        try std.testing.expect(a.layout_nodes >= 5);
        try std.testing.expect(a.display_commands >= 3);
    }
}

test "micro-benchmark suite runs deterministically under synthetic clock" {
    const allocator = std.testing.allocator;

    const benches = try wpt.bench.runBenchmarks(allocator, null, dummyClock, .{
        .html_iters = 2,
        .css_iters = 2,
        .layout_iters = 2,
        .render_iters = 1,
        .js_iters = 2,
        .dom_iters = 2,
    });
    try std.testing.expectEqual(@as(usize, 6), benches.len);
    for (benches) |b| {
        try std.testing.expect(b.iterations >= 1);
        try std.testing.expect(b.name.len > 0);
    }
}

test "Markdown and JSON scorecard formatters produce structured output" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    const metrics = try wpt.fixtures.runAllFixtures(allocator);
    const benches = try wpt.bench.runBenchmarks(allocator, null, dummyClock, .{ .html_iters = 1, .css_iters = 1, .layout_iters = 1, .render_iters = 1, .js_iters = 1, .dom_iters = 1 });

    const md = try wpt.runner.formatMarkdownReport(allocator, &report, &metrics, &benches);
    defer allocator.free(md);
    try std.testing.expect(std.mem.indexOf(u8, md, "# zig-browser-wpt-v2 Conformance & Benchmark Scorecard") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Conformance Summary") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "Storage & Security") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "DevTools Protocol (CDP)") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "Engine (Fetch/Forms/History/CDP)") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Documented Spec Gaps (XFail)") == null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Multi-Component Web Fixtures") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Micro-Benchmarks") != null);

    const json = try wpt.runner.formatJsonReport(allocator, &report, &metrics, &benches);
    defer allocator.free(json);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"totals\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"pinned_commit\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"scorecard_digest\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"engine\"") != null);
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
        wpt.suite_layout.cases[0],
        wpt.suite_js.cases[14],
        wpt.suite_engine.cases[0],
    };
    try wpt.runner.runCases(allocator, &sample_cases, &report);

    // Propagate case-level OutOfMemory before serializing into parseBaselineJson
    // so injected OOMs never surface as FAIL -> InvalidCaseEntry.
    for (report.results.items) |r| {
        if (r.outcome == .fail) {
            if (r.detail) |d| {
                if (std.mem.eql(u8, d, "OutOfMemory")) return error.OutOfMemory;
            }
        }
    }

    const manifest = try wpt.scorecard.buildManifestFromSuites(allocator, &.{&sample_cases});
    defer allocator.free(manifest);
    var verdict = try wpt.scorecard.evaluateGate(allocator, &report, manifest, .{});
    defer verdict.deinit();

    const md = try wpt.scorecard.formatMarkdownScorecard(allocator, &report, &verdict);
    defer allocator.free(md);
    const json = try wpt.scorecard.formatJsonScorecard(allocator, &report, &verdict);
    defer allocator.free(json);

    var parsed = try wpt.scorecard.parseBaselineJson(allocator, json, .{});
    defer parsed.deinit();
}

test "FailingAllocator OOM sweep across runner, engine suite, scorecard, JSON parser, and gate has zero leaks" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomReportAndSuiteWorkload, .{});
}

test "injected case-level OOM propagates OutOfMemory instead of InvalidCaseEntry" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 2 });
    const res = oomReportAndSuiteWorkload(failing.allocator());
    try std.testing.expectError(error.OutOfMemory, res);
}

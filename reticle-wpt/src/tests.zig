//! Unit and integration tests verifying zero leaks, zero unexpected failures,
//! row provenance and headline accounting, agreement with an independent baseline snapshot,
//! byte equality of the committed baseline, regression-diff gate checking, provenance-drift detection, hostile JSON resilience,
//! deterministic fixture PNGs, benchmarks, OOM resilience, and Markdown/JSON scorecards.

const std = @import("std");
const wpt = @import("wpt");

const verify_refs = @import("verify_refs.zig");

/// Opening of a minimal baseline that passes every check made before the `cases` array.
const baseline_prefix = "{\"schema_version\":4,\"related_upstream_pins\":{\"wpt\":\"" ++
    wpt.refs.UpstreamRepo.wpt.pin() ++ "\",\"test262\":\"" ++ wpt.refs.UpstreamRepo.test262.pin() ++ "\"},";

fn dummyClock(_: ?*anyopaque) u64 {
    return 1_000_000;
}

test "all authored suites pass with zero unexpected failures, zero xpass, and authored provenance" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    try std.testing.expectEqual(@as(u32, 179), report.totals.pass);
    try std.testing.expectEqual(@as(u32, 0), report.totals.xfail);
    try std.testing.expectEqual(@as(u32, 0), report.totals.fail);
    try std.testing.expectEqual(@as(u32, 0), report.totals.xpass);
    try std.testing.expect(!report.hasUnexpectedFailures());

    // Every row is authored; a row may point readers to an upstream file but never claims to have executed it.
    var pointers: usize = 0;
    var has_malformed_media = false;
    var has_repeating_radial = false;
    for (report.results.items) |r| {
        try std.testing.expect(r.id.len > 0);
        try std.testing.expectEqual(wpt.RowClass.authored, r.class);
        if (r.related_upstream) |m| {
            try std.testing.expect(m.isWellFormed());
            pointers += 1;
        }
        if (std.mem.eql(u8, r.id, "css/media-malformed-fail-closed")) has_malformed_media = true;
        if (std.mem.eql(u8, r.id, "render/repeating-radial-gradient-rings")) has_repeating_radial = true;
    }
    try std.testing.expect(has_malformed_media);
    try std.testing.expect(has_repeating_radial);

    try std.testing.expectEqual(@as(usize, 66), pointers);

    try std.testing.expectEqualStrings("87fa1c988337be8a0629c8f78d7a89c8d29d8c32", wpt.refs.UpstreamRepo.wpt.pin());
    try std.testing.expectEqualStrings("169bb1606b2fa39589677883e833eb5ebf210cd9", wpt.refs.UpstreamRepo.test262.pin());

    // Every subsystem including engine must have executed cases.
    for (0..wpt.runner.Subsystem.count) |i| {
        try std.testing.expect(report.by_subsystem[i].total() > 0);
    }
}

fn caseThatPasses(_: std.mem.Allocator) anyerror!void {}

fn caseThatFails(_: std.mem.Allocator) anyerror!void {
    return error.AssertionFailed;
}

test "runCases records a failing case as FAIL and never counts it as passed" {
    const allocator = std.testing.allocator;

    const cases = [_]wpt.TestCase{
        .{ .subsystem = .css, .id = "synthetic/pass", .name = "pass", .run_fn = caseThatPasses },
        .{ .subsystem = .css, .id = "synthetic/fail", .name = "fail", .run_fn = caseThatFails },
        .{ .subsystem = .css, .id = "synthetic/xfail", .name = "xfail", .expected_xfail = true, .run_fn = caseThatFails },
        .{ .subsystem = .css, .id = "synthetic/xpass", .name = "xpass", .expected_xfail = true, .run_fn = caseThatPasses },
    };
    var report = wpt.SuiteReport.init(allocator);
    defer report.deinit();
    try wpt.runner.runCases(allocator, &cases, &report);

    const expected = [_]wpt.Outcome{ .pass, .fail, .xfail, .xpass };
    for (expected, report.results.items) |want, got| {
        try std.testing.expectEqual(want, got.outcome);
    }
    try std.testing.expectEqual(wpt.runner.SubsystemStats{ .pass = 1, .xfail = 1, .fail = 1, .xpass = 1 }, report.totals);
    try std.testing.expect(report.hasUnexpectedFailures());
    try std.testing.expectEqual(@as(u32, 1), report.headline().authored_passed);
    try std.testing.expectEqual(@as(u32, 4), report.headline().authored_total);
}

test "headline counts authored, upstream-executed, and Chromium-compared rows separately" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();
    try std.testing.expectEqual(wpt.runner.Headline{
        .authored_passed = 179,
        .authored_total = 179,
        .upstream_files_executed = 0,
        .chromium_comparisons = 0,
    }, report.headline());

    const md = try wpt.scorecard.formatMarkdownScorecard(allocator, &report, null);
    defer allocator.free(md);
    try std.testing.expect(std.mem.indexOf(u8, md,
        \\- **Authored cases passed:** 179 of 179
        \\- **Upstream files executed:** 0
        \\- **Chromium comparisons:** 0
        \\
    ) != null);
    try std.testing.expect(std.ascii.findIgnoreCase(md, "parity") == null);

    const json = try wpt.scorecard.formatJsonScorecard(allocator, &report, null);
    defer allocator.free(json);
    try std.testing.expect(std.mem.indexOf(
        u8,
        json,
        "\"headline\": {\"authored_passed\":179,\"authored_total\":179,\"upstream_files_executed\":0,\"chromium_comparisons\":0}",
    ) != null);
    // One stable case ID, comparing two of our own renders, is the only place the word remains.
    const without_id = try std.mem.replaceOwned(u8, allocator, json, "render/incremental-dirty-rect-pixel-parity", "");
    defer allocator.free(without_id);
    try std.testing.expect(std.ascii.findIgnoreCase(without_id, "parity") == null);

    // Rows of the other two classes, passing or not, never add to the authored count.
    var mixed = wpt.SuiteReport.init(allocator);
    defer mixed.deinit();
    const rows = [_]struct { class: wpt.RowClass, outcome: wpt.Outcome }{
        .{ .class = .authored, .outcome = .pass },
        .{ .class = .authored, .outcome = .fail },
        .{ .class = .authored, .outcome = .pass },
        .{ .class = .upstream_executed, .outcome = .pass },
        .{ .class = .upstream_executed, .outcome = .fail },
        .{ .class = .chromium_compared, .outcome = .pass },
    };
    for (rows) |row| {
        try mixed.record(.{ .subsystem = .css, .id = "synthetic", .name = "synthetic", .class = row.class, .outcome = row.outcome });
    }
    try std.testing.expectEqual(wpt.runner.Headline{
        .authored_passed = 2,
        .authored_total = 3,
        .upstream_files_executed = 2,
        .chromium_comparisons = 1,
    }, mixed.headline());

    // The Markdown tables are labelled authored, so they must add up to the authored headline.
    const mixed_md = try wpt.scorecard.formatMarkdownScorecard(allocator, &mixed, null);
    defer allocator.free(mixed_md);
    for ([_][]const u8{
        "- **Authored cases passed:** 2 of 3\n",
        "| CSS Cascade & Selectors | 2 | 0 | 1 | 0 | 3 | 66.7% |\n",
        "| **Total** | **2** | **0** | **1** | **0** | **3** | **66.7%** |\n",
        "| WPT-style | 2 | 0 | 1 | 0 | 3 | 66.7% |\n",
    }) |line| {
        try std.testing.expect(std.mem.indexOf(u8, mixed_md, line) != null);
    }
}

test "Git blob IDs match git hash-object and malformed references are rejected" {
    try std.testing.expectEqualStrings("e69de29bb2d1d6434b8b29ae775ad8c2e48c5391", &wpt.refs.gitBlobId(""));
    try std.testing.expectEqualStrings("ce013625030ba8dba906f756967f9e9ca394464a", &wpt.refs.gitBlobId("hello\n"));

    const blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391";
    const good: wpt.refs.RelatedUpstream = .{ .repo = .wpt, .path = "css/a.html", .blob = blob };
    try std.testing.expect(good.isWellFormed());
    const malformed = [_]wpt.refs.RelatedUpstream{
        .{ .repo = .wpt, .path = "", .blob = blob },
        .{ .repo = .wpt, .path = "/etc/passwd", .blob = blob },
        .{ .repo = .wpt, .path = "css/../../a.html", .blob = blob },
        .{ .repo = .wpt, .path = "css\\a.html", .blob = blob },
        .{ .repo = .wpt, .path = "css/a.html", .blob = "" },
        .{ .repo = .wpt, .path = "css/a.html", .blob = blob[1..] },
        .{ .repo = .wpt, .path = "css/a.html", .blob = "E69DE29BB2D1D6434B8B29AE775AD8C2E48C5391" },
    };
    for (malformed) |m| try std.testing.expect(!m.isWellFormed());
}

test "checkout revision is resolved through HEAD or refused, never assumed" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const commit = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32";
    const other = "169bb1606b2fa39589677883e833eb5ebf210cd9";
    // `ref: refs/heads/` plus 24 characters: a symbolic HEAD exactly as long as a commit ID.
    const branch = "refs/heads/exactly-24-characters-xx";
    comptime std.debug.assert(("ref: " ++ branch).len == 40);

    const Case = struct { head: ?[]const u8, loose: ?[]const u8 = null, packed_refs: ?[]const u8 = null, want: anyerror![]const u8 };
    const cases = [_]Case{
        .{ .head = commit ++ "\n", .want = commit },
        .{ .head = "ref: " ++ branch ++ "\n", .loose = commit ++ "\n", .packed_refs = other ++ " " ++ branch ++ "\n", .want = commit },
        .{ .head = "ref: " ++ branch ++ "\n", .packed_refs = "# pack-refs with: peeled\n" ++ other ++ " refs/heads/b\n" ++ commit ++ " " ++ branch ++ "\n", .want = commit },
        .{ .head = null, .want = error.FileNotFound },
        .{ .head = "ref: " ++ branch ++ "\n", .want = error.FileNotFound },
        .{ .head = "ref: " ++ branch ++ "\n", .packed_refs = other ++ " refs/heads/b\n", .want = error.UnresolvedHeadRef },
        .{ .head = "ref: " ++ branch ++ "\n", .loose = "garbage\n", .want = error.InvalidCommitId },
        .{ .head = "ref: ../outside\n", .want = error.InvalidHeadRef },
        .{ .head = "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz", .want = error.InvalidCommitId },
        .{ .head = commit[1..], .want = error.InvalidCommitId },
        .{ .head = "", .want = error.InvalidCommitId },
    };
    for (cases) |c| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(io, ".git/refs/heads");
        if (c.head) |data| try tmp.dir.writeFile(io, .{ .sub_path = ".git/HEAD", .data = data });
        if (c.loose) |data| try tmp.dir.writeFile(io, .{ .sub_path = ".git/" ++ branch, .data = data });
        if (c.packed_refs) |data| try tmp.dir.writeFile(io, .{ .sub_path = ".git/packed-refs", .data = data });

        const got = verify_refs.readRevision(allocator, io, tmp.dir);
        if (c.want) |want| {
            const revision = try got;
            try std.testing.expectEqualStrings(want, &revision);
        } else |err| try std.testing.expectError(err, got);

        // `commit` is the WPT pin, so the check may accept exactly the cases that resolve to it.
        var out_buf: [512]u8 = undefined;
        var out = std.Io.Writer.fixed(&out_buf);
        const resolves = if (c.want) |_| true else |_| false;
        try std.testing.expectEqual(resolves, try verify_refs.checkRevision(allocator, io, tmp.dir, .wpt, &out));
        try std.testing.expectEqual(!resolves, std.mem.startsWith(u8, out.buffered(), "UNKNOWN_REVISION WPT"));
        try std.testing.expect(!try verify_refs.checkRevision(allocator, io, tmp.dir, .test262, &out));
    }
}

test "independent committed baseline and regression-diff gate pass cleanly and catch missing cases" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();

    var baseline = try wpt.loadPinnedBaseline(allocator);
    defer baseline.deinit();
    try std.testing.expectEqual(wpt.scorecard_schema_version, baseline.schema_version);
    try std.testing.expectEqual(report.results.items.len, baseline.entries.len);

    var verdict = try wpt.scorecard.evaluateGate(allocator, &report, baseline.entries, .{
        .strict_untracked_cases = true,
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
    try std.testing.expect(std.mem.indexOf(u8, md, wpt.refs.UpstreamRepo.wpt.pin()) != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "PASS") != null);

    // Dropping a case from the report must fail the gate with MISSING_CASE against the independent baseline.
    var truncated = wpt.SuiteReport.init(allocator);
    defer truncated.deinit();
    for (report.results.items[1..]) |r| {
        try truncated.record(r);
    }
    var miss_verdict = try wpt.scorecard.evaluateGate(allocator, &truncated, baseline.entries, .{
        .strict_untracked_cases = true,
    });
    defer miss_verdict.deinit();
    try std.testing.expect(!miss_verdict.passed);
    try std.testing.expectEqual(@as(u32, 1), miss_verdict.missing_cases);
}

test "committed baseline equals the regenerated one byte for byte, and tampering is located" {
    const allocator = std.testing.allocator;

    var report = try wpt.runAllSuites(allocator);
    defer report.deinit();
    const regenerated = try wpt.formatBaselineJson(allocator, &report);
    defer allocator.free(regenerated);

    const committed = wpt.pinned_baseline_json;
    if (wpt.scorecard.findBaselineMismatch(committed, regenerated)) |m| {
        std.debug.print("{f}", .{m});
        return error.BaselineOutOfDate;
    }

    // None of these fields is read by the per-case gate.
    const tampered = [_]struct { from: []const u8, to: []const u8, line: usize }{
        .{ .from = "\"schema_version\": 4", .to = "\"schema_version\": 5", .line = 2 },
        .{ .from = "\"authored_total\":179", .to = "\"authored_total\":180", .line = 3 },
        .{ .from = "{\"wpt\":\"87fa", .to = "{\"wpt\":\"97fa", .line = 4 },
        .{ .from = "\"scorecard_digest\": \"0x", .to = "\"scorecard_digest\": \"1x", .line = 5 },
        .{ .from = "\"totals\": {\"pass\":179", .to = "\"totals\": {\"pass\":178", .line = 6 },
    };
    for (tampered) |t| {
        const altered = try std.mem.replaceOwned(u8, allocator, committed, t.from, t.to);
        defer allocator.free(altered);
        const m = wpt.scorecard.findBaselineMismatch(altered, regenerated) orelse return error.TamperingMissed;
        try std.testing.expectEqual(t.line, m.line);
        try std.testing.expect(std.mem.indexOf(u8, m.committed, t.to) != null);
        try std.testing.expect(std.mem.indexOf(u8, m.regenerated, t.from) != null);
    }
    const truncated = wpt.scorecard.findBaselineMismatch(committed[0 .. committed.len - 1], regenerated) orelse return error.TamperingMissed;
    try std.testing.expectEqualStrings("<end of file>", truncated.committed);
}

test "regression-diff gate detects regressions, missing cases, unexpected xpass, duplicates, and provenance drift" {
    const allocator = std.testing.allocator;

    const baseline = [_]wpt.scorecard.BaselineEntry{
        .{ .id = "case/pass-now-fail", .subsystem = .html5, .style = .wpt, .expected = .pass, .related_upstream = .{ .repo = .wpt, .path = "a.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" } },
        .{ .id = "case/silent-skip", .subsystem = .html5, .style = .wpt, .expected = .pass, .related_upstream = .{ .repo = .wpt, .path = "b.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" } },
        .{ .id = "case/xfail-now-pass", .subsystem = .css, .style = .wpt, .expected = .xfail, .related_upstream = .{ .repo = .wpt, .path = "c.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" } },
        .{ .id = "case/dup", .subsystem = .js_engine, .style = .test262, .expected = .pass, .related_upstream = .{ .repo = .wpt, .path = "d.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" } },
        .{ .id = "case/provenance-drift", .subsystem = .css, .style = .wpt, .expected = .pass, .related_upstream = .{ .repo = .wpt, .path = "css/original.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" } },
    };

    var report = wpt.SuiteReport.init(allocator);
    defer report.deinit();

    // 1. Regression (expected pass, got fail)
    try report.record(.{
        .subsystem = .html5,
        .id = "case/pass-now-fail",
        .name = "regressed",
        .related_upstream = .{ .repo = .wpt, .path = "a.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" },
        .style = .wpt,
        .outcome = .fail,
        .detail = "boom",
    });
    // 2. case/silent-skip omitted intentionally -> must flag missing_case
    // 3. Unexpected XPass
    try report.record(.{
        .subsystem = .css,
        .id = "case/xfail-now-pass",
        .name = "xpass",
        .related_upstream = .{ .repo = .wpt, .path = "c.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" },
        .style = .wpt,
        .outcome = .xpass,
        .detail = "unexpectedly passed",
    });
    // 4. Duplicate ID + malformed related_upstream
    try report.record(.{
        .subsystem = .js_engine,
        .id = "case/dup",
        .name = "dup1",
        .related_upstream = .{ .repo = .wpt, .path = "d.html", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" },
        .style = .test262,
        .outcome = .pass,
        .detail = "",
    });
    try report.record(.{
        .subsystem = .js_engine,
        .id = "case/dup",
        .name = "dup2",
        .related_upstream = .{ .repo = .wpt, .path = "", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" },
        .style = .test262,
        .outcome = .pass,
        .detail = "",
    });
    // 5. Same ID passing, but related_upstream, style, subsystem, and class all drifted -> INVALID_METADATA
    try report.record(.{
        .subsystem = .js_engine,
        .id = "case/provenance-drift",
        .name = "drifted",
        .class = .upstream_executed,
        .related_upstream = .{ .repo = .test262, .path = "replaced.js", .blob = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391" },
        .style = .test262,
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
    // 1 malformed related_upstream on dup2 + 4 provenance drift findings on case/provenance-drift
    try std.testing.expectEqual(@as(u32, 5), verdict.invalid_metadata);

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

test "parseBaselineJson validates schema_version, non-empty fields, and rejects hostile inputs" {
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

    // Incompatible schema_version must be rejected with UnsupportedSchemaVersion.
    const bad_schema_json = try std.mem.replaceOwned(
        u8,
        allocator,
        json,
        "\"schema_version\": 4",
        "\"schema_version\": 999",
    );
    defer allocator.free(bad_schema_json);
    try std.testing.expectError(
        error.UnsupportedSchemaVersion,
        wpt.scorecard.parseBaselineJson(allocator, bad_schema_json, .{}),
    );

    // Blob IDs recorded at other upstream revisions, or at unstated ones, must be rejected.
    for (wpt.refs.UpstreamRepo.all) |repo| {
        const other_pin = try std.mem.replaceOwned(u8, allocator, json, repo.pin(), "0000000000000000000000000000000000000000");
        defer allocator.free(other_pin);
        try std.testing.expectError(error.UpstreamPinMismatch, wpt.scorecard.parseBaselineJson(allocator, other_pin, .{}));
    }
    try std.testing.expectError(
        error.UpstreamPinMismatch,
        wpt.scorecard.parseBaselineJson(allocator, "{\"schema_version\":4,\"related_upstream_pins\":{},\"cases\":[]}", .{}),
    );
    try std.testing.expectError(
        error.InvalidJson,
        wpt.scorecard.parseBaselineJson(allocator, "{\"schema_version\":4,\"cases\":[]}", .{}),
    );
    var minimal = try wpt.scorecard.parseBaselineJson(allocator, baseline_prefix ++ "\"cases\":[]}", .{});
    minimal.deinit();

    // Empty id, missing or unknown class, or malformed related_upstream must be rejected with InvalidCaseEntry.
    const empty_id_json =
        baseline_prefix ++ "\"cases\":[{\"id\":\"\",\"class\":\"authored\",\"style\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}";
    try std.testing.expectError(
        error.InvalidCaseEntry,
        wpt.scorecard.parseBaselineJson(allocator, empty_id_json, .{}),
    );

    const bad_rows = [_][]const u8{
        baseline_prefix ++ "\"cases\":[{\"id\":\"html5/a\",\"style\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}",
        baseline_prefix ++ "\"cases\":[{\"id\":\"html5/a\",\"class\":\"upstream\",\"style\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}",
        baseline_prefix ++ "\"cases\":[{\"id\":\"html5/a\",\"class\":\"authored\",\"related_upstream\":\"wpt/a.html\",\"style\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}",
        baseline_prefix ++ "\"cases\":[{\"id\":\"html5/a\",\"class\":\"authored\",\"related_upstream\":{\"repo\":\"wpt\",\"path\":\"a.html\"},\"style\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}",
        baseline_prefix ++ "\"cases\":[{\"id\":\"html5/a\",\"class\":\"authored\",\"related_upstream\":{\"repo\":\"wpt\",\"path\":\"\",\"blob\":\"e69de29bb2d1d6434b8b29ae775ad8c2e48c5391\"},\"style\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}",
        baseline_prefix ++ "\"cases\":[{\"id\":\"html5/a\",\"class\":\"authored\",\"related_upstream\":{\"repo\":\"cdp\",\"path\":\"a.html\",\"blob\":\"e69de29bb2d1d6434b8b29ae775ad8c2e48c5391\"},\"style\":\"wpt\",\"subsystem\":\"html5\",\"outcome\":\"PASS\"}]}",
    };
    for (bad_rows) |bad| {
        try std.testing.expectError(error.InvalidCaseEntry, wpt.scorecard.parseBaselineJson(allocator, bad, .{}));
    }

    // Hostile / malformed JSON inputs must fail closed without panicking or leaking.
    const hostile_inputs = [_][]const u8{
        "",
        "null",
        "{}",
        "{\"cases\":[]}",
        baseline_prefix ++ "\"cases\": \"not-an-array\"}",
        baseline_prefix ++ "\"cases\": [{\"id\": 123}]}",
        baseline_prefix ++ "\"cases\": [{\"id\": \"unterminated",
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

test "fixture paint checks reject blank and background-only frames" {
    const allocator = std.testing.allocator;

    for (wpt.fixtures.all_fixtures) |spec| {
        var fb = try wpt.fixtures.Framebuffer.init(allocator, spec.viewport_w, spec.viewport_h);
        defer fb.deinit();
        try std.testing.expectError(error.FixtureNotPainted, wpt.fixtures.checkPaint(&fb, spec));

        // Flood with each colour the fixture expects: no single flat colour may satisfy it.
        for (spec.pixels) |flood| {
            var i: usize = 0;
            while (i < fb.pixels.len) : (i += 4) {
                fb.pixels[i] = @truncate(flood.rgb >> 16);
                fb.pixels[i + 1] = @truncate(flood.rgb >> 8);
                fb.pixels[i + 2] = @truncate(flood.rgb);
                fb.pixels[i + 3] = 255;
            }
            try std.testing.expectError(error.FixtureNotPainted, wpt.fixtures.checkPaint(&fb, spec));
        }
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
    try std.testing.expect(std.mem.indexOf(u8, md, "# reticle-wpt Authored-Case Scorecard") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Authored Case Results") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "Storage & Security") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "DevTools Protocol (CDP)") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "Engine (Fetch/Forms/History/CDP)") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Documented Spec Gaps (XFail)") == null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Multi-Component Web Fixtures") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "## Micro-Benchmarks") != null);

    const json = try wpt.runner.formatJsonReport(allocator, &report, &metrics, &benches);
    defer allocator.free(json);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"totals\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"related_upstream_pins\"") != null);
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

test {
    _ = @import("scaling_tests.zig");
}

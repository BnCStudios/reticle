//! Commit-pinned parity manifest, deterministic JSON/Markdown scorecard emitter,
//! bounded baseline JSON parser, and regression-diff gate checker.

const std = @import("std");
const runner = @import("runner.zig");

pub const ExpectedOutcome = enum {
    pass,
    xfail,

    pub fn label(self: ExpectedOutcome) []const u8 {
        return switch (self) {
            .pass => "PASS",
            .xfail => "XFAIL",
        };
    }

    pub fn fromOutcome(outcome: runner.Outcome) ?ExpectedOutcome {
        return switch (outcome) {
            .pass => .pass,
            .xfail => .xfail,
            .fail, .xpass => null,
        };
    }
};

pub const BaselineEntry = struct {
    id: []const u8,
    upstream_path: []const u8,
    source_suite: runner.UpstreamSuite,
    subsystem: runner.Subsystem,
    expected: ExpectedOutcome,
};

pub const FindingKind = enum {
    regression,
    unexpected_failure,
    unexpected_xpass,
    missing_case,
    duplicate_id,
    invalid_metadata,
    new_case,

    pub fn label(self: FindingKind) []const u8 {
        return switch (self) {
            .regression => "REGRESSION",
            .unexpected_failure => "UNEXPECTED_FAILURE",
            .unexpected_xpass => "UNEXPECTED_XPASS",
            .missing_case => "MISSING_CASE",
            .duplicate_id => "DUPLICATE_ID",
            .invalid_metadata => "INVALID_METADATA",
            .new_case => "NEW_CASE",
        };
    }

    pub fn isBlocking(self: FindingKind, strict_untracked: bool) bool {
        return switch (self) {
            .regression,
            .unexpected_failure,
            .unexpected_xpass,
            .missing_case,
            .duplicate_id,
            .invalid_metadata,
            => true,
            .new_case => strict_untracked,
        };
    }
};

pub const GateFinding = struct {
    kind: FindingKind,
    id: []const u8,
    detail: []const u8,
};

pub const GateConfig = struct {
    /// When true, any case present in the current run but absent from the baseline
    /// also fails the gate. When false, new passing cases are recorded as informational.
    strict_untracked_cases: bool = false,
    /// Require every case to declare a non-empty upstream_path.
    require_upstream_path: bool = true,
};

pub const GateVerdict = struct {
    allocator: std.mem.Allocator,
    passed: bool = true,
    regressions: u32 = 0,
    unexpected_failures: u32 = 0,
    unexpected_xpasses: u32 = 0,
    missing_cases: u32 = 0,
    duplicate_ids: u32 = 0,
    invalid_metadata: u32 = 0,
    new_cases: u32 = 0,
    findings: std.ArrayListUnmanaged(GateFinding) = .empty,

    pub fn init(allocator: std.mem.Allocator) GateVerdict {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *GateVerdict) void {
        self.findings.deinit(self.allocator);
        self.* = undefined;
    }

    fn addFinding(self: *GateVerdict, config: GateConfig, kind: FindingKind, id: []const u8, detail: []const u8) !void {
        try self.findings.append(self.allocator, .{
            .kind = kind,
            .id = id,
            .detail = detail,
        });
        switch (kind) {
            .regression => self.regressions += 1,
            .unexpected_failure => self.unexpected_failures += 1,
            .unexpected_xpass => self.unexpected_xpasses += 1,
            .missing_case => self.missing_cases += 1,
            .duplicate_id => self.duplicate_ids += 1,
            .invalid_metadata => self.invalid_metadata += 1,
            .new_case => self.new_cases += 1,
        }
        if (kind.isBlocking(config.strict_untracked_cases)) {
            self.passed = false;
        }
    }
};

/// Build a canonical baseline slice from a set of registered TestCase slices
/// (used to verify zero silent skips and exact manifest fidelity against the pinned commit).
pub fn buildManifestFromSuites(
    allocator: std.mem.Allocator,
    suite_slices: []const []const runner.TestCase,
) ![]BaselineEntry {
    var total: usize = 0;
    for (suite_slices) |slice| total += slice.len;

    var entries = try allocator.alloc(BaselineEntry, total);
    errdefer allocator.free(entries);

    var idx: usize = 0;
    for (suite_slices) |slice| {
        for (slice) |tc| {
            entries[idx] = .{
                .id = tc.id,
                .upstream_path = tc.upstream_path,
                .source_suite = tc.source_suite,
                .subsystem = tc.subsystem,
                .expected = if (tc.expected_xfail) .xfail else .pass,
            };
            idx += 1;
        }
    }
    return entries;
}

/// Evaluate a conformance run against a pinned baseline with zero-silent-skip enforcement.
pub fn evaluateGate(
    allocator: std.mem.Allocator,
    report: *const runner.SuiteReport,
    baseline: []const BaselineEntry,
    config: GateConfig,
) !GateVerdict {
    var verdict = GateVerdict.init(allocator);
    errdefer verdict.deinit();

    var base_map = std.StringHashMapUnmanaged(BaselineEntry){};
    defer base_map.deinit(allocator);
    try base_map.ensureTotalCapacity(allocator, @intCast(@min(baseline.len, 65535)));

    for (baseline) |entry| {
        if (entry.id.len == 0) {
            try verdict.addFinding(config, .invalid_metadata, "<empty>", "baseline entry has empty id");
            continue;
        }
        if (config.require_upstream_path and entry.upstream_path.len == 0) {
            try verdict.addFinding(config, .invalid_metadata, entry.id, "baseline entry missing upstream_path");
        }
        const gop = try base_map.getOrPut(allocator, entry.id);
        if (gop.found_existing) {
            try verdict.addFinding(config, .duplicate_id, entry.id, "duplicate id in baseline manifest");
        } else {
            gop.value_ptr.* = entry;
        }
    }

    var seen_map = std.StringHashMapUnmanaged(void){};
    defer seen_map.deinit(allocator);
    try seen_map.ensureTotalCapacity(allocator, @intCast(@min(report.results.items.len, 65535)));

    for (report.results.items) |res| {
        if (res.id.len == 0) {
            try verdict.addFinding(config, .invalid_metadata, "<empty>", "executed case has empty id");
            continue;
        }
        if (config.require_upstream_path and res.upstream_path.len == 0) {
            try verdict.addFinding(config, .invalid_metadata, res.id, "executed case missing upstream_path");
        }
        const seen_gop = try seen_map.getOrPut(allocator, res.id);
        if (seen_gop.found_existing) {
            try verdict.addFinding(config, .duplicate_id, res.id, "duplicate id in executed report");
            continue;
        }

        if (base_map.get(res.id)) |expected_entry| {
            if (!std.mem.eql(u8, res.upstream_path, expected_entry.upstream_path)) {
                try verdict.addFinding(config, .invalid_metadata, res.id, "upstream_path drifted from pinned baseline");
            }
            if (res.source_suite != expected_entry.source_suite) {
                try verdict.addFinding(config, .invalid_metadata, res.id, "source_suite drifted from pinned baseline");
            }
            if (res.subsystem != expected_entry.subsystem) {
                try verdict.addFinding(config, .invalid_metadata, res.id, "subsystem drifted from pinned baseline");
            }
            switch (res.outcome) {
                .pass => {
                    if (expected_entry.expected == .xfail) {
                        try verdict.addFinding(config, .unexpected_xpass, res.id, "baseline XFAIL now passes; update manifest");
                    }
                },
                .xfail => {
                    if (expected_entry.expected == .pass) {
                        try verdict.addFinding(config, .regression, res.id, "baseline PASS regressed to XFAIL");
                    }
                },
                .fail => {
                    if (expected_entry.expected == .pass) {
                        try verdict.addFinding(config, .regression, res.id, res.detail orelse "baseline PASS regressed to FAIL");
                    } else {
                        try verdict.addFinding(config, .unexpected_failure, res.id, res.detail orelse "unexpected FAIL");
                    }
                },
                .xpass => {
                    try verdict.addFinding(config, .unexpected_xpass, res.id, res.detail orelse "expected XFAIL passed unexpectedly");
                },
            }
        } else {
            switch (res.outcome) {
                .pass => try verdict.addFinding(config, .new_case, res.id, "new passing case not in baseline"),
                .xfail => try verdict.addFinding(config, .new_case, res.id, "new xfail case not in baseline"),
                .fail => try verdict.addFinding(config, .unexpected_failure, res.id, res.detail orelse "new case failed"),
                .xpass => try verdict.addFinding(config, .unexpected_xpass, res.id, res.detail orelse "new case xpassed"),
            }
        }
    }

    // Zero silent skips: every baseline entry must have been executed.
    for (baseline) |entry| {
        if (entry.id.len == 0) continue;
        if (!seen_map.contains(entry.id)) {
            try verdict.addFinding(config, .missing_case, entry.id, "baseline case omitted or silently skipped");
        }
    }

    return verdict;
}

pub const ParseLimits = struct {
    max_json_bytes: usize = 2 * 1024 * 1024,
    max_cases: usize = 4096,
    expected_schema_version: ?u32 = runner.scorecard_schema_version,
    expected_pinned_commit: ?[]const u8 = runner.pinned_repo_commit,
};

pub const ParseError = error{
    InputTooLarge,
    InvalidJson,
    UnsupportedSchemaVersion,
    CommitPinMismatch,
    TooManyCases,
    MissingCasesArray,
    InvalidCaseEntry,
    OutOfMemory,
};

pub const ParsedBaseline = struct {
    allocator: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    schema_version: u32,
    pinned_commit: []const u8,
    entries: []BaselineEntry,

    pub fn deinit(self: *ParsedBaseline) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// Bounded, fail-closed JSON parser for a previously emitted parity scorecard.
/// Never panics on malformed, truncated, deeply nested, or oversized JSON.
pub fn parseBaselineJson(
    allocator: std.mem.Allocator,
    json_bytes: []const u8,
    limits: ParseLimits,
) ParseError!ParsedBaseline {
    if (json_bytes.len == 0) return error.InvalidJson;
    if (json_bytes.len > limits.max_json_bytes) return error.InputTooLarge;

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const aa = arena.allocator();

    const parsed = std.json.parseFromSliceLeaky(std.json.Value, aa, json_bytes, .{
        .allocate = .alloc_always,
        .max_value_len = limits.max_json_bytes,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidJson,
    };

    if (parsed != .object) return error.InvalidJson;
    const root_obj = parsed.object;

    const schema_val = root_obj.get("schema_version") orelse return error.InvalidJson;
    if (schema_val != .integer or schema_val.integer < 0 or schema_val.integer > std.math.maxInt(u32)) {
        return error.InvalidJson;
    }
    const schema_version: u32 = @intCast(schema_val.integer);
    if (limits.expected_schema_version) |exp_schema| {
        if (schema_version != exp_schema) return error.UnsupportedSchemaVersion;
    }

    const commit_val = root_obj.get("pinned_commit") orelse return error.InvalidJson;
    if (commit_val != .string or commit_val.string.len == 0) return error.InvalidJson;
    if (limits.expected_pinned_commit) |exp_commit| {
        if (!std.mem.eql(u8, commit_val.string, exp_commit)) return error.CommitPinMismatch;
    }

    const cases_val = root_obj.get("cases") orelse return error.MissingCasesArray;
    if (cases_val != .array) return error.MissingCasesArray;
    if (cases_val.array.items.len > limits.max_cases) return error.TooManyCases;

    var list = try aa.alloc(BaselineEntry, cases_val.array.items.len);
    for (cases_val.array.items, 0..) |item, i| {
        if (item != .object) return error.InvalidCaseEntry;
        const obj = item.object;

        const id_v = obj.get("id") orelse return error.InvalidCaseEntry;
        const up_v = obj.get("upstream_path") orelse return error.InvalidCaseEntry;
        const suite_v = obj.get("source_suite") orelse return error.InvalidCaseEntry;
        const sub_v = obj.get("subsystem") orelse return error.InvalidCaseEntry;
        const out_v = obj.get("outcome") orelse return error.InvalidCaseEntry;

        if (id_v != .string or up_v != .string or suite_v != .string or sub_v != .string or out_v != .string) {
            return error.InvalidCaseEntry;
        }
        if (id_v.string.len == 0 or up_v.string.len == 0) {
            return error.InvalidCaseEntry;
        }
        const src_suite = runner.UpstreamSuite.fromKey(suite_v.string) orelse return error.InvalidCaseEntry;
        const sub = runner.Subsystem.fromKey(sub_v.string) orelse return error.InvalidCaseEntry;
        const outcome = runner.Outcome.fromLabel(out_v.string) orelse return error.InvalidCaseEntry;
        const expected = ExpectedOutcome.fromOutcome(outcome) orelse return error.InvalidCaseEntry;

        list[i] = .{
            .id = id_v.string,
            .upstream_path = up_v.string,
            .source_suite = src_suite,
            .subsystem = sub,
            .expected = expected,
        };
    }

    return .{
        .allocator = allocator,
        .arena = arena,
        .schema_version = schema_version,
        .pinned_commit = commit_val.string,
        .entries = list,
    };
}

/// Deterministic canonical JSON parity scorecard (no wall-clock or benchmark timing).
pub fn formatJsonScorecard(
    allocator: std.mem.Allocator,
    report: *const runner.SuiteReport,
    gate_opt: ?*const GateVerdict,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    try out.appendSlice(allocator, "{\n  \"schema_version\": ");
    try runner.appendFmt(allocator, &out, "{d},\n  \"pinned_commit\": ", .{runner.scorecard_schema_version});
    try runner.appendJsonStr(allocator, &out, runner.pinned_repo_commit);
    try out.appendSlice(allocator, ",\n  \"pinned_branch\": ");
    try runner.appendJsonStr(allocator, &out, runner.pinned_repo_branch);
    try runner.appendFmt(allocator, &out, ",\n  \"scorecard_digest\": \"0x{x:0>16}\",\n  \"totals\": {{", .{
        report.scorecardDigest(),
    });
    try runner.appendFmt(allocator, &out, "\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d},\"parity_pct\":{d:.2}", .{
        report.totals.pass,
        report.totals.xfail,
        report.totals.fail,
        report.totals.xpass,
        report.totals.total(),
        report.totals.parityPercent(),
    });
    try out.appendSlice(allocator, "},\n  \"upstream_suites\": {\n");
    for (runner.UpstreamSuite.all, 0..) |up, i| {
        const s = report.by_upstream[i];
        try out.appendSlice(allocator, "    ");
        try runner.appendJsonStr(allocator, &out, up.key());
        try runner.appendFmt(allocator, &out, ": {{\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d},\"parity_pct\":{d:.2}}}", .{
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
            s.parityPercent(),
        });
        if (i + 1 < runner.UpstreamSuite.count) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }
    try out.appendSlice(allocator, "  },\n  \"subsystems\": {\n");
    for (runner.Subsystem.all, 0..) |sub, i| {
        const s = report.by_subsystem[i];
        try out.appendSlice(allocator, "    ");
        try runner.appendJsonStr(allocator, &out, sub.key());
        try runner.appendFmt(allocator, &out, ": {{\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d},\"parity_pct\":{d:.2}}}", .{
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
            s.parityPercent(),
        });
        if (i + 1 < runner.Subsystem.count) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }
    try out.appendSlice(allocator, "  },\n  \"cases\": [\n");
    for (report.results.items, 0..) |r, i| {
        try out.appendSlice(allocator, "    {\"id\":");
        try runner.appendJsonStr(allocator, &out, r.id);
        try out.appendSlice(allocator, ",\"upstream_path\":");
        try runner.appendJsonStr(allocator, &out, r.upstream_path);
        try out.appendSlice(allocator, ",\"source_suite\":");
        try runner.appendJsonStr(allocator, &out, r.source_suite.key());
        try out.appendSlice(allocator, ",\"subsystem\":");
        try runner.appendJsonStr(allocator, &out, r.subsystem.key());
        try out.appendSlice(allocator, ",\"outcome\":");
        try runner.appendJsonStr(allocator, &out, r.outcome.label());
        try out.appendSlice(allocator, ",\"name\":");
        try runner.appendJsonStr(allocator, &out, r.name);
        if (r.detail) |d| {
            try out.appendSlice(allocator, ",\"detail\":");
            try runner.appendJsonStr(allocator, &out, d);
        }
        try out.append(allocator, '}');
        if (i + 1 < report.results.items.len) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }
    if (gate_opt) |g| {
        try out.appendSlice(allocator, "  ],\n  \"gate\": ");
        try appendGateJsonBody(allocator, &out, g);
        try out.appendSlice(allocator, "\n}\n");
    } else {
        try out.appendSlice(allocator, "  ]\n}\n");
    }

    return try out.toOwnedSlice(allocator);
}

fn appendGateJsonBody(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), g: *const GateVerdict) !void {
    try runner.appendFmt(
        allocator,
        out,
        "{{\"passed\":{s},\"regressions\":{d},\"unexpected_failures\":{d},\"unexpected_xpasses\":{d},\"missing_cases\":{d},\"duplicate_ids\":{d},\"invalid_metadata\":{d},\"new_cases\":{d},\"findings\":[",
        .{
            if (g.passed) "true" else "false",
            g.regressions,
            g.unexpected_failures,
            g.unexpected_xpasses,
            g.missing_cases,
            g.duplicate_ids,
            g.invalid_metadata,
            g.new_cases,
        },
    );
    for (g.findings.items, 0..) |f, i| {
        if (i > 0) try out.append(allocator, ',');
        try out.appendSlice(allocator, "{\"kind\":");
        try runner.appendJsonStr(allocator, out, f.kind.label());
        try out.appendSlice(allocator, ",\"id\":");
        try runner.appendJsonStr(allocator, out, f.id);
        try out.appendSlice(allocator, ",\"detail\":");
        try runner.appendJsonStr(allocator, out, f.detail);
        try out.append(allocator, '}');
    }
    try out.appendSlice(allocator, "]}");
}

pub fn formatGateJson(allocator: std.mem.Allocator, g: *const GateVerdict) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try appendGateJsonBody(allocator, &out, g);
    try out.append(allocator, '\n');
    return try out.toOwnedSlice(allocator);
}

pub fn formatGateMarkdown(allocator: std.mem.Allocator, g: *const GateVerdict) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    try out.appendSlice(allocator, "## Regression-Diff Gate\n\n");
    try runner.appendFmt(allocator, &out, "- **Status:** `{s}`\n", .{if (g.passed) "PASS" else "FAIL"});
    try runner.appendFmt(
        allocator,
        &out,
        "- **Regressions:** {d} | **Unexpected Failures:** {d} | **Unexpected XPass:** {d} | **Missing Cases (Silent Skips):** {d} | **Duplicate IDs:** {d} | **Invalid Metadata:** {d} | **New Cases:** {d}\n\n",
        .{
            g.regressions,
            g.unexpected_failures,
            g.unexpected_xpasses,
            g.missing_cases,
            g.duplicate_ids,
            g.invalid_metadata,
            g.new_cases,
        },
    );

    if (g.findings.items.len > 0) {
        try out.appendSlice(allocator, "| Kind | Case ID | Detail |\n");
        try out.appendSlice(allocator, "| --- | --- | --- |\n");
        for (g.findings.items) |f| {
            try runner.appendFmt(allocator, &out, "| `{s}` | `{s}` | {s} |\n", .{
                f.kind.label(),
                f.id,
                f.detail,
            });
        }
        try out.append(allocator, '\n');
    }

    return try out.toOwnedSlice(allocator);
}

/// Deterministic Markdown parity scorecard (no wall-clock or benchmark timing).
pub fn formatMarkdownScorecard(
    allocator: std.mem.Allocator,
    report: *const runner.SuiteReport,
    gate_opt: ?*const GateVerdict,
) ![]u8 {
    const base_md = try runner.formatMarkdownReport(allocator, report, &.{}, &.{});
    if (gate_opt == null) return base_md;
    defer allocator.free(base_md);

    const gate_md = try formatGateMarkdown(allocator, gate_opt.?);
    defer allocator.free(gate_md);

    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, base_md);
    try out.appendSlice(allocator, gate_md);
    return try out.toOwnedSlice(allocator);
}

//! Runner for hand-written cases, scorecard aggregation, and Markdown/JSON report formatters.

const std = @import("std");
const refs = @import("refs.zig");

pub const scorecard_schema_version: u32 = 4;

/// Where a row's verdict comes from.
pub const RowClass = enum(u8) {
    /// Hand-written in this package; checks assertions chosen by this project.
    authored,
    /// An unmodified upstream test file was executed.
    upstream_executed,
    /// Output was compared against Chromium.
    chromium_compared,

    pub const all = [_]RowClass{ .authored, .upstream_executed, .chromium_compared };
    pub const count: usize = all.len;

    pub fn key(self: RowClass) []const u8 {
        return @tagName(self);
    }

    pub fn fromKey(k: []const u8) ?RowClass {
        return std.meta.stringToEnum(RowClass, k);
    }
};

/// Test format a case imitates. Says nothing about running upstream files.
pub const CaseStyle = enum(u8) {
    wpt,
    test262,
    cdp,
    browser_fixture,

    pub const all = [_]CaseStyle{ .wpt, .test262, .cdp, .browser_fixture };
    pub const count: usize = all.len;

    pub fn label(self: CaseStyle) []const u8 {
        return switch (self) {
            .wpt => "WPT-style",
            .test262 => "Test262-style",
            .cdp => "CDP-style",
            .browser_fixture => "Fixtures",
        };
    }

    pub fn key(self: CaseStyle) []const u8 {
        return switch (self) {
            .wpt => "wpt",
            .test262 => "test262",
            .cdp => "cdp",
            .browser_fixture => "browser_fixture",
        };
    }

    pub fn fromKey(k: []const u8) ?CaseStyle {
        inline for (all) |item| {
            if (std.mem.eql(u8, item.key(), k)) return item;
        }
        return null;
    }
};

pub const Subsystem = enum(u8) {
    html5,
    css,
    layout,
    svg_render,
    js_engine,
    dom_runtime,
    storage_security,
    devtools,
    engine,
    fixtures,

    pub const all = [_]Subsystem{
        .html5,
        .css,
        .layout,
        .svg_render,
        .js_engine,
        .dom_runtime,
        .storage_security,
        .devtools,
        .engine,
        .fixtures,
    };
    pub const count: usize = all.len;

    pub fn label(self: Subsystem) []const u8 {
        return switch (self) {
            .html5 => "HTML5 Parsing",
            .css => "CSS Cascade & Selectors",
            .layout => "Layout Geometry",
            .svg_render => "SVG & Render Pixels",
            .js_engine => "JS Engine (Test262-style)",
            .dom_runtime => "DOM Runtime & Forms",
            .storage_security => "Storage & Security",
            .devtools => "DevTools Protocol (CDP)",
            .engine => "Engine (Fetch/Forms/History/CDP)",
            .fixtures => "Multi-Component Fixtures",
        };
    }

    pub fn key(self: Subsystem) []const u8 {
        return switch (self) {
            .html5 => "html5",
            .css => "css",
            .layout => "layout",
            .svg_render => "svg_render",
            .js_engine => "js_engine",
            .dom_runtime => "dom_runtime",
            .storage_security => "storage_security",
            .devtools => "devtools",
            .engine => "engine",
            .fixtures => "fixtures",
        };
    }

    pub fn fromKey(k: []const u8) ?Subsystem {
        inline for (all) |item| {
            if (std.mem.eql(u8, item.key(), k)) return item;
        }
        return null;
    }
};

pub const Outcome = enum {
    pass,
    xfail,
    fail,
    xpass,

    pub fn label(self: Outcome) []const u8 {
        return switch (self) {
            .pass => "PASS",
            .xfail => "XFAIL",
            .fail => "FAIL",
            .xpass => "XPASS",
        };
    }

    pub fn fromLabel(s: []const u8) ?Outcome {
        if (std.mem.eql(u8, s, "PASS")) return .pass;
        if (std.mem.eql(u8, s, "XFAIL")) return .xfail;
        if (std.mem.eql(u8, s, "FAIL")) return .fail;
        if (std.mem.eql(u8, s, "XPASS")) return .xpass;
        return null;
    }
};

pub const TestFn = *const fn (std.mem.Allocator) anyerror!void;

pub const TestCase = struct {
    subsystem: Subsystem,
    id: []const u8,
    class: RowClass = .authored,
    related_upstream: ?refs.RelatedUpstream = null,
    style: CaseStyle = .wpt,
    name: []const u8,
    expected_xfail: bool = false,
    xfail_reason: ?[]const u8 = null,
    run_fn: TestFn,
};

pub const CaseResult = struct {
    subsystem: Subsystem,
    id: []const u8,
    class: RowClass = .authored,
    related_upstream: ?refs.RelatedUpstream = null,
    style: CaseStyle = .wpt,
    name: []const u8,
    outcome: Outcome,
    detail: ?[]const u8 = null,
};

pub const SubsystemStats = struct {
    pass: u32 = 0,
    xfail: u32 = 0,
    fail: u32 = 0,
    xpass: u32 = 0,

    pub fn add(self: *SubsystemStats, outcome: Outcome) void {
        switch (outcome) {
            .pass => self.pass += 1,
            .xfail => self.xfail += 1,
            .fail => self.fail += 1,
            .xpass => self.xpass += 1,
        }
    }

    pub fn total(self: SubsystemStats) u32 {
        return self.pass + self.xfail + self.fail + self.xpass;
    }

    pub fn passPercent(self: SubsystemStats) f64 {
        const t = self.total();
        if (t == 0) return 0.0;
        return (@as(f64, @floatFromInt(self.pass)) * 100.0) / @as(f64, @floatFromInt(t));
    }
};

pub const BenchmarkResult = struct {
    name: []const u8,
    iterations: u32,
    elapsed_ns: u64,
    checksum: u64,

    pub fn nsPerOp(self: BenchmarkResult) u64 {
        if (self.iterations == 0) return 0;
        return self.elapsed_ns / self.iterations;
    }

    pub fn opsPerSec(self: BenchmarkResult) f64 {
        if (self.elapsed_ns == 0) return 0.0;
        return (@as(f64, @floatFromInt(self.iterations)) * 1_000_000_000.0) / @as(f64, @floatFromInt(self.elapsed_ns));
    }
};

pub const FixtureMetric = struct {
    name: []const u8,
    viewport_w: u32,
    viewport_h: u32,
    layout_nodes: usize,
    display_commands: usize,
    png_bytes: usize,
    png_hash: u64,
    deterministic: bool,
};

pub const Headline = struct {
    authored_passed: u32,
    authored_total: u32,
    upstream_files_executed: u32,
    chromium_comparisons: u32,
};

pub const AuthoredTables = struct {
    by_subsystem: [Subsystem.count]SubsystemStats = @splat(.{}),
    by_style: [CaseStyle.count]SubsystemStats = @splat(.{}),
    totals: SubsystemStats,
};

pub const SuiteReport = struct {
    allocator: std.mem.Allocator,
    results: std.ArrayListUnmanaged(CaseResult) = .empty,
    by_subsystem: [Subsystem.count]SubsystemStats = @splat(.{}),
    by_style: [CaseStyle.count]SubsystemStats = @splat(.{}),
    by_class: [RowClass.count]SubsystemStats = @splat(.{}),
    totals: SubsystemStats = .{},

    pub fn init(allocator: std.mem.Allocator) SuiteReport {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *SuiteReport) void {
        self.results.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn record(self: *SuiteReport, res: CaseResult) !void {
        try self.results.append(self.allocator, res);
        self.by_subsystem[@backingInt(res.subsystem)].add(res.outcome);
        self.by_style[@backingInt(res.style)].add(res.outcome);
        self.by_class[@backingInt(res.class)].add(res.outcome);
        self.totals.add(res.outcome);
    }

    /// Breakdown of the authored rows alone; `by_subsystem` and `by_style` cover every class.
    pub fn authoredTables(self: *const SuiteReport) AuthoredTables {
        var tables: AuthoredTables = .{ .totals = self.by_class[@backingInt(RowClass.authored)] };
        for (self.results.items) |r| {
            if (r.class != .authored) continue;
            tables.by_subsystem[@backingInt(r.subsystem)].add(r.outcome);
            tables.by_style[@backingInt(r.style)].add(r.outcome);
        }
        return tables;
    }

    pub fn headline(self: *const SuiteReport) Headline {
        const authored = self.by_class[@backingInt(RowClass.authored)];
        return .{
            .authored_passed = authored.pass,
            .authored_total = authored.total(),
            .upstream_files_executed = self.by_class[@backingInt(RowClass.upstream_executed)].total(),
            .chromium_comparisons = self.by_class[@backingInt(RowClass.chromium_compared)].total(),
        };
    }

    pub fn hasUnexpectedFailures(self: *const SuiteReport) bool {
        return self.totals.fail > 0 or self.totals.xpass > 0;
    }

    /// Deterministic FNV-1a 64-bit digest over the schema version, upstream pins, and canonical
    /// case outcome vector. Independent of wall-clock or benchmark timing.
    pub fn scorecardDigest(self: *const SuiteReport) u64 {
        var h: u64 = 0xcbf29ce484222325;
        h = fnv1a64Update(h, "v4\x00");
        for (refs.UpstreamRepo.all) |repo| {
            h = fnv1a64Update(h, repo.pin());
            h = fnv1a64Update(h, "\x1f");
        }
        for (self.results.items) |r| {
            h = fnv1a64Update(h, r.id);
            h = fnv1a64Update(h, "\x1f");
            h = fnv1a64Update(h, r.class.key());
            h = fnv1a64Update(h, "\x1f");
            if (r.related_upstream) |m| {
                h = fnv1a64Update(h, m.repo.key());
                h = fnv1a64Update(h, "/");
                h = fnv1a64Update(h, m.path);
                h = fnv1a64Update(h, "@");
                h = fnv1a64Update(h, m.blob);
            }
            h = fnv1a64Update(h, "\x1f");
            h = fnv1a64Update(h, r.style.key());
            h = fnv1a64Update(h, "\x1f");
            h = fnv1a64Update(h, r.subsystem.key());
            h = fnv1a64Update(h, "\x1f");
            h = fnv1a64Update(h, r.outcome.label());
            h = fnv1a64Update(h, "\n");
        }
        return h;
    }
};

pub fn runCases(
    allocator: std.mem.Allocator,
    cases: []const TestCase,
    report: *SuiteReport,
) !void {
    for (cases) |tc| {
        const exec_res = tc.run_fn(allocator);
        if (exec_res) |_| {
            if (tc.expected_xfail) {
                try report.record(.{
                    .subsystem = tc.subsystem,
                    .id = tc.id,
                    .class = tc.class,
                    .related_upstream = tc.related_upstream,
                    .style = tc.style,
                    .name = tc.name,
                    .outcome = .xpass,
                    .detail = tc.xfail_reason,
                });
            } else {
                try report.record(.{
                    .subsystem = tc.subsystem,
                    .id = tc.id,
                    .class = tc.class,
                    .related_upstream = tc.related_upstream,
                    .style = tc.style,
                    .name = tc.name,
                    .outcome = .pass,
                    .detail = null,
                });
            }
        } else |err| {
            if (tc.expected_xfail) {
                try report.record(.{
                    .subsystem = tc.subsystem,
                    .id = tc.id,
                    .class = tc.class,
                    .related_upstream = tc.related_upstream,
                    .style = tc.style,
                    .name = tc.name,
                    .outcome = .xfail,
                    .detail = tc.xfail_reason orelse @errorName(err),
                });
            } else {
                try report.record(.{
                    .subsystem = tc.subsystem,
                    .id = tc.id,
                    .class = tc.class,
                    .related_upstream = tc.related_upstream,
                    .style = tc.style,
                    .name = tc.name,
                    .outcome = .fail,
                    .detail = @errorName(err),
                });
            }
        }
    }
}

pub fn expect(cond: bool) error{AssertionFailed}!void {
    if (!cond) return error.AssertionFailed;
}

pub fn expectEq(comptime T: type, expected: T, actual: T) error{AssertionFailed}!void {
    if (expected != actual) return error.AssertionFailed;
}

pub fn expectApprox(expected: f32, actual: f32, tol: f32) error{AssertionFailed}!void {
    if (@abs(expected - actual) > tol) return error.AssertionFailed;
}

pub fn expectApproxF64(expected: f64, actual: f64, tol: f64) error{AssertionFailed}!void {
    if (@abs(expected - actual) > tol) return error.AssertionFailed;
}

pub fn expectStr(expected: []const u8, actual: []const u8) error{AssertionFailed}!void {
    if (!std.mem.eql(u8, expected, actual)) return error.AssertionFailed;
}

pub fn fnv1a64Update(seed: u64, bytes: []const u8) u64 {
    var h = seed;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

pub fn fnv1a64(bytes: []const u8) u64 {
    return fnv1a64Update(0xcbf29ce484222325, bytes);
}

pub fn appendFmt(allocator: std.mem.Allocator, buf: *std.ArrayListUnmanaged(u8), comptime fmt: []const u8, args: anytype) !void {
    const tmp = try std.fmt.allocPrint(allocator, fmt, args);
    defer allocator.free(tmp);
    try buf.appendSlice(allocator, tmp);
}

pub fn appendJsonStr(allocator: std.mem.Allocator, buf: *std.ArrayListUnmanaged(u8), s: []const u8) !void {
    try buf.append(allocator, '"');
    for (s) |c| {
        switch (c) {
            '"' => try buf.appendSlice(allocator, "\\\""),
            '\\' => try buf.appendSlice(allocator, "\\\\"),
            '\n' => try buf.appendSlice(allocator, "\\n"),
            '\r' => try buf.appendSlice(allocator, "\\r"),
            '\t' => try buf.appendSlice(allocator, "\\t"),
            0x08 => try buf.appendSlice(allocator, "\\b"),
            0x0c => try buf.appendSlice(allocator, "\\f"),
            else => {
                if (c < 0x20) {
                    try appendFmt(allocator, buf, "\\u{x:0>4}", .{c});
                } else {
                    try buf.append(allocator, c);
                }
            },
        }
    }
    try buf.append(allocator, '"');
}

pub fn formatMarkdownReport(
    allocator: std.mem.Allocator,
    report: *const SuiteReport,
    fixtures: []const FixtureMetric,
    benchmarks: []const BenchmarkResult,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    try out.appendSlice(allocator, "# zig-browser-wpt-v2 Authored-Case Scorecard\n\n");
    const head = report.headline();
    try appendFmt(allocator, &out, "- **Authored cases passed:** {d} of {d}\n", .{ head.authored_passed, head.authored_total });
    try appendFmt(allocator, &out, "- **Upstream files executed:** {d}\n", .{head.upstream_files_executed});
    try appendFmt(allocator, &out, "- **Chromium comparisons:** {d}\n\n", .{head.chromium_comparisons});
    for (refs.UpstreamRepo.all) |repo| {
        try appendFmt(allocator, &out, "- **{s} revision for `related_upstream` pointers:** `{s}`\n", .{ repo.label(), repo.pin() });
    }
    try appendFmt(allocator, &out, "- **Schema Version:** `{d}`\n", .{scorecard_schema_version});
    try appendFmt(allocator, &out, "- **Scorecard Digest:** `0x{x:0>16}`\n\n", .{report.scorecardDigest()});

    const authored = report.authoredTables();
    try out.appendSlice(allocator, "## Authored Case Results\n\n");
    try out.appendSlice(allocator, "| Subsystem | Pass | XFail | Fail | XPass | Total | Pass % |\n");
    try out.appendSlice(allocator, "| --- | ---: | ---: | ---: | ---: | ---: | ---: |\n");

    for (Subsystem.all, 0..) |sub, i| {
        const s = authored.by_subsystem[i];
        try appendFmt(allocator, &out, "| {s} | {d} | {d} | {d} | {d} | {d} | {d:.1}% |\n", .{
            sub.label(),
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
            s.passPercent(),
        });
    }
    try appendFmt(allocator, &out, "| **Total** | **{d}** | **{d}** | **{d}** | **{d}** | **{d}** | **{d:.1}%** |\n\n", .{
        authored.totals.pass,
        authored.totals.xfail,
        authored.totals.fail,
        authored.totals.xpass,
        authored.totals.total(),
        authored.totals.passPercent(),
    });

    try out.appendSlice(allocator, "## Authored Cases by Style\n\n");
    try out.appendSlice(allocator, "| Style | Pass | XFail | Fail | XPass | Total | Pass % |\n");
    try out.appendSlice(allocator, "| --- | ---: | ---: | ---: | ---: | ---: | ---: |\n");
    for (CaseStyle.all, 0..) |style, i| {
        const s = authored.by_style[i];
        try appendFmt(allocator, &out, "| {s} | {d} | {d} | {d} | {d} | {d} | {d:.1}% |\n", .{
            style.label(),
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
            s.passPercent(),
        });
    }
    try out.append(allocator, '\n');

    if (report.totals.xfail > 0) {
        try out.appendSlice(allocator, "## Documented Spec Gaps (XFail)\n\n");
        for (report.results.items) |r| {
            if (r.outcome == .xfail) {
                try appendFmt(allocator, &out, "- `{s}` ({s}): {s} — {s}\n", .{
                    r.id,
                    r.subsystem.label(),
                    r.name,
                    r.detail orelse "spec gap",
                });
            }
        }
        try out.append(allocator, '\n');
    }

    if (report.hasUnexpectedFailures()) {
        try out.appendSlice(allocator, "## Unexpected Failures / XPass\n\n");
        for (report.results.items) |r| {
            if (r.outcome == .fail or r.outcome == .xpass) {
                try appendFmt(allocator, &out, "- [{s}] `{s}`: {s} ({s})\n", .{
                    r.outcome.label(),
                    r.id,
                    r.name,
                    r.detail orelse "none",
                });
            }
        }
        try out.append(allocator, '\n');
    }

    if (fixtures.len > 0) {
        try out.appendSlice(allocator, "## Multi-Component Web Fixtures\n\n");
        try out.appendSlice(allocator, "| Fixture | Viewport | Layout Nodes | Display Cmds | PNG Bytes | FNV-1a Hash | Deterministic |\n");
        try out.appendSlice(allocator, "| --- | --- | ---: | ---: | ---: | --- | --- |\n");
        for (fixtures) |f| {
            try appendFmt(allocator, &out, "| {s} | {d}x{d} | {d} | {d} | {d} | `0x{x:0>16}` | {s} |\n", .{
                f.name,
                f.viewport_w,
                f.viewport_h,
                f.layout_nodes,
                f.display_commands,
                f.png_bytes,
                f.png_hash,
                if (f.deterministic) "YES" else "NO",
            });
        }
        try out.append(allocator, '\n');
    }

    if (benchmarks.len > 0) {
        try out.appendSlice(allocator, "## Micro-Benchmarks\n\n");
        try out.appendSlice(allocator, "| Benchmark | Iterations | Elapsed (ms) | ns/op | ops/sec |\n");
        try out.appendSlice(allocator, "| --- | ---: | ---: | ---: | ---: |\n");
        for (benchmarks) |b| {
            const elapsed_ms = @as(f64, @floatFromInt(b.elapsed_ns)) / 1_000_000.0;
            try appendFmt(allocator, &out, "| {s} | {d} | {d:.2} | {d} | {d:.1} |\n", .{
                b.name,
                b.iterations,
                elapsed_ms,
                b.nsPerOp(),
                b.opsPerSec(),
            });
        }
        try out.append(allocator, '\n');
    }

    return try out.toOwnedSlice(allocator);
}

/// Everything up to and including the `cases` rows, leaving that array open for the caller to close.
pub fn appendJsonBody(
    allocator: std.mem.Allocator,
    out: *std.ArrayListUnmanaged(u8),
    report: *const SuiteReport,
) !void {
    const head = report.headline();
    try appendFmt(allocator, out, "{{\n  \"schema_version\": {d},\n  \"headline\": ", .{scorecard_schema_version});
    try appendFmt(
        allocator,
        out,
        "{{\"authored_passed\":{d},\"authored_total\":{d},\"upstream_files_executed\":{d},\"chromium_comparisons\":{d}}}",
        .{ head.authored_passed, head.authored_total, head.upstream_files_executed, head.chromium_comparisons },
    );
    try out.appendSlice(allocator, ",\n  \"related_upstream_pins\": {");
    for (refs.UpstreamRepo.all, 0..) |repo, i| {
        if (i > 0) try out.append(allocator, ',');
        try appendJsonStr(allocator, out, repo.key());
        try out.append(allocator, ':');
        try appendJsonStr(allocator, out, repo.pin());
    }
    try out.append(allocator, '}');
    try appendFmt(allocator, out, ",\n  \"scorecard_digest\": \"0x{x:0>16}\",\n  \"totals\": {{", .{
        report.scorecardDigest(),
    });
    try appendFmt(allocator, out, "\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d},\"pass_pct\":{d:.2}", .{
        report.totals.pass,
        report.totals.xfail,
        report.totals.fail,
        report.totals.xpass,
        report.totals.total(),
        report.totals.passPercent(),
    });
    try out.appendSlice(allocator, "},\n  \"styles\": {\n");
    for (CaseStyle.all, 0..) |style, i| {
        const s = report.by_style[i];
        try out.appendSlice(allocator, "    ");
        try appendJsonStr(allocator, out, style.key());
        try appendFmt(allocator, out, ": {{\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d},\"pass_pct\":{d:.2}}}", .{
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
            s.passPercent(),
        });
        if (i + 1 < CaseStyle.count) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }
    try out.appendSlice(allocator, "  },\n  \"subsystems\": {\n");

    for (Subsystem.all, 0..) |sub, i| {
        const s = report.by_subsystem[i];
        try out.appendSlice(allocator, "    ");
        try appendJsonStr(allocator, out, sub.key());
        try appendFmt(allocator, out, ": {{\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d},\"pass_pct\":{d:.2}}}", .{
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
            s.passPercent(),
        });
        if (i + 1 < Subsystem.count) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }

    try out.appendSlice(allocator, "  },\n  \"cases\": [\n");
    for (report.results.items, 0..) |r, i| {
        try out.appendSlice(allocator, "    {\"id\":");
        try appendJsonStr(allocator, out, r.id);
        try out.appendSlice(allocator, ",\"class\":");
        try appendJsonStr(allocator, out, r.class.key());
        if (r.related_upstream) |m| {
            try out.appendSlice(allocator, ",\"related_upstream\":{\"repo\":");
            try appendJsonStr(allocator, out, m.repo.key());
            try out.appendSlice(allocator, ",\"path\":");
            try appendJsonStr(allocator, out, m.path);
            try out.appendSlice(allocator, ",\"blob\":");
            try appendJsonStr(allocator, out, m.blob);
            try out.append(allocator, '}');
        }
        try out.appendSlice(allocator, ",\"style\":");
        try appendJsonStr(allocator, out, r.style.key());
        try out.appendSlice(allocator, ",\"subsystem\":");
        try appendJsonStr(allocator, out, r.subsystem.key());
        try out.appendSlice(allocator, ",\"outcome\":");
        try appendJsonStr(allocator, out, r.outcome.label());
        try out.appendSlice(allocator, ",\"name\":");
        try appendJsonStr(allocator, out, r.name);
        if (r.detail) |d| {
            try out.appendSlice(allocator, ",\"detail\":");
            try appendJsonStr(allocator, out, d);
        }
        try out.append(allocator, '}');
        if (i + 1 < report.results.items.len) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }
}

pub fn formatJsonReport(
    allocator: std.mem.Allocator,
    report: *const SuiteReport,
    fixtures: []const FixtureMetric,
    benchmarks: []const BenchmarkResult,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    try appendJsonBody(allocator, &out, report);
    try out.appendSlice(allocator, "  ],\n  \"fixtures\": [\n");
    for (fixtures, 0..) |f, i| {
        try out.appendSlice(allocator, "    {\"name\":");
        try appendJsonStr(allocator, &out, f.name);
        try appendFmt(allocator, &out, ",\"viewport_w\":{d},\"viewport_h\":{d},\"layout_nodes\":{d},\"display_commands\":{d},\"png_bytes\":{d},\"png_hash\":\"0x{x:0>16}\",\"deterministic\":{s}}}", .{
            f.viewport_w,
            f.viewport_h,
            f.layout_nodes,
            f.display_commands,
            f.png_bytes,
            f.png_hash,
            if (f.deterministic) "true" else "false",
        });
        if (i + 1 < fixtures.len) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }

    try out.appendSlice(allocator, "  ],\n  \"benchmarks\": [\n");
    for (benchmarks, 0..) |b, i| {
        try out.appendSlice(allocator, "    {\"name\":");
        try appendJsonStr(allocator, &out, b.name);
        try appendFmt(allocator, &out, ",\"iterations\":{d},\"elapsed_ns\":{d},\"ns_per_op\":{d},\"ops_per_sec\":{d:.2}}}", .{
            b.iterations,
            b.elapsed_ns,
            b.nsPerOp(),
            b.opsPerSec(),
        });
        if (i + 1 < benchmarks.len) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }
    try out.appendSlice(allocator, "  ]\n}\n");

    return try out.toOwnedSlice(allocator);
}

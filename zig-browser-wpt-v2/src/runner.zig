//! Structured conformance runner, scorecard aggregation, and Markdown/JSON report formatters.

const std = @import("std");

pub const Subsystem = enum(u8) {
    html5,
    css,
    layout,
    svg_render,
    js_engine,
    dom_runtime,
    storage_security,
    devtools,
    fixtures,

    pub const all = [_]Subsystem{ .html5, .css, .layout, .svg_render, .js_engine, .dom_runtime, .storage_security, .devtools, .fixtures };
    pub const count: usize = all.len;

    pub fn label(self: Subsystem) []const u8 {
        return switch (self) {
            .html5 => "HTML5 Parsing",
            .css => "CSS Cascade & Selectors",
            .layout => "Layout Geometry",
            .svg_render => "SVG & Render Pixels",
            .js_engine => "JS Engine (Test262)",
            .dom_runtime => "DOM Runtime & Forms",
            .storage_security => "Storage & Security",
            .devtools => "DevTools Protocol (CDP)",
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
            .fixtures => "fixtures",
        };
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
};

pub const TestFn = *const fn (std.mem.Allocator) anyerror!void;

pub const TestCase = struct {
    subsystem: Subsystem,
    id: []const u8,
    name: []const u8,
    expected_xfail: bool = false,
    xfail_reason: ?[]const u8 = null,
    run_fn: TestFn,
};

pub const CaseResult = struct {
    subsystem: Subsystem,
    id: []const u8,
    name: []const u8,
    outcome: Outcome,
    detail: ?[]const u8 = null,
};

pub const SubsystemStats = struct {
    pass: u32 = 0,
    xfail: u32 = 0,
    fail: u32 = 0,
    xpass: u32 = 0,

    pub fn total(self: SubsystemStats) u32 {
        return self.pass + self.xfail + self.fail + self.xpass;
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

pub const SuiteReport = struct {
    allocator: std.mem.Allocator,
    results: std.ArrayListUnmanaged(CaseResult) = .empty,
    by_subsystem: [Subsystem.count]SubsystemStats = @splat(.{}),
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
        const idx = @backingInt(res.subsystem);
        switch (res.outcome) {
            .pass => {
                self.by_subsystem[idx].pass += 1;
                self.totals.pass += 1;
            },
            .xfail => {
                self.by_subsystem[idx].xfail += 1;
                self.totals.xfail += 1;
            },
            .fail => {
                self.by_subsystem[idx].fail += 1;
                self.totals.fail += 1;
            },
            .xpass => {
                self.by_subsystem[idx].xpass += 1;
                self.totals.xpass += 1;
            },
        }
    }

    pub fn hasUnexpectedFailures(self: *const SuiteReport) bool {
        return self.totals.fail > 0 or self.totals.xpass > 0;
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
                    .name = tc.name,
                    .outcome = .xpass,
                    .detail = tc.xfail_reason,
                });
            } else {
                try report.record(.{
                    .subsystem = tc.subsystem,
                    .id = tc.id,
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
                    .name = tc.name,
                    .outcome = .xfail,
                    .detail = tc.xfail_reason orelse @errorName(err),
                });
            } else {
                try report.record(.{
                    .subsystem = tc.subsystem,
                    .id = tc.id,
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

pub fn fnv1a64(bytes: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

fn appendFmt(allocator: std.mem.Allocator, buf: *std.ArrayListUnmanaged(u8), comptime fmt: []const u8, args: anytype) !void {
    const tmp = try std.fmt.allocPrint(allocator, fmt, args);
    defer allocator.free(tmp);
    try buf.appendSlice(allocator, tmp);
}

fn appendJsonStr(allocator: std.mem.Allocator, buf: *std.ArrayListUnmanaged(u8), s: []const u8) !void {
    try buf.append(allocator, '"');
    for (s) |c| {
        switch (c) {
            '"' => try buf.appendSlice(allocator, "\\\""),
            '\\' => try buf.appendSlice(allocator, "\\\\"),
            '\n' => try buf.appendSlice(allocator, "\\n"),
            '\r' => try buf.appendSlice(allocator, "\\r"),
            '\t' => try buf.appendSlice(allocator, "\\t"),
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

    try out.appendSlice(allocator, "# zig-browser-wpt-v2 Conformance & Benchmark Scorecard\n\n");
    try out.appendSlice(allocator, "## Conformance Summary\n\n");
    try out.appendSlice(allocator, "| Subsystem | Pass | XFail | Fail | XPass | Total |\n");
    try out.appendSlice(allocator, "| --- | ---: | ---: | ---: | ---: | ---: |\n");

    for (Subsystem.all, 0..) |sub, i| {
        const s = report.by_subsystem[i];
        try appendFmt(allocator, &out, "| {s} | {d} | {d} | {d} | {d} | {d} |\n", .{
            sub.label(),
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
        });
    }
    try appendFmt(allocator, &out, "| **Total** | **{d}** | **{d}** | **{d}** | **{d}** | **{d}** |\n\n", .{
        report.totals.pass,
        report.totals.xfail,
        report.totals.fail,
        report.totals.xpass,
        report.totals.total(),
    });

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

pub fn formatJsonReport(
    allocator: std.mem.Allocator,
    report: *const SuiteReport,
    fixtures: []const FixtureMetric,
    benchmarks: []const BenchmarkResult,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    try out.appendSlice(allocator, "{\n  \"totals\": {");
    try appendFmt(allocator, &out, "\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d}", .{
        report.totals.pass,
        report.totals.xfail,
        report.totals.fail,
        report.totals.xpass,
        report.totals.total(),
    });
    try out.appendSlice(allocator, "},\n  \"subsystems\": {\n");

    for (Subsystem.all, 0..) |sub, i| {
        const s = report.by_subsystem[i];
        try out.appendSlice(allocator, "    ");
        try appendJsonStr(allocator, &out, sub.key());
        try appendFmt(allocator, &out, ": {{\"pass\":{d},\"xfail\":{d},\"fail\":{d},\"xpass\":{d},\"total\":{d}}}", .{
            s.pass,
            s.xfail,
            s.fail,
            s.xpass,
            s.total(),
        });
        if (i + 1 < Subsystem.count) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }

    try out.appendSlice(allocator, "  },\n  \"cases\": [\n");
    for (report.results.items, 0..) |r, i| {
        try out.appendSlice(allocator, "    {\"id\":");
        try appendJsonStr(allocator, &out, r.id);
        try out.appendSlice(allocator, ",\"subsystem\":");
        try appendJsonStr(allocator, &out, r.subsystem.key());
        try out.appendSlice(allocator, ",\"outcome\":");
        try appendJsonStr(allocator, &out, r.outcome.label());
        try out.appendSlice(allocator, ",\"name\":");
        try appendJsonStr(allocator, &out, r.name);
        if (r.detail) |d| {
            try out.appendSlice(allocator, ",\"detail\":");
            try appendJsonStr(allocator, &out, d);
        }
        try out.append(allocator, '}');
        if (i + 1 < report.results.items.len) try out.append(allocator, ',');
        try out.append(allocator, '\n');
    }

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

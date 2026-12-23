//! Reads the zig-browser-wpt-v2 scorecard (schema 4). Totals, tables and the
//! digest are worked out again from its cases.

const std = @import("std");
const board = @import("board.zig");
const input = @import("input.zig");

const Context = input.Context;
const Error = input.Error;
const Shown = input.Shown;

pub const schema_version = 4;
pub const max_bytes = 2 << 20;

pub const wpt_pin = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32";
pub const test262_pin = "169bb1606b2fa39589677883e833eb5ebf210cd9";

const Outcome = enum { PASS, XFAIL, FAIL, XPASS };

pub const Related = struct {
    repo: enum { wpt, test262 },
    path: []const u8,
    blob: []const u8,
};

pub const Case = struct {
    id: []const u8,
    class: enum { authored, upstream_executed, chromium_compared },
    /// A pointer for readers. The file it names was not run.
    related_upstream: ?Related = null,
    style: []const u8,
    subsystem: []const u8,
    outcome: Outcome,
    name: []const u8,
    detail: []const u8 = "",
};

const Tally = struct {
    pass: u64 = 0,
    xfail: u64 = 0,
    fail: u64 = 0,
    xpass: u64 = 0,
    total: u64 = 0,
    pass_pct: f64 = 0,

    fn add(self: *Tally, outcome: Outcome) void {
        switch (outcome) {
            .PASS => self.pass += 1,
            .XFAIL => self.xfail += 1,
            .FAIL => self.fail += 1,
            .XPASS => self.xpass += 1,
        }
        self.total += 1;
        self.pass_pct = @as(f64, @floatFromInt(self.pass)) * 100 / @as(f64, @floatFromInt(self.total));
    }

    /// The writer prints the percentage with two decimals.
    fn matches(claim: Tally, count: Tally) bool {
        return claim.pass == count.pass and claim.xfail == count.xfail and claim.fail == count.fail and
            claim.xpass == count.xpass and claim.total == count.total and
            @abs(claim.pass_pct - count.pass_pct) < 0.0051;
    }
};

const Tallies = std.array_hash_map.String(Tally);

const Document = struct {
    schema_version: u32,
    headline: struct {
        authored_passed: u64,
        authored_total: u64,
        upstream_files_executed: u64,
        chromium_comparisons: u64,
    },
    related_upstream_pins: struct { wpt: []const u8, test262: []const u8 },
    scorecard_digest: []const u8,
    totals: Tally,
    styles: std.json.ArrayHashMap(Tally),
    subsystems: std.json.ArrayHashMap(Tally),
    cases: []const std.json.Value,
    /// Without one, nothing says what the cases were held against.
    gate: ?Gate = null,
    synthetic: bool = false,
};

const Finding = struct {
    kind: enum { REGRESSION, UNEXPECTED_FAILURE, UNEXPECTED_XPASS, MISSING_CASE, DUPLICATE_ID, INVALID_METADATA, NEW_CASE },
    id: []const u8,
    detail: []const u8,
};

const Gate = struct {
    passed: bool,
    regressions: u64,
    unexpected_failures: u64,
    unexpected_xpasses: u64,
    missing_cases: u64,
    duplicate_ids: u64,
    invalid_metadata: u64,
    new_cases: u64,
    findings: []const Finding,

    /// The counters against the findings, both against the cases, and the
    /// verdict against all of them.
    fn check(self: Gate, ctx: *Context, totals: Tally, cases: std.array_hash_map.String(Outcome)) Error!void {
        var counts: std.enums.EnumArray(@FieldType(Finding, "kind"), u64) = .initFill(0);
        for (self.findings) |finding| counts.getPtr(finding.kind).* += 1;
        inline for (.{
            .{ "regressions", .REGRESSION },
            .{ "unexpected_failures", .UNEXPECTED_FAILURE },
            .{ "unexpected_xpasses", .UNEXPECTED_XPASS },
            .{ "missing_cases", .MISSING_CASE },
            .{ "duplicate_ids", .DUPLICATE_ID },
            .{ "invalid_metadata", .INVALID_METADATA },
            .{ "new_cases", .NEW_CASE },
        }) |pair| {
            const claim = @field(self, pair[0]);
            // Only the writer knows whether it was told to block on new cases.
            const blocks = pair[1] != .NEW_CASE;
            if (self.passed and blocks and claim > 0) return ctx.refuse("its gate claims to pass with {d} " ++ pair[0], .{claim});
            if (claim != counts.get(pair[1])) return ctx.refuse("its gate counts {d} " ++ pair[0] ++ " but lists {d}", .{ claim, counts.get(pair[1]) });
        }
        var new: std.array_hash_map.String(void) = .empty;
        for (self.findings) |finding| {
            if (finding.kind != .NEW_CASE) continue;
            const id: Shown = .{ .text = finding.id };
            const outcome = cases.get(finding.id) orelse return ctx.refuse("its gate calls \"{f}\" a new case, but there is no such case", .{id});
            // The writer files a new case that does neither under another kind.
            if (outcome != .PASS and outcome != .XFAIL) return ctx.refuse("its gate calls \"{f}\" only new, but it is {t}", .{ id, outcome });
            if ((try new.getOrPut(ctx.arena, finding.id)).found_existing) return ctx.refuse("its gate counts the new case \"{f}\" twice", .{id});
        }
        if (self.regressions + self.unexpected_failures < totals.fail or self.unexpected_xpasses < totals.xpass) {
            return ctx.refuse("its gate leaves out a case that is FAIL or XPASS", .{});
        }
        if (!self.passed and self.findings.len == 0) return ctx.refuse("its gate fails without a finding", .{});
    }
};

pub const Scorecard = struct {
    source: board.WptSource,
    cases: []const Case,
};

pub fn read(ctx: *Context, bytes: []const u8) Error!Scorecard {
    const object = try ctx.parse(bytes, max_bytes);
    const version = object.get("schema_version") orelse return ctx.refuse("no \"schema_version\"", .{});
    if (version != .integer or version.integer != schema_version) {
        return ctx.refuse("unknown schema version, expected {d}", .{schema_version});
    }
    const doc = try ctx.typed(Document, .{ .object = object }, "scorecard", .ignore_unknown);
    try ctx.requireMeasured(doc.synthetic);
    if (!std.mem.eql(u8, doc.related_upstream_pins.wpt, wpt_pin) or !std.mem.eql(u8, doc.related_upstream_pins.test262, test262_pin)) {
        return ctx.refuse("other upstream revisions than the pinned ones", .{});
    }
    if (doc.cases.len == 0) return ctx.refuse("has no cases", .{});

    const cases = try ctx.arena.alloc(Case, doc.cases.len);
    var seen: std.array_hash_map.String(Outcome) = .empty;
    var totals: Tally = .{};
    var styles: Tallies = .empty;
    var subsystems: Tallies = .empty;
    for (cases, doc.cases, 1..) |*case, value, number| {
        case.* = try ctx.typed(Case, value, try std.fmt.allocPrint(ctx.arena, "case {d}", .{number}), .refuse_unknown);
        try ctx.requireName("case id", case.id);
        try ctx.requireName("style", case.style);
        try ctx.requireName("subsystem", case.subsystem);
        // The other classes claim an upstream file or a Chrome run, but the
        // schema records neither which file nor which Chrome.
        if (case.class != .authored) {
            return ctx.refuse("{s} is \"{t}\", for which this schema carries no evidence", .{ case.id, case.class });
        }
        const entry = try seen.getOrPut(ctx.arena, case.id);
        if (entry.found_existing) return ctx.refuse("duplicate case {s}", .{case.id});
        entry.value_ptr.* = case.outcome;
        totals.add(case.outcome);
        (try styles.getOrPutValue(ctx.arena, case.style, .{})).value_ptr.add(case.outcome);
        (try subsystems.getOrPutValue(ctx.arena, case.subsystem, .{})).value_ptr.add(case.outcome);
    }

    if (!doc.totals.matches(totals)) return ctx.refuse("\"totals\" does not match the cases", .{});
    if (doc.headline.authored_passed != totals.pass or doc.headline.authored_total != totals.total or
        doc.headline.upstream_files_executed != 0 or doc.headline.chromium_comparisons != 0)
    {
        return ctx.refuse("\"headline\" does not match the cases", .{});
    }
    try checkTable(ctx, "styles", doc.styles.map, styles);
    try checkTable(ctx, "subsystems", doc.subsystems.map, subsystems);
    const counted = try std.fmt.allocPrint(ctx.arena, "0x{x:0>16}", .{digest(cases)});
    if (!std.mem.eql(u8, doc.scorecard_digest, counted)) {
        return ctx.refuse("scorecard_digest is \"{f}\" but the cases give {s}", .{ Shown{ .text = doc.scorecard_digest }, counted });
    }
    const gate = doc.gate orelse return ctx.refuse("has no gate, so nothing says whether its cases are the expected ones", .{});
    try gate.check(ctx, totals, seen);
    var unread: std.ArrayList([]const u8) = .empty;
    try ctx.addUnread(&unread, "", .{ .object = object }, Document);

    return .{
        .cases = cases,
        .source = .{
            .file_sha256 = try input.sha256(ctx.arena, bytes),
            .schema_version = doc.schema_version,
            .scorecard_digest = counted,
            .cases = cases.len,
            .gate_passed = gate.passed,
            .new_cases = gate.new_cases,
            .unread_members = input.sorted(unread.items),
        },
    };
}

fn checkTable(ctx: *Context, name: []const u8, claimed: Tallies, counted: Tallies) Error!void {
    for (counted.keys()) |key| {
        if (!claimed.contains(key)) return ctx.refuse("\"{s}\" leaves out \"{s}\"", .{ name, key });
    }
    for (claimed.keys(), claimed.values()) |key, claim| {
        if (!claim.matches(counted.get(key) orelse .{})) {
            return ctx.refuse("\"{s}\" does not match the cases for \"{f}\"", .{ name, Shown{ .text = key } });
        }
    }
}

/// Same fields and separators as `SuiteReport.scorecardDigest` in zig-browser-wpt-v2.
pub fn digest(cases: []const Case) u64 {
    var h: std.hash.Fnv1a_64 = .init();
    h.update("v4\x00" ++ wpt_pin ++ "\x1f" ++ test262_pin ++ "\x1f");
    for (cases) |case| {
        h.update(case.id);
        h.update("\x1f");
        h.update(@tagName(case.class));
        h.update("\x1f");
        if (case.related_upstream) |related| {
            h.update(@tagName(related.repo));
            h.update("/");
            h.update(related.path);
            h.update("@");
            h.update(related.blob);
        }
        h.update("\x1f");
        h.update(case.style);
        h.update("\x1f");
        h.update(case.subsystem);
        h.update("\x1f");
        h.update(@tagName(case.outcome));
        h.update("\n");
    }
    return h.final();
}

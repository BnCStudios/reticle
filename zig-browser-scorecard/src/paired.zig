//! Reads one zig-browser-paired-v1 report. Everything the report says about
//! itself is worked out again from its rows.

const std = @import("std");
const board = @import("board.zig");
const input = @import("input.zig");
const runner = @import("paired_v1");

const Context = input.Context;
const Error = input.Error;
const Shown = input.Shown;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub const format_name = "zig-browser-paired-v1";
pub const max_bytes = 16 << 20;

pub const chrome_product = "HeadlessChrome/158.0.8127.107";
pub const chrome_sha256 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614";
/// A wider tolerance would make `equal` mean something else.
pub const box_tolerance_px: f64 = 1.0 / 64.0;

pub const Status = enum { equal, different, input_independent, unsupported, @"error" };

/// Also holds the rows of the other comparisons, whose first side is then
/// `chrome` here and whose second is `zig`.
pub const Row = struct {
    page: []const u8,
    slice: []const u8,
    status: Status,
    detail: []const u8 = "",
    chrome_evidence_sha256: ?[]const u8,
    zig_evidence_sha256: ?[]const u8,
    /// The same slice of an interaction page that was sent no input.
    chrome_control_sha256: ?[]const u8,
    zig_control_sha256: ?[]const u8,
    timing: std.json.Value,

    fn same(a: Row, b: Row) bool {
        return a.status == b.status and std.mem.eql(u8, a.detail, b.detail) and
            sameText(a.chrome_evidence_sha256, b.chrome_evidence_sha256) and
            sameText(a.zig_evidence_sha256, b.zig_evidence_sha256) and
            sameText(a.chrome_control_sha256, b.chrome_control_sha256) and
            sameText(a.zig_control_sha256, b.zig_control_sha256);
    }
};

pub const Counts = struct {
    equal: u64 = 0,
    different: u64 = 0,
    input_independent: u64 = 0,
    unsupported: u64 = 0,
    @"error": u64 = 0,
    /// Slices for which both browsers gave complete evidence.
    paired: u64 = 0,

    pub fn add(self: *Counts, status: Status) void {
        switch (status) {
            inline else => |s| @field(self, @tagName(s)) += 1,
        }
        if (status == .equal or status == .different) self.paired += 1;
    }
};

const Executable = struct {
    product: []const u8,
    sha256: []const u8,
    optimize: ?[]const u8 = null,
    // Members with a `Value` are known but not used, here and below.
    flags: std.json.Value = .null,
};

const Machine = struct {
    host: []const u8,
    os: []const u8,
    arch: []const u8,
    cpu: []const u8,
    logical_cpus: std.json.Value = .null,
    load_before: std.json.Value = .null,
    load_after: std.json.Value = .null,
};

const Timing = struct { diagnostic: std.json.Value, chrome_ns: std.json.Value, zig_ns: std.json.Value };

const Document = struct {
    format: []const u8,
    complete: bool,
    failure: ?[]const u8,
    correctness_sha256: ?[]const u8,
    chrome_evidence_sha256: []const u8,
    zig_evidence_sha256: []const u8,
    altered_zig_page: ?[]const u8,
    chrome_problem: ?[]const u8,
    zig_problem: ?[]const u8,
    chrome: Executable,
    zig: Executable,
    machine: Machine,
    viewport: [2]u32,
    box_tolerance_px: f64,
    summary: std.json.ArrayHashMap(Counts),
    slices: []const std.json.Value,
    human_agent: ?std.json.Value = null,
    chrome_styled: ?std.json.Value = null,
    synthetic: bool = false,
};

const Comparison = struct {
    compares: std.json.Value,
    sides: [2][]const u8,
    /// The program behind the second side, when it is not the report's engine.
    styled: ?Executable = null,
    failure: ?[]const u8,
    correctness_sha256: ?[]const u8,
    summary: Counts,
    left_out: []const board.ComparisonSource.LeftOut,
    rows: []const std.json.Value,
};

/// The three tables a report can hold.
pub const Member = enum {
    slices,
    human_agent,
    chrome_styled,

    fn class(self: Member) board.Class {
        return if (self == .human_agent) .same_engine_human_agent else .same_machine_chrome;
    }

    fn sides(self: Member) [2][]const u8 {
        return switch (self) {
            .slices => .{ "chrome", "zig" },
            .human_agent => .{ "human", "agent" },
            .chrome_styled => .{ "chrome", "styled" },
        };
    }

    /// Every page and slice the runner visits for it, in this source tree.
    pub fn plan(self: Member, arena: std.mem.Allocator) ![]const [2][]const u8 {
        var out: std.ArrayList([2][]const u8) = .empty;
        if (self != .human_agent) for (&runner.pages.all) |*page| for (runner.judge.static_slices) |slice| {
            try out.append(arena, .{ page.id, @tagName(slice) });
        };
        if (self != .chrome_styled) for (&runner.interactions.all) |*item| {
            if (self == .human_agent and item.agent == null) continue;
            for (item.slices()) |slice| try out.append(arena, .{ item.id, @tagName(slice) });
        };
        return out.items;
    }
};

pub const Key = struct {
    class: board.Class,
    /// Reports for different engines have different rows for the same page.
    engine: []const u8,
    page: []const u8,
    slice: []const u8,

    const HashContext = struct {
        pub fn hash(_: HashContext, key: Key) u32 {
            var h: std.hash.Wyhash = .init(key.page.len);
            h.update(@tagName(key.class));
            h.update(key.engine);
            h.update(key.page);
            h.update(key.slice);
            return @truncate(h.final());
        }
        pub fn eql(_: HashContext, a: Key, b: Key, _: usize) bool {
            return a.class == b.class and std.mem.eql(u8, a.engine, b.engine) and std.mem.eql(u8, a.page, b.page) and
                std.mem.eql(u8, a.slice, b.slice);
        }
    };
};

pub const Rows = std.array_hash_map.Custom(Key, Row, Key.HashContext, true);

pub const Table = struct {
    member: Member,
    engine: []const u8,
    engine_sha256: []const u8,
    correctness_sha256: []const u8,
    rows: Rows,

    pub fn class(self: Table) board.Class {
        return self.member.class();
    }
};

pub const Report = struct {
    source: board.PairedSource,
    tables: []const Table,
};

pub fn read(ctx: *Context, bytes: []const u8) Error!Report {
    const object = try ctx.parse(bytes, max_bytes);
    const format = object.get("format") orelse return ctx.refuse("no \"format\"", .{});
    if (format != .string) return ctx.refuse("\"format\" is not text", .{});
    if (!std.mem.eql(u8, format.string, format_name)) {
        return ctx.refuse("unknown format \"{f}\", expected {s}", .{ Shown{ .text = format.string }, format_name });
    }
    if (!object.contains("complete")) return ctx.refuse("does not say whether the run was complete", .{});
    const doc = try ctx.typed(Document, .{ .object = object }, "report", .ignore_unknown);
    try ctx.requireMeasured(doc.synthetic);

    if (doc.chrome_problem orelse doc.zig_problem) |why| {
        return ctx.refuse("incomplete run: {f}", .{Shown{ .text = why }});
    }
    if (!doc.complete) return ctx.refuse("incomplete run: {f}", .{Shown{ .text = doc.failure orelse "no reason given" }});
    if (doc.altered_zig_page) |page| {
        return ctx.refuse("page \"{f}\" was altered for the Zig side, so this is a self-check and not evidence", .{Shown{ .text = page }});
    }
    if (doc.failure) |why| return ctx.refuse("failed run: {f}", .{Shown{ .text = why }});
    if (!std.mem.eql(u8, doc.chrome.product, chrome_product)) {
        return ctx.refuse("Chrome is \"{f}\", not the pinned {s}", .{ Shown{ .text = doc.chrome.product }, chrome_product });
    }
    if (!std.mem.eql(u8, doc.chrome.sha256, chrome_sha256)) {
        return ctx.refuse("the Chrome executable hash is \"{f}\", not the pinned one", .{Shown{ .text = doc.chrome.sha256 }});
    }
    if (doc.box_tolerance_px != box_tolerance_px) return ctx.refuse("box tolerance is {d} px, not {d}", .{ doc.box_tolerance_px, box_tolerance_px });
    try ctx.requireName("Zig product", doc.zig.product);
    try ctx.requireSha256("the Zig executable hash", doc.zig.sha256);

    const rows = try ctx.arena.alloc(Row, doc.slices.len);
    var unread: std.ArrayList([]const u8) = .empty;
    try ctx.addUnread(&unread, "", .{ .object = object }, Document);
    for (rows, doc.slices, 1..) |*row, value, number| {
        // A member this reader does not know could change what the row means,
        // so rows are read strictly.
        row.* = try ctx.typed(Row, value, try std.fmt.allocPrint(ctx.arena, "row {d}", .{number}), .refuse_unknown);
        try checkRow(ctx, .slices, row.*);
        try ctx.addUnread(&unread, "slices[].timing.", row.timing, Timing);
    }
    inline for (.{ "chrome", "zig" }) |side| {
        for (rows) |row| {
            if (@field(row, side ++ "_evidence_sha256") != null) break;
        } else return ctx.refuse("incomplete run: " ++ side ++ " returned no evidence for any page", .{});
        try checkHash(ctx, side ++ "_evidence_sha256", @field(doc, side ++ "_evidence_sha256"), &evidenceHash(rows, side));
    }
    if (!anyPaired(rows)) return ctx.refuse("incomplete run: no page has evidence from both browsers", .{});
    try checkSummary(ctx, doc.summary.map, rows);
    const claimed = doc.correctness_sha256 orelse return ctx.refuse("claims to be complete but has no correctness_sha256", .{});
    try checkHash(ctx, "correctness_sha256", claimed, &correctnessHash(rows));

    var tables: std.ArrayList(Table) = .empty;
    try tables.append(ctx.arena, .{
        .member = .slices,
        .engine = doc.zig.product,
        .engine_sha256 = doc.zig.sha256,
        .correctness_sha256 = claimed,
        .rows = try byKey(ctx, .slices, doc.zig.product, rows),
    });
    var comparisons: std.ArrayList(board.ComparisonSource) = .empty;
    inline for (.{ Member.human_agent, Member.chrome_styled }) |member| {
        if (@field(doc, @tagName(member))) |value| {
            const source, const table = try readComparison(ctx, member, value, doc.zig, &unread);
            try comparisons.append(ctx.arena, source);
            if (member == .human_agent) try requireSameIdle(ctx, tables.items[0], table) else try requireSameChrome(ctx, tables.items[0], table, .one_run);
            // Some rows of a failed comparison could look like results.
            if (source.failure == null) try tables.append(ctx.arena, table);
        }
    }

    return .{
        .tables = tables.items,
        .source = .{
            .file_sha256 = try input.sha256(ctx.arena, bytes),
            .correctness_sha256 = claimed,
            .rows = rows.len,
            .host = doc.machine.host,
            .os = doc.machine.os,
            .arch = doc.machine.arch,
            .cpu = doc.machine.cpu,
            .viewport = doc.viewport,
            .chrome_product = doc.chrome.product,
            .chrome_sha256 = doc.chrome.sha256,
            .zig_product = doc.zig.product,
            .zig_sha256 = doc.zig.sha256,
            .zig_optimize = doc.zig.optimize,
            .comparisons = comparisons.items,
            .unread_members = input.sorted(unread.items),
        },
    };
}

fn byKey(ctx: *Context, member: Member, engine: []const u8, rows: []const Row) Error!Rows {
    var out: Rows = .empty;
    for (rows) |row| {
        const entry = try out.getOrPut(ctx.arena, .{ .class = member.class(), .engine = engine, .page = row.page, .slice = row.slice });
        if (entry.found_existing) return ctx.refuse("duplicate row {s}/{s}", .{ row.page, row.slice });
        entry.value_ptr.* = row;
    }
    return out;
}

/// The table of a comparison that says it failed is held to the same rules, but
/// has no correctness hash.
fn readComparison(ctx: *Context, comptime member: Member, value: std.json.Value, zig: Executable, unread: *std.ArrayList([]const u8)) Error!struct { board.ComparisonSource, Table } {
    const name = @tagName(member);
    const sides = comptime member.sides();
    const doc = try ctx.typed(Comparison, value, name, .ignore_unknown);
    try ctx.addUnread(unread, name ++ ".", value, Comparison);
    if (!std.mem.eql(u8, doc.sides[0], sides[0]) or !std.mem.eql(u8, doc.sides[1], sides[1])) return ctx.refuse(name ++ " has other sides than " ++ sides[0] ++ " and " ++ sides[1], .{});
    for (doc.left_out) |left_out| try ctx.requireName("page name", left_out.page);

    const engine: ?Executable = if (member == .chrome_styled) doc.styled else zig;
    if (engine) |program| {
        try ctx.requireName(name ++ " product", program.product);
        try ctx.requireSha256("the executable hash of " ++ name, program.sha256);
        if (member == .chrome_styled and std.mem.eql(u8, program.product, zig.product)) return ctx.refuse(name ++ " names its program like the engine of the report", .{});
    } else if (doc.failure == null) return ctx.refuse(name ++ " does not name its program", .{});

    const RowJson = struct {
        page: []const u8,
        slice: []const u8,
        status: Status,
        detail: []const u8 = "",
        evidence: [2]?[]const u8,
        control: [2]?[]const u8,
    };
    const rows = try ctx.arena.alloc(Row, doc.rows.len);
    var counts: Counts = .{};
    for (rows, doc.rows, 1..) |*row, item, number| {
        const what = try std.fmt.allocPrint(ctx.arena, name ++ " row {d}", .{number});
        const read_row = try ctx.typed(RowJson, try gatherSides(ctx, item, sides, what), what, .refuse_unknown);
        row.* = .{
            .page = read_row.page,
            .slice = read_row.slice,
            .status = read_row.status,
            .detail = read_row.detail,
            .chrome_evidence_sha256 = read_row.evidence[0],
            .zig_evidence_sha256 = read_row.evidence[1],
            .chrome_control_sha256 = read_row.control[0],
            .zig_control_sha256 = read_row.control[1],
            .timing = .null,
        };
        try checkRow(ctx, member, row.*);
        // Both are the same engine, which visits the page without input once.
        if (member == .human_agent and !sameText(row.chrome_control_sha256, row.zig_control_sha256)) {
            return ctx.refuse("{s}/{s} has other evidence without input for human than for agent", .{ row.page, row.slice });
        }
        for (doc.left_out) |left_out| if (std.mem.eql(u8, left_out.page, row.page)) {
            return ctx.refuse(name ++ " has rows for {s} and also leaves it out", .{row.page});
        };
        if (engine == null and row.zig_evidence_sha256 != null) {
            return ctx.refuse("{s}/{s} has evidence from " ++ sides[1] ++ ", but " ++ name ++ " does not name its program", .{ row.page, row.slice });
        }
        counts.add(row.status);
    }
    if (rows.len == 0) return ctx.refuse(name ++ " has no rows", .{});
    if (doc.failure == null and !anyPaired(rows)) return ctx.refuse(name ++ " claims to be finished but no row has evidence from both sides", .{});
    if (!std.meta.eql(doc.summary, counts)) return ctx.refuse("the summary of " ++ name ++ " does not match its rows", .{});
    if (doc.failure != null) {
        if (doc.correctness_sha256 != null) return ctx.refuse(name ++ " says it failed but has a correctness_sha256", .{});
    } else {
        const claimed = doc.correctness_sha256 orelse return ctx.refuse(name ++ " claims to be finished but has no correctness_sha256", .{});
        try checkHash(ctx, "correctness_sha256 of " ++ name, claimed, &correctnessHash(rows));
    }
    const product = if (engine) |program| program.product else "";
    const sha256 = if (engine) |program| program.sha256 else "";
    return .{ .{
        .member = name,
        .engine = product,
        .engine_sha256 = sha256,
        .correctness_sha256 = doc.correctness_sha256,
        .failure = doc.failure,
        .rows = rows.len,
        .left_out = doc.left_out,
    }, .{
        .member = member,
        .engine = product,
        .engine_sha256 = sha256,
        .correctness_sha256 = doc.correctness_sha256 orelse "",
        .rows = try byKey(ctx, member, product, rows),
    } };
}

/// Replaces `<side>_evidence_sha256` and `<side>_control_sha256` by `evidence`
/// and `control`, first side first.
fn gatherSides(ctx: *Context, item: std.json.Value, comptime sides: [2][]const u8, what: []const u8) Error!std.json.Value {
    if (item != .object) return ctx.refuse("{s} is not an object", .{what});
    var out: std.json.ObjectMap = .empty;
    inline for (.{ "evidence", "control" }) |kind| {
        var pair: std.json.Array = .init(ctx.arena);
        inline for (sides) |side| {
            const key = side ++ "_" ++ kind ++ "_sha256";
            try pair.append(item.object.get(key) orelse return ctx.refuse("{s} has no " ++ key, .{what}));
        }
        try out.put(ctx.arena, kind, .{ .array = pair });
    }
    next: for (item.object.keys(), item.object.values()) |key, value| {
        inline for (.{ "evidence", "control" }) |kind| {
            if (std.mem.eql(u8, key, kind)) return ctx.refuse("{s} has a member \"" ++ kind ++ "\"", .{what});
            inline for (sides) |side| if (std.mem.eql(u8, key, side ++ "_" ++ kind ++ "_sha256")) continue :next;
        }
        try out.put(ctx.arena, key, value);
    }
    return .{ .object = out };
}

/// Without such a row nothing was compared, and the runner calls that a failure.
fn anyPaired(rows: []const Row) bool {
    for (rows) |row| if (row.chrome_evidence_sha256 != null and row.zig_evidence_sha256 != null) return true;
    return false;
}

fn checkRow(ctx: *Context, member: Member, row: Row) Error!void {
    const sides = member.sides();
    try ctx.requireName("page name", row.page);
    try ctx.requireName("slice name", row.slice);
    // `summary` uses this name for the total.
    if (std.mem.eql(u8, row.slice, "all")) return ctx.refuse("a slice may not be called \"all\"", .{});
    for ([_]?[]const u8{ row.chrome_evidence_sha256, row.zig_evidence_sha256, row.chrome_control_sha256, row.zig_control_sha256 }, 0..) |text, i| {
        const what = try std.fmt.allocPrint(ctx.arena, "{s} {s}", .{ sides[i % 2], if (i < 2) "evidence" else "control" });
        if (text) |hash| try ctx.requireSha256(what, hash);
    }
    const with_control = row.chrome_control_sha256 != null and row.zig_control_sha256 != null;
    if ((row.chrome_control_sha256 != null or row.zig_control_sha256 != null) and (member == .chrome_styled or runner.pages.find(row.page) != null)) {
        return ctx.refuse("{s}/{s} has evidence without input, but the page never gets any", .{ row.page, row.slice });
    }
    if (row.status == .unsupported or row.status == .@"error") {
        const a = row.chrome_evidence_sha256 orelse return;
        const b = row.zig_evidence_sha256 orelse return;
        // Styles and boxes can turn out not to be comparable, and equal evidence
        // about input is an error when a visit without input failed. Everything
        // else that both sides answered was judged.
        const comparable = isOneOf(row.slice, &.{ "dom", "pixels", "events", "focus", "form", "url" }) or
            (row.status == .unsupported and std.mem.eql(u8, row.slice, "box"));
        const no_control = row.status == .@"error" and std.mem.eql(u8, a, b) and !with_control and aboutInput(row);
        if (comparable and !no_control) return ctx.refuse("{s}/{s} is \"{t}\" although both sides gave evidence", .{ row.page, row.slice, row.status });
        return;
    }

    const chrome = row.chrome_evidence_sha256 orelse
        return ctx.refuse("{s}/{s} is \"{t}\" without evidence from {s}", .{ row.page, row.slice, row.status, sides[0] });
    const zig = row.zig_evidence_sha256 orelse
        return ctx.refuse("{s}/{s} is \"{t}\" without evidence from {s}", .{ row.page, row.slice, row.status, sides[1] });
    const same = std.mem.eql(u8, chrome, zig);
    // Only `box` has a tolerance. How slices added later are judged is not
    // known here, so nothing is assumed about them.
    const exact = isOneOf(row.slice, &.{ "dom", "style", "pixels", "events", "focus", "form", "url" });
    if ((row.status != .different and !same and exact) or
        (row.status == .different and same and (exact or std.mem.eql(u8, row.slice, "box"))))
    {
        return ctx.refuse("{s}/{s} is \"{t}\" but its evidence hashes say otherwise", .{ row.page, row.slice, row.status });
    }

    // An equal row about input has to differ from the same page without any.
    const input_matters = with_control and !std.mem.eql(u8, chrome, row.chrome_control_sha256.?) and !std.mem.eql(u8, zig, row.zig_control_sha256.?);
    if (row.status == .equal and !input_matters and (with_control or aboutInput(row))) {
        return ctx.refuse("{s}/{s} is \"equal\" but does not show that input changed it", .{ row.page, row.slice });
    }
    if (row.status == .input_independent and (!with_control or input_matters)) {
        return ctx.refuse("{s}/{s} is \"input_independent\" but its hashes do not show that", .{ row.page, row.slice });
    }
}

fn aboutInput(row: Row) bool {
    return isOneOf(row.slice, &.{ "events", "focus", "form", "url" }) or runner.interactions.find(row.page) != null;
}

fn checkSummary(ctx: *Context, claimed: std.array_hash_map.String(Counts), rows: []const Row) Error!void {
    var counted: std.array_hash_map.String(Counts) = .empty;
    try counted.put(ctx.arena, "all", .{});
    for (rows) |row| {
        counted.getPtr("all").?.add(row.status);
        (try counted.getOrPutValue(ctx.arena, row.slice, .{})).value_ptr.add(row.status);
    }
    for (counted.keys()) |name| {
        if (!claimed.contains(name)) return ctx.refuse("the summary leaves out \"{s}\"", .{name});
    }
    for (claimed.keys(), claimed.values()) |name, claim| {
        // The writer also lists slices without any row.
        const count = counted.get(name) orelse Counts{};
        if (!std.meta.eql(claim, count)) return ctx.refuse("the summary for \"{f}\" does not match the rows", .{Shown{ .text = name }});
    }
}

fn checkHash(ctx: *Context, name: []const u8, claimed: []const u8, counted: []const u8) Error!void {
    if (!std.mem.eql(u8, claimed, counted)) {
        return ctx.refuse("{s} is \"{f}\" but the rows give {s}", .{ name, Shown{ .text = claimed }, counted });
    }
}

/// Same fields and framing as `Report.correctnessHash` in zig-browser-paired-v1.
pub fn correctnessHash(rows: []const Row) [64]u8 {
    var h: Sha256 = .init(.{});
    for (rows) |row| {
        hashField(&h, row.page);
        hashField(&h, row.slice);
        hashField(&h, @tagName(row.status));
        hashField(&h, row.detail);
        hashField(&h, row.chrome_evidence_sha256 orelse "none");
        hashField(&h, row.zig_evidence_sha256 orelse "none");
        hashField(&h, row.chrome_control_sha256 orelse "none");
        hashField(&h, row.zig_control_sha256 orelse "none");
    }
    return std.fmt.bytesToHex(h.finalResult(), .lower);
}

pub fn evidenceHash(rows: []const Row, comptime side: []const u8) [64]u8 {
    var h: Sha256 = .init(.{});
    for (rows) |row| {
        hashField(&h, row.page);
        hashField(&h, row.slice);
        hashField(&h, @field(row, side ++ "_evidence_sha256") orelse "none");
    }
    return std.fmt.bytesToHex(h.finalResult(), .lower);
}

fn hashField(h: *Sha256, bytes: []const u8) void {
    var len: [8]u8 = undefined;
    std.mem.writeInt(u64, &len, bytes.len, .little);
    h.update(&len);
    h.update(bytes);
}

/// Refuses two reports that cannot stand on one scoreboard, naming the slices
/// on which they disagree.
pub fn requireCompatible(ctx: *Context, a: Report, b: Report) Error!void {
    if (std.mem.eql(u8, a.source.file_sha256, b.source.file_sha256)) return ctx.refuse("the same report was given twice", .{});
    if (!std.mem.eql(u32, &a.source.viewport, &b.source.viewport)) return ctx.refuse("uses another viewport than an earlier report", .{});
    try requireOneRole(ctx, a, b);
    try requireOneRole(ctx, b, a);
    for (a.tables) |x| for (b.tables) |y| {
        if (x.class() != y.class()) continue;
        if (std.mem.eql(u8, x.engine, y.engine)) try requireSameRun(ctx, x, y) else try requireSameChrome(ctx, x, y, .two_runs);
    };
}

/// A program cannot be the engine of one report and beside the engine in another:
/// each is planned differently, and only one plan can say whether a table is
/// complete. A comparison that failed has no table, but names its program too.
fn requireOneRole(ctx: *Context, a: Report, b: Report) Error!void {
    for (a.source.comparisons) |c| {
        if (std.mem.eql(u8, c.member, @tagName(Member.chrome_styled)) and std.mem.eql(u8, c.engine, b.tables[0].engine)) {
            return ctx.refuse("{s} is the engine of one report and the chrome_styled side of another", .{c.engine});
        }
    }
}

/// Two tables of one engine become one, so they must be of one build and agree.
fn requireSameRun(ctx: *Context, a: Table, b: Table) Error!void {
    if (!std.mem.eql(u8, a.engine_sha256, b.engine_sha256)) {
        return ctx.refuse("is about another build of {s} ({s}) than an earlier report ({s}); one table holds one build", .{
            b.engine, b.engine_sha256[0..12], a.engine_sha256[0..12],
        });
    }
    var shared: usize = 0;
    var disagree: usize = 0;
    var names: std.Io.Writer.Allocating = .init(ctx.arena);
    for (b.rows.keys(), b.rows.values()) |key, row| {
        const other = a.rows.get(key) orelse continue;
        shared += 1;
        if (other.same(row)) continue;
        disagree += 1;
        if (disagree > 20) continue;
        const separator = if (disagree > 1) ", " else "";
        (if (other.status != row.status)
            names.writer.print("{s}{s}/{s} ({t} and {t})", .{ separator, key.page, key.slice, other.status, row.status })
        else
            names.writer.print("{s}{s}/{s} (both {t}, other evidence)", .{ separator, key.page, key.slice, row.status })) catch return error.OutOfMemory;
    }
    if (disagree > 20) names.writer.print(" and {d} more", .{disagree - 20}) catch return error.OutOfMemory;
    if (disagree > 0) return ctx.refuse("disagrees with an earlier report (correctness {s} and {s}) on: {s}", .{
        a.correctness_sha256, b.correctness_sha256, names.written(),
    });
    const same_set = shared == a.rows.count() and shared == b.rows.count();
    if (same_set and !std.mem.eql(u8, a.correctness_sha256, b.correctness_sha256)) {
        return ctx.refuse("has the rows of an earlier report in another order", .{});
    }
}

/// Side by side only means something if Chrome was given the same pages.
/// Without evidence on both sides that stays open, and the board marks the row
/// `ChromeReference.not_established`.
///
/// Tables of one run share one visit by Chrome, so there a gap must be in both.
fn requireSameChrome(ctx: *Context, a: Table, b: Table, from: enum { one_run, two_runs }) Error!void {
    if (a.class() != .same_machine_chrome or b.class() != .same_machine_chrome) return;
    for (b.rows.keys(), b.rows.values()) |key, row| {
        const other = a.rows.get(.{ .class = key.class, .engine = a.engine, .page = key.page, .slice = key.slice }) orelse continue;
        const both = other.chrome_evidence_sha256 != null and row.chrome_evidence_sha256 != null;
        if ((both or from == .one_run) and !sameText(other.chrome_evidence_sha256, row.chrome_evidence_sha256)) {
            return ctx.refuse("Chrome returned other evidence for {s}/{s} than in the report for {s}, so they do not show the same pages", .{
                key.page, key.slice, a.engine,
            });
        }
        const x = other.chrome_control_sha256;
        const y = row.chrome_control_sha256;
        if (x != null and y != null and !sameText(x, y)) {
            return ctx.refuse("Chrome returned other evidence without input for {s}/{s} than in the report for {s}, so they do not show the same pages", .{
                key.page, key.slice, a.engine,
            });
        }
        if (both and (x == null or y == null) and (x != null or y != null or aboutInput(row))) {
            return ctx.refuse("{s}/{s} has no evidence from Chrome without input here or in the report for {s}, so what the input did cannot be compared", .{
                key.page, key.slice, a.engine,
            });
        }
    }
}

/// People and agents are held against the engine's own visits without input.
fn requireSameIdle(ctx: *Context, slices: Table, actors: Table) Error!void {
    for (actors.rows.keys(), actors.rows.values()) |key, row| {
        const other = slices.rows.get(.{ .class = slices.class(), .engine = slices.engine, .page = key.page, .slice = key.slice }) orelse continue;
        if (!sameText(other.zig_control_sha256, row.zig_control_sha256)) {
            return ctx.refuse("human_agent has other evidence without input for {s}/{s} than the comparison with Chrome", .{ key.page, key.slice });
        }
    }
}

fn sameText(a: ?[]const u8, b: ?[]const u8) bool {
    const x = a orelse return b == null;
    return std.mem.eql(u8, x, b orelse return false);
}

fn isOneOf(text: []const u8, names: []const []const u8) bool {
    for (names) |name| if (std.mem.eql(u8, name, text)) return true;
    return false;
}

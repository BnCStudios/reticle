//! Builds one scoreboard from result files. A file that cannot be trusted is
//! refused, and then there is no scoreboard at all.

const std = @import("std");

pub const board = @import("board.zig");
pub const input = @import("input.zig");
pub const paired = @import("paired.zig");
pub const test262 = @import("test262.zig");
pub const wpt = @import("wpt.zig");

/// More reports of one kind than this are refused; every pair is compared.
pub const max_reports = 16;

pub const File = struct { name: []const u8, bytes: []const u8 };

pub const Inputs = struct {
    commit: []const u8,
    paired: []const File = &.{},
    test262: []const File = &.{},
    wpt: ?File = null,
    /// For tests only: accepts files marked as fixtures and marks the board.
    synthetic: bool = false,
};

pub const Refusal = struct { name: []const u8, reason: []const u8 };

pub const Result = union(enum) {
    board: board.Board,
    refused: []const Refusal,
};

/// The commit is used exactly as given. A branch name or a short hash is not
/// enough to find the source again.
pub fn isCommit(text: []const u8) bool {
    if (text.len != 40 and text.len != 64) return false;
    for (text) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

pub fn build(arena: std.mem.Allocator, inputs: Inputs) error{OutOfMemory}!Result {
    var ctx: input.Context = .{ .arena = arena, .accept_synthetic = inputs.synthetic };
    var refused: std.ArrayList(Refusal) = .empty;
    if (!isCommit(inputs.commit)) try refused.append(arena, .{ .name = "commit", .reason = "not a full commit hash" });
    if (inputs.paired.len > max_reports or inputs.test262.len > max_reports) {
        try refused.append(arena, .{ .name = "reports", .reason = "too many" });
        return .{ .refused = refused.items };
    }

    var reports: std.ArrayList(paired.Report) = .empty;
    next: for (inputs.paired) |file| {
        const report = paired.read(&ctx, file.bytes) catch |err| {
            try note(arena, &refused, file, &ctx, err);
            continue;
        };
        for (reports.items) |earlier| {
            paired.requireCompatible(&ctx, earlier, report) catch |err| {
                try note(arena, &refused, file, &ctx, err);
                continue :next;
            };
        }
        try reports.append(arena, report);
    }
    var sweeps: std.ArrayList(test262.Report) = .empty;
    next: for (inputs.test262) |file| {
        var report = test262.read(&ctx, file.bytes) catch |err| {
            try note(arena, &refused, file, &ctx, err);
            continue;
        };
        report.source.engines_match_source_commit = std.ascii.eqlIgnoreCase(report.source.engines_commit, inputs.commit);
        for (sweeps.items) |*earlier| {
            const again = test262.repeats(&ctx, earlier.*, report) catch |err| {
                try note(arena, &refused, file, &ctx, err);
                continue :next;
            };
            if (!again) continue;
            // The runs may come in any order, so the count goes on all of them.
            earlier.source.agreeing_runs += 1;
            report.source.agreeing_runs = earlier.source.agreeing_runs;
        }
        try sweeps.append(arena, report);
    }
    const scorecard: ?wpt.Scorecard = if (inputs.wpt) |file| wpt.read(&ctx, file.bytes) catch |err| failed: {
        try note(arena, &refused, file, &ctx, err);
        break :failed null;
    } else null;
    if (refused.items.len > 0) return .{ .refused = refused.items };

    var rows: std.ArrayList(board.Row) = .empty;
    var merged: paired.Rows = .empty;
    const sources = try arena.alloc(board.PairedSource, reports.items.len);
    for (reports.items, sources) |report, *source| {
        source.* = report.source;
        for (report.tables) |table| for (table.rows.keys(), table.rows.values()) |key, row| {
            const entry = try merged.getOrPut(arena, key);
            // The index is also the row's place in `rows`. A repeated run
            // confirms a row; it does not count twice.
            if (entry.found_existing) {
                rows.items[entry.index].reports += 1;
                continue;
            }
            try rows.append(arena, .{
                .class = key.class,
                .engine = key.engine,
                .group = row.slice,
                .name = row.page,
                .status = switch (row.status) {
                    inline else => |s| @field(board.Status, @tagName(s)),
                },
                .detail = row.detail,
                .evidence = .{ row.chrome_evidence_sha256, row.zig_evidence_sha256 },
                .control = .{ row.chrome_control_sha256, row.zig_control_sha256 },
            });
        };
    }
    var coverage: std.ArrayList(board.Coverage) = .empty;
    for (reports.items) |report| next: for (report.tables) |table| {
        for (coverage.items) |known| {
            if (known.class == table.class() and std.mem.eql(u8, known.engine, table.engine)) continue :next;
        }
        try coverage.append(arena, try cover(arena, table, merged));
    };
    // The index is still the row's place in `rows`.
    for (merged.keys(), rows.items) |key, *row| for (coverage.items) |table| {
        if (key.class != .same_machine_chrome or table.class != key.class or std.mem.eql(u8, table.engine, key.engine)) continue;
        const other = merged.getIndex(.{ .class = key.class, .engine = table.engine, .page = key.page, .slice = key.slice }) orelse continue;
        // Evidence that differs was refused above.
        if (row.evidence[0] == null or rows.items[other].evidence[0] == null) {
            row.chrome_reference = .not_established;
        } else if (row.chrome_reference == .one_engine) {
            row.chrome_reference = .common;
        }
    };
    if (scorecard) |card| for (card.cases) |case| try rows.append(arena, .{
        .class = .authored_case,
        .group = case.subsystem,
        .name = case.id,
        .status = switch (case.outcome) {
            .PASS => .pass,
            .XFAIL => .xfail,
            .FAIL => .fail,
            .XPASS => .xpass,
        },
        .detail = case.detail,
    });
    const sweep_sources = try arena.alloc(board.Test262Source, sweeps.items.len);
    for (sweep_sources, sweeps.items) |*source, sweep| source.* = sweep.source;
    std.mem.sort(board.Test262Source, sweep_sources, {}, board.Test262Source.lessThan);
    std.mem.sort(board.PairedSource, sources, {}, board.PairedSource.lessThan);
    std.mem.sort(board.Row, rows.items, {}, board.Row.lessThan);
    return .{ .board = .{
        .commit = inputs.commit,
        .paired = sources,
        .test262 = sweep_sources,
        .wpt = if (scorecard) |card| card.source else null,
        .rows = rows.items,
        .coverage = coverage.items,
        .synthetic = inputs.synthetic,
    } };
}

/// Holds all rows of the table's engine against what the runner plans.
fn cover(arena: std.mem.Allocator, table: paired.Table, merged: paired.Rows) !board.Coverage {
    const plan = try table.member.plan(arena);
    var missing: std.ArrayList([]const u8) = .empty;
    for (plan) |item| {
        if (merged.contains(.{ .class = table.class(), .engine = table.engine, .page = item[0], .slice = item[1] })) continue;
        try missing.append(arena, try std.mem.concat(arena, u8, &.{ item[0], "/", item[1] }));
    }
    var rows: usize = 0;
    for (merged.keys()) |key| rows += @intFromBool(key.class == table.class() and std.mem.eql(u8, key.engine, table.engine));
    return .{
        .class = table.class(),
        .engine = table.engine,
        .engine_sha256 = table.engine_sha256,
        .planned = plan.len,
        .missing = missing.items,
        .unplanned = rows - (plan.len - missing.items.len),
    };
}

fn note(arena: std.mem.Allocator, refused: *std.ArrayList(Refusal), file: File, ctx: *input.Context, err: input.Error) !void {
    switch (err) {
        error.OutOfMemory => |e| return e,
        error.Refused => try refused.append(arena, .{ .name = file.name, .reason = ctx.reason }),
    }
}

test {
    _ = @import("tests.zig");
}

//! Builds one scoreboard from result files. A file that cannot be trusted is
//! refused, and then there is no scoreboard at all.
//!
//! To add the Test262 report: write a reader beside `wpt.zig` that recounts
//! the file, append its rows here with `Class.upstream_file`, give `Board` its
//! source record, and adjust `Class.statuses` and `Class.whyNotMeasured`.

const std = @import("std");

pub const board = @import("board.zig");
pub const input = @import("input.zig");
pub const paired = @import("paired.zig");
pub const wpt = @import("wpt.zig");

/// More reports than this are refused; every pair is compared.
pub const max_paired = 16;

pub const File = struct { name: []const u8, bytes: []const u8 };

pub const Inputs = struct {
    commit: []const u8,
    paired: []const File = &.{},
    wpt: ?File = null,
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
    var ctx: input.Context = .{ .arena = arena };
    var refused: std.ArrayList(Refusal) = .empty;
    if (!isCommit(inputs.commit)) try refused.append(arena, .{ .name = "commit", .reason = "not a full commit hash" });
    if (inputs.paired.len > max_paired) {
        try refused.append(arena, .{ .name = "paired reports", .reason = "too many" });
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
    const scorecard: ?wpt.Scorecard = if (inputs.wpt) |file| wpt.read(&ctx, file.bytes) catch |err| failed: {
        try note(arena, &refused, file, &ctx, err);
        break :failed null;
    } else null;
    if (refused.items.len > 0) return .{ .refused = refused.items };

    var rows: std.ArrayList(board.Row) = .empty;
    var merged: @FieldType(paired.Report, "rows") = .empty;
    const sources = try arena.alloc(board.PairedSource, reports.items.len);
    for (reports.items, sources) |report, *source| {
        source.* = report.source;
        for (report.rows.keys(), report.rows.values()) |key, row| {
            const entry = try merged.getOrPut(arena, key);
            // The index is also the row's place in `rows`. A repeated run
            // confirms a row; it does not count twice.
            if (entry.found_existing) {
                rows.items[entry.index].reports += 1;
                continue;
            }
            try rows.append(arena, .{
                .class = .same_machine_chrome,
                .group = row.slice,
                .name = row.page,
                .status = switch (row.status) {
                    inline else => |s| @field(board.Status, @tagName(s)),
                },
                .detail = row.detail,
                .chrome_evidence_sha256 = row.chrome_evidence_sha256,
                .zig_evidence_sha256 = row.zig_evidence_sha256,
            });
        }
    }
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
    std.mem.sort(board.PairedSource, sources, {}, board.PairedSource.lessThan);
    std.mem.sort(board.Row, rows.items, {}, board.Row.lessThan);
    return .{ .board = .{
        .commit = inputs.commit,
        .paired = sources,
        .wpt = if (scorecard) |card| card.source else null,
        .rows = rows.items,
    } };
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

//! Sorted NDJSON report: one header line, then one line per file and variant.

const std = @import("std");
const judge = @import("judge.zig");
const plan = @import("plan.zig");

const Verdict = judge.Verdict;

/// First member of the header. A change to what the lines mean needs a new one.
pub const format_name = "zig-browser-test262/2";

pub const Verdicts = std.enums.EnumArray(plan.Target, Verdict);

pub const Record = struct {
    path: []const u8,
    variant: plan.Variant,
    verdicts: Verdicts,

    pub fn lessThan(_: void, a: Record, b: Record) bool {
        return switch (std.mem.order(u8, a.path, b.path)) {
            .lt => true,
            .gt => false,
            .eq => @backingInt(a.variant) < @backingInt(b.variant),
        };
    }

    pub fn write(self: Record, w: *std.Io.Writer) !void {
        try std.json.Stringify.value(.{
            .path = self.path,
            .variant = self.variant,
            .zig = self.verdicts.get(.zig),
            .chrome = self.verdicts.get(.chrome),
        }, .{}, w);
        try w.writeByte('\n');
    }
};

pub const Changes = struct {
    /// Passed on our engine before, but not now.
    lost: []const Record,
    /// Passes now, but did not before.
    gained: usize,
    /// Not in the earlier report.
    unknown: usize,
};

/// How our engine's results in `records` differ from those of the earlier report `text`.
pub fn compare(arena: std.mem.Allocator, text: []const u8, records: []const Record) !Changes {
    var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\n"), '\n');
    const header = try std.json.parseFromSliceLeaky(struct {
        format: []const u8,
        results_sha256: []const u8 = "",
    }, arena, lines.first(), .{ .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, header.format, format_name)) return error.OtherFormat;
    // A report that was cut off would hide what no longer passes.
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(text[@min(text.len, lines.index orelse text.len)..], &hash, .{});
    if (!std.mem.eql(u8, header.results_sha256, &std.fmt.bytesToHex(hash, .lower))) return error.Damaged;
    var before: std.StringHashMapUnmanaged(std.enums.EnumMap(plan.Variant, judge.Outcome)) = .empty;
    while (lines.next()) |line| {
        const old = try std.json.parseFromSliceLeaky(struct {
            path: []const u8,
            variant: plan.Variant,
            zig: struct { outcome: judge.Outcome },
        }, arena, line, .{ .ignore_unknown_fields = true });
        const entry = try before.getOrPutValue(arena, old.path, .{});
        entry.value_ptr.put(old.variant, old.zig.outcome);
    }
    var lost: std.ArrayList(Record) = .empty;
    var out: Changes = .{ .lost = &.{}, .gained = 0, .unknown = 0 };
    for (records) |r| {
        const variants = before.get(r.path) orelse {
            out.unknown += 1;
            continue;
        };
        const old = variants.get(r.variant) orelse {
            out.unknown += 1;
            continue;
        };
        const passes = r.verdicts.get(.zig).outcome == .pass;
        if (passes and old != .pass) out.gained += 1;
        if (!passes and old == .pass) try lost.append(arena, r);
    }
    out.lost = lost.items;
    return out;
}

/// SHA-256 of the record lines, which hold no times, hosts or versions.
pub fn resultsHash(arena: std.mem.Allocator, records: []const Record) ![64]u8 {
    var hasher: std.crypto.hash.sha2.Sha256 = .init(.{});
    for (records) |record| {
        var line: std.Io.Writer.Allocating = .init(arena);
        defer line.deinit();
        try record.write(&line.writer);
        hasher.update(line.written());
    }
    return std.fmt.bytesToHex(hasher.finalResult(), .lower);
}

pub const Totals = std.enums.EnumArray(judge.Outcome, usize);

pub fn totals(records: []const Record, target: plan.Target) Totals {
    var out: Totals = .initFill(0);
    for (records) |r| out.getPtr(r.verdicts.get(target).outcome).* += 1;
    return out;
}

/// How our engine relates to Chrome over the same variants.
pub const Versus = struct {
    both_pass: usize = 0,
    only_chrome: usize = 0,
    only_zig: usize = 0,
    neither: usize = 0,

    pub fn of(records: []const Record) Versus {
        var out: Versus = .{};
        for (records) |r| {
            const z = r.verdicts.get(.zig).outcome == .pass;
            const c = r.verdicts.get(.chrome).outcome == .pass;
            const slot = if (z and c) &out.both_pass else if (c) &out.only_chrome else if (z) &out.only_zig else &out.neither;
            slot.* += 1;
        }
        return out;
    }
};

pub const Files = struct {
    total: usize = 0,
    /// Files whose every variant passed.
    passed: usize = 0,
};

/// `records` must be sorted.
pub fn files(records: []const Record, target: plan.Target) Files {
    var out: Files = .{};
    var i: usize = 0;
    while (i < records.len) {
        const path = records[i].path;
        var all = true;
        while (i < records.len and std.mem.eql(u8, records[i].path, path)) : (i += 1) {
            if (records[i].verdicts.get(target).outcome != .pass) all = false;
        }
        out.total += 1;
        if (all) out.passed += 1;
    }
    return out;
}

/// Without Chrome in the run, its verdicts mean nothing and are left out.
pub fn writeSummary(w: *std.Io.Writer, records: []const Record, with_chrome: bool) !void {
    try w.print("{s:<8}{s:>8}{s:>8}{s:>13}{s:>9}{s:>7}   files passed\n", .{ "target", "pass", "fail", "unsupported", "timeout", "crash" });
    for (std.enums.values(plan.Target)) |target| {
        if (target == .chrome and !with_chrome) continue;
        const t = totals(records, target);
        const f = files(records, target);
        try w.print("{t:<8}{d:>8}{d:>8}{d:>13}{d:>9}{d:>7}   {d} of {d}\n", .{
            target, t.get(.pass), t.get(.fail), t.get(.unsupported), t.get(.timeout), t.get(.crash), f.passed, f.total,
        });
    }
    if (!with_chrome) return;
    const v: Versus = .of(records);
    try w.print("zig against chrome: both pass {d}, only chrome passes {d}, only zig passes {d}, neither passes {d}\n", .{
        v.both_pass, v.only_chrome, v.only_zig, v.neither,
    });
}

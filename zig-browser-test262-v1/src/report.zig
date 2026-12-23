//! Sorted NDJSON report: one header line, then one line per file and variant.

const std = @import("std");
const judge = @import("judge.zig");
const plan = @import("plan.zig");

const Verdict = judge.Verdict;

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
            .v4 = self.verdicts.get(.v4),
            .v2 = self.verdicts.get(.v2),
            .chrome = self.verdicts.get(.chrome),
        }, .{}, w);
        try w.writeByte('\n');
    }
};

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

/// How one engine relates to Chrome over the same variants.
pub const Versus = struct {
    both_pass: usize = 0,
    only_chrome: usize = 0,
    only_engine: usize = 0,
    neither: usize = 0,

    pub fn of(records: []const Record, engine: plan.Target) Versus {
        var out: Versus = .{};
        for (records) |r| {
            const e = r.verdicts.get(engine).outcome == .pass;
            const c = r.verdicts.get(.chrome).outcome == .pass;
            const slot = if (e and c) &out.both_pass else if (c) &out.only_chrome else if (e) &out.only_engine else &out.neither;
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

pub fn writeSummary(w: *std.Io.Writer, records: []const Record) !void {
    try w.print("{s:<8}{s:>8}{s:>8}{s:>13}{s:>9}{s:>7}   files passed\n", .{ "target", "pass", "fail", "unsupported", "timeout", "crash" });
    for (std.enums.values(plan.Target)) |target| {
        const t = totals(records, target);
        const f = files(records, target);
        try w.print("{t:<8}{d:>8}{d:>8}{d:>13}{d:>9}{d:>7}   {d} of {d}\n", .{
            target, t.get(.pass), t.get(.fail), t.get(.unsupported), t.get(.timeout), t.get(.crash), f.passed, f.total,
        });
    }
    for ([_]plan.Target{ .v4, .v2 }) |engine| {
        const v: Versus = .of(records, engine);
        try w.print("{t} against chrome: both pass {d}, only chrome passes {d}, only {t} passes {d}, neither passes {d}\n", .{
            engine, v.both_pass, v.only_chrome, engine, v.only_engine, v.neither,
        });
    }
}

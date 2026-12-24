//! ECMA-262 `Canonicalize`: which characters are the same without regard to case.

const std = @import("std");
const data = @import("../unicode/folding.zig");
const sets = @import("sets.zig");

/// `c` as compared by the flag `i`: folded with `u`, in upper case without.
pub inline fn canonicalize(c: u21, unicode: bool) u21 {
    if (c < 0x80) {
        if (unicode) return if (c >= 'A' and c <= 'Z') c + 32 else c;
        return if (c >= 'a' and c <= 'z') c - 32 else c;
    }
    return mapped(if (unicode) &data.fold else &data.upper, c);
}

fn mapped(runs: []const data.Run, c: u21) u21 {
    const i = firstEndingFrom(runs, c);
    if (i == runs.len) return c;
    const run = runs[i];
    if (c < run.first or (c - run.first) % run.step != 0) return c;
    return shift(c, run.delta);
}

fn firstEndingFrom(runs: []const data.Run, c: u21) usize {
    return std.sort.partitionPoint(data.Run, runs, c, struct {
        fn before(code: u21, run: data.Run) bool {
            return run.last < code;
        }
    }.before);
}

fn shift(c: u21, delta: i32) u21 {
    return @intCast(@as(i32, c) + delta);
}

/// Add what the characters of `set` are compared as. `set` is normalized and
/// has to be again after this.
pub fn addCanonical(set: *sets.Builder, unicode: bool) sets.Error!void {
    const runs: []const data.Run = if (unicode) &data.fold else &data.upper;
    const count = set.ranges.items.len;
    for (0..count) |r| {
        const range = set.ranges.items[r];
        for (runs[firstEndingFrom(runs, range.lo)..]) |run| {
            if (run.first > range.hi) break;
            var lo = @max(run.first, range.lo);
            const hi = @min(run.last, range.hi);
            if (run.step == 1) {
                try set.add(shift(lo, run.delta), shift(hi, run.delta));
                continue;
            }
            lo += (lo - run.first) % run.step;
            while (lo <= hi) : (lo += run.step) {
                const c = shift(lo, run.delta);
                // Most sets have both cases, and need not be sorted again.
                if (!sets.has(set.ranges.items[0..count], c)) try set.add(c, c);
            }
        }
    }
}

test "canonical characters" {
    const expectEqual = std.testing.expectEqual;
    try expectEqual('A', canonicalize('a', false));
    try expectEqual('a', canonicalize('A', true));
    try expectEqual('_', canonicalize('_', true));
    // KELVIN SIGN and LONG S are letters of ASCII only with `u`.
    try expectEqual('k', canonicalize(0x212A, true));
    try expectEqual(0x212A, canonicalize(0x212A, false));
    try expectEqual(0x17F, canonicalize(0x17F, false));
    // Its upper case is two characters.
    try expectEqual(0xDF, canonicalize(0xDF, false));
    try expectEqual(0xDF, canonicalize(0x1E9E, true));
    try expectEqual(0x100, canonicalize(0x101, false));
    try expectEqual(0x100, canonicalize(0x100, false));
    try expectEqual(0x10428, canonicalize(0x10400, true));
    // A canonical character stays as it is.
    for (0..0x110000) |c| {
        inline for (.{ false, true }) |unicode| {
            const once = canonicalize(@intCast(c), unicode);
            try expectEqual(once, canonicalize(once, unicode));
        }
    }
}

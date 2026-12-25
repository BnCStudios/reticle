//! Sets of characters as sorted ranges.

const std = @import("std");
const reader = @import("reader.zig");

pub const Error = error{ OutOfMemory, PatternTooComplex };

/// How many ranges the classes of a pattern can have together.
pub const max_ranges = 1 << 18;
pub const last_code = 0x10FFFF;

pub const Range = struct { lo: u21, hi: u21 };

pub const digits = [_]Range{.{ .lo = '0', .hi = '9' }};
pub const word = [_]Range{ .{ .lo = '0', .hi = '9' }, .{ .lo = 'A', .hi = 'Z' }, .{ .lo = '_', .hi = '_' }, .{ .lo = 'a', .hi = 'z' } };
/// `word` and what is the same as one of those with the flags `u` and `i`.
pub const folded_word = word ++ [_]Range{ .{ .lo = 0x17F, .hi = 0x17F }, .{ .lo = 0x212A, .hi = 0x212A } };
/// White space and line terminators.
pub const space = [_]Range{
    .{ .lo = 0x9, .hi = 0xD },
    .{ .lo = 0x20, .hi = 0x20 },
    .{ .lo = 0xA0, .hi = 0xA0 },
    .{ .lo = 0x1680, .hi = 0x1680 },
    .{ .lo = 0x2000, .hi = 0x200A },
    .{ .lo = 0x2028, .hi = 0x2029 },
    .{ .lo = 0x202F, .hi = 0x202F },
    .{ .lo = 0x205F, .hi = 0x205F },
    .{ .lo = 0x3000, .hi = 0x3000 },
    .{ .lo = 0xFEFF, .hi = 0xFEFF },
};

pub fn isLineEnd(c: u21) bool {
    return c == '\n' or c == '\r' or c == 0x2028 or c == 0x2029;
}

pub fn isWord(c: u21, folded: bool) bool {
    return switch (c) {
        '0'...'9', 'A'...'Z', '_', 'a'...'z' => true,
        0x17F, 0x212A => folded,
        else => false,
    };
}

/// A finished set. Its ranges are a part of those of the pattern.
pub const Class = struct {
    ascii: reader.AsciiSet,
    start: u32,
    len: u32,
    negated: bool,

    pub inline fn contains(self: *const Class, ranges: []const Range, c: u21) bool {
        const listed = if (c < 0x80) self.ascii.has(@intCast(c)) else has(ranges[self.start..][0..self.len], c);
        return listed != self.negated;
    }
};

pub fn has(ranges: []const Range, c: u21) bool {
    var lo: usize = 0;
    var hi = ranges.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (ranges[mid].hi < c) lo = mid + 1 else hi = mid;
    }
    return lo < ranges.len and ranges[lo].lo <= c;
}

/// A set that is being put together.
pub const Builder = struct {
    allocator: std.mem.Allocator,
    ranges: std.ArrayListUnmanaged(Range) = .empty,
    /// Take nothing in, for a pattern of which only the syntax matters.
    stays_empty: bool = false,

    pub fn add(self: *Builder, lo: u21, hi: u21) Error!void {
        if (self.stays_empty) return;
        if (self.ranges.items.len >= max_ranges) return error.PatternTooComplex;
        try self.ranges.append(self.allocator, .{ .lo = lo, .hi = hi });
    }

    pub fn addAll(self: *Builder, ranges: []const Range) Error!void {
        if (self.stays_empty) return;
        for (ranges) |r| try self.add(r.lo, r.hi);
    }

    /// Add what is not in `ranges`, which are sorted.
    pub fn addOthers(self: *Builder, ranges: []const Range) Error!void {
        var from: u21 = 0;
        for (ranges) |r| {
            if (r.lo > from) try self.add(from, r.lo - 1);
            if (r.hi == last_code) return;
            from = r.hi + 1;
        }
        if (from <= last_code) try self.add(from, last_code);
    }

    // These take and leave sorted ranges that do not touch.

    pub fn complement(self: *Builder) Error!void {
        if (self.stays_empty) return;
        var others: Builder = .{ .allocator = self.allocator };
        errdefer others.ranges.deinit(self.allocator);
        try others.addOthers(self.ranges.items);
        self.replace(others);
    }

    pub fn intersect(self: *Builder, ranges: []const Range) Error!void {
        var both: Builder = .{ .allocator = self.allocator };
        errdefer both.ranges.deinit(self.allocator);
        const mine = self.ranges.items;
        var i: usize = 0;
        var k: usize = 0;
        while (i < mine.len and k < ranges.len) {
            const lo = @max(mine[i].lo, ranges[k].lo);
            const hi = @min(mine[i].hi, ranges[k].hi);
            if (lo <= hi) try both.add(lo, hi);
            if (mine[i].hi < ranges[k].hi) i += 1 else k += 1;
        }
        self.replace(both);
    }

    pub fn subtract(self: *Builder, ranges: []const Range) Error!void {
        var others: Builder = .{ .allocator = self.allocator };
        defer others.ranges.deinit(self.allocator);
        try others.addOthers(ranges);
        try self.intersect(others.ranges.items);
    }

    fn replace(self: *Builder, by: Builder) void {
        self.ranges.deinit(self.allocator);
        self.ranges = by.ranges;
    }

    /// Sort the ranges and join those that touch.
    pub fn normalize(self: *Builder) void {
        const items = self.ranges.items;
        if (items.len == 0) return;
        const lessThan = struct {
            fn lessThan(_: void, a: Range, b: Range) bool {
                return a.lo < b.lo;
            }
        }.lessThan;
        if (!std.sort.isSorted(Range, items, {}, lessThan)) std.mem.sortUnstable(Range, items, {}, lessThan);
        var last: usize = 0;
        for (items[1..]) |r| {
            if (r.lo <= @as(u32, items[last].hi) + 1) {
                items[last].hi = @max(items[last].hi, r.hi);
            } else {
                last += 1;
                items[last] = r;
            }
        }
        self.ranges.items.len = last + 1;
    }
};

test "a normalized set and its complement" {
    var set: Builder = .{ .allocator = std.testing.allocator };
    defer set.ranges.deinit(std.testing.allocator);
    try set.addAll(&.{ .{ .lo = 'x', .hi = 'z' }, .{ .lo = 'a', .hi = 'c' }, .{ .lo = 'd', .hi = 'd' }, .{ .lo = 'b', .hi = 'b' } });
    set.normalize();
    try std.testing.expectEqualSlices(Range, &.{ .{ .lo = 'a', .hi = 'd' }, .{ .lo = 'x', .hi = 'z' } }, set.ranges.items);
    var others: Builder = .{ .allocator = std.testing.allocator };
    defer others.ranges.deinit(std.testing.allocator);
    try others.addOthers(set.ranges.items);
    try std.testing.expectEqualSlices(Range, &.{ .{ .lo = 0, .hi = '`' }, .{ .lo = 'e', .hi = 'w' }, .{ .lo = '{', .hi = last_code } }, others.ranges.items);
    try set.intersect(&.{ .{ .lo = 'b', .hi = 'x' }, .{ .lo = 'z', .hi = last_code } });
    try std.testing.expectEqualSlices(Range, &.{ .{ .lo = 'b', .hi = 'd' }, .{ .lo = 'x', .hi = 'x' }, .{ .lo = 'z', .hi = 'z' } }, set.ranges.items);
    try set.subtract(&.{ .{ .lo = 'c', .hi = 'c' }, .{ .lo = 'z', .hi = 'z' } });
    try std.testing.expectEqualSlices(Range, &.{ .{ .lo = 'b', .hi = 'b' }, .{ .lo = 'd', .hi = 'd' }, .{ .lo = 'x', .hi = 'x' } }, set.ranges.items);
    try others.complement();
    try others.complement();
    try std.testing.expectEqual(3, others.ranges.items.len);
    try others.complement();
    try std.testing.expectEqualSlices(Range, &.{ .{ .lo = 'a', .hi = 'd' }, .{ .lo = 'x', .hi = 'z' } }, others.ranges.items);
    try others.complement();
    try set.addAll(&.{ .{ .lo = 'a', .hi = 'd' }, .{ .lo = 'x', .hi = 'z' } });
    set.normalize();
    for (0..last_code + 1) |c| try std.testing.expect(has(set.ranges.items, @intCast(c)) != has(others.ranges.items, @intCast(c)));
}

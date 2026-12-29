//! Unicode 17: identifiers, letter case and normalization.

const std = @import("std");
const case = @import("unicode/case.zig");
const identifiers = @import("unicode/identifiers.zig");
const normal = @import("unicode/normal.zig");
const properties = @import("unicode/properties.zig");

const Allocator = std.mem.Allocator;

fn inRanges(ranges: []const [2]u21, cp: u21) bool {
    var low: usize = 0;
    var high = ranges.len;
    while (low < high) {
        const middle = (low + high) / 2;
        if (cp > ranges[middle][1]) low = middle + 1 else high = middle;
    }
    return low < ranges.len and cp >= ranges[low][0];
}

pub fn isIdStart(cp: u21) bool {
    if (cp < 0x80) return std.ascii.isAlphabetic(@intCast(cp)) or cp == '$' or cp == '_';
    return inRanges(&identifiers.start, cp);
}

pub fn isIdContinue(cp: u21) bool {
    if (cp < 0x80) return std.ascii.isAlphanumeric(@intCast(cp)) or cp == '$' or cp == '_';
    return inRanges(&identifiers.start, cp) or inRanges(&identifiers.only_continue, cp) or cp == 0x200C or cp == 0x200D;
}

pub const Case = enum { lower, upper };

/// The simple mapping of one character.
pub fn mapped(cp: u21, to: Case) u21 {
    if (cp < 0x80) return if (to == .lower) std.ascii.toLower(@intCast(cp)) else std.ascii.toUpper(@intCast(cp));
    const runs: []const case.Run = if (to == .lower) &case.lower else &case.upper;
    var low: usize = 0;
    var high = runs.len;
    while (low < high) {
        const middle = (low + high) / 2;
        if (cp > runs[middle].last) low = middle + 1 else high = middle;
    }
    if (low == runs.len or cp < runs[low].first or (cp - runs[low].first) % runs[low].step != 0) return cp;
    return @intCast(@as(i32, cp) + runs[low].delta);
}

/// The mapping of a character that becomes several, as UTF-8.
pub fn specialCase(cp: u21, to: Case) ?[]const u8 {
    const list: []const case.Special = if (to == .lower) &case.special_lower else &case.special_upper;
    const i = std.sort.binarySearch(case.Special, list, cp, struct {
        fn order(wanted: u21, entry: case.Special) std.math.Order {
            return std.math.order(wanted, entry.char);
        }
    }.order) orelse return null;
    return list[i].to;
}

pub fn isCased(cp: u21) bool {
    return inRanges(&case.cased, cp);
}

pub fn isCaseIgnorable(cp: u21) bool {
    return inRanges(&case.ignorable, cp);
}

/// The set `text`, written as in `unicode/properties.zig`, to be searched quickly.
fn Set(comptime text: []const u8) type {
    return struct {
        const ranges = blk: {
            @setEvalBranchQuota(100_000);
            var out: [text.len][2]u21 = undefined;
            var count = 0;
            var reader: RangeReader = .{ .text = text };
            while (reader.next()) |range| : (count += 1) out[count] = range;
            break :blk out[0..count].*;
        };

        pub fn has(cp: u21) bool {
            return inRanges(&ranges, cp);
        }
    };
}

/// The characters whose General_Category has this short name.
pub fn Category(comptime short: []const u8) type {
    return Set(setNamed(&properties.categories, short));
}

fn setNamed(comptime list: anytype, comptime short: []const u8) []const u8 {
    @setEvalBranchQuota(10_000);
    return for (list) |entry| {
        if (std.mem.eql(u8, entry.short, short)) break entry.set;
    } else unreachable;
}

const soft_dotted = Set(setNamed(&properties.binary, "SD"));

/// Whether a mark above `cp` replaces its dot.
pub fn isSoftDotted(cp: u21) bool {
    return soft_dotted.has(cp);
}

pub const Form = struct { compatible: bool, composed: bool };

/// A character with its Canonical_Combining_Class.
pub const Char = packed struct(u32) { cp: u21, class: u8, unused: u3 = 0 };

const hangul = struct {
    const first = 0xAC00;
    const lead = 0x1100;
    const vowel = 0x1161;
    const tail = 0x11A7;
    const vowels = 21;
    const tails = 28;
    const count = 19 * vowels * tails;
};

pub fn combiningClass(cp: u21) u8 {
    if (cp < 0x300) return 0;
    var low: usize = 0;
    var high = normal.classes.len;
    while (low < high) {
        const middle = (low + high) / 2;
        if (cp > normal.classes[middle][1]) low = middle + 1 else high = middle;
    }
    if (low == normal.classes.len or cp < normal.classes[low][0]) return 0;
    return @intCast(normal.classes[low][2]);
}

/// Append the full decomposition of `cp`, not yet in canonical order.
pub fn decompose(gpa: Allocator, out: *std.ArrayListUnmanaged(Char), cp: u21, compatible: bool) Allocator.Error!void {
    if (cp < 0xA0) return try out.append(gpa, .{ .cp = cp, .class = 0 });
    if (cp >= hangul.first and cp < hangul.first + hangul.count) {
        const i = cp - hangul.first;
        try out.append(gpa, .{ .cp = hangul.lead + i / (hangul.vowels * hangul.tails), .class = 0 });
        try out.append(gpa, .{ .cp = hangul.vowel + i % (hangul.vowels * hangul.tails) / hangul.tails, .class = 0 });
        if (i % hangul.tails != 0) try out.append(gpa, .{ .cp = hangul.tail + i % hangul.tails, .class = 0 });
        return;
    }
    if (std.sort.binarySearch([2]u32, &normal.decompositions, @as(u32, cp), struct {
        fn order(wanted: u32, entry: [2]u32) std.math.Order {
            return std.math.order(wanted, entry[0]);
        }
    }.order)) |found| {
        const entry = normal.decompositions[found][1];
        if (compatible or entry & 1 == 0) {
            // The parts can have decompositions of their own, a few levels deep.
            for (normal.decomposed[entry >> 8 ..][0 .. entry >> 1 & 0x7F]) |part| try decompose(gpa, out, part, compatible);
            return;
        }
    }
    try out.append(gpa, .{ .cp = cp, .class = combiningClass(cp) });
}

/// Bring marks that follow each other into canonical order.
pub fn reorder(chars: []Char) void {
    var i: usize = 0;
    while (i < chars.len) {
        if (chars[i].class == 0) {
            i += 1;
            continue;
        }
        const start = i;
        while (i < chars.len and chars[i].class != 0) i += 1;
        std.mem.sort(Char, chars[start..i], {}, struct {
            fn lessThan(_: void, a: Char, b: Char) bool {
                return a.class < b.class;
            }
        }.lessThan);
    }
}

fn composition(first: u21, second: u21) ?u21 {
    if (first >= hangul.lead and first < hangul.lead + 19 and second >= hangul.vowel and second < hangul.vowel + hangul.vowels) {
        return hangul.first + ((first - hangul.lead) * hangul.vowels + (second - hangul.vowel)) * hangul.tails;
    }
    if (first >= hangul.first and first < hangul.first + hangul.count and (first - hangul.first) % hangul.tails == 0 and
        second > hangul.tail and second < hangul.tail + hangul.tails) return first + (second - hangul.tail);
    const wanted: u64 = @as(u64, first) << 32 | second;
    const i = std.sort.binarySearch([3]u21, &normal.compositions, wanted, struct {
        fn order(pair: u64, entry: [3]u21) std.math.Order {
            return std.math.order(pair, @as(u64, entry[0]) << 32 | entry[1]);
        }
    }.order) orelse return null;
    return normal.compositions[i][2];
}

/// Compose decomposed characters in canonical order in place. Returns how many are left.
pub fn compose(chars: []Char) usize {
    var len: usize = 0;
    var starter: ?usize = null;
    for (chars) |c| {
        if (starter) |at| {
            // A mark is blocked by one before it with the same class, or a higher one.
            const adjacent = len == at + 1;
            if (adjacent or (chars[len - 1].class < c.class and chars[len - 1].class != 0)) {
                if (composition(chars[at].cp, c.cp)) |joined| {
                    chars[at].cp = joined;
                    continue;
                }
            }
        }
        if (c.class == 0) starter = len;
        chars[len] = c;
        len += 1;
    }
    return len;
}

const testing = std.testing;

fn expectForm(expected: []const u21, form: Form, chars: []const u21) !void {
    var out: std.ArrayListUnmanaged(Char) = .empty;
    defer out.deinit(testing.allocator);
    for (chars) |cp| try decompose(testing.allocator, &out, cp, form.compatible);
    reorder(out.items);
    const len = if (form.composed) compose(out.items) else out.items.len;
    try testing.expectEqual(expected.len, len);
    for (expected, out.items[0..len]) |cp, char| try testing.expectEqual(cp, char.cp);
}

test "normalization forms" {
    const nfc: Form = .{ .compatible = false, .composed = true };
    const nfd: Form = .{ .compatible = false, .composed = false };
    const nfkc: Form = .{ .compatible = true, .composed = true };
    const nfkd: Form = .{ .compatible = true, .composed = false };
    try expectForm(&.{ 0x1E69, 'x' }, nfc, &.{ 's', 0x307, 0x323, 'x' });
    try expectForm(&.{ 's', 0x323, 0x307 }, nfd, &.{0x1E69});
    try expectForm(&.{ 0x1100, 0x1161, 0x11A8 }, nfd, &.{0xAC01});
    try expectForm(&.{0xAC01}, nfc, &.{ 0x1100, 0x1161, 0x11A8 });
    try expectForm(&.{ 0xAC01, 0x11A8 }, nfc, &.{ 0xAC01, 0x11A8 });
    try expectForm(&.{ 'f', 'i' }, nfkd, &.{0xFB01});
    try expectForm(&.{0xFB01}, nfc, &.{0xFB01});
    try expectForm(&.{ 0x1E9B, 0x323 }, nfc, &.{ 0x1E9B, 0x323 });
    try expectForm(&.{0x1E69}, nfkc, &.{ 0x1E9B, 0x323 });
    // An excluded composition, a blocked mark and half of a pair.
    try expectForm(&.{ 0x915, 0x93C }, nfc, &.{0x958});
    try expectForm(&.{ 'a', 0x5AE, 0x300, 0x315, 'b' }, nfd, &.{ 'a', 0x315, 0x300, 0x5AE, 'b' });
    try expectForm(&.{ 0x1100, 0x300, 0x1161 }, nfc, &.{ 0x1100, 0x300, 0x1161 });
    try expectForm(&.{0xD800}, nfkc, &.{0xD800});
}

test "case mappings and properties" {
    try testing.expectEqual(0xC9, mapped(0xE9, .upper));
    try testing.expectEqual(0x10FF, mapped(0x1CBF, .lower));
    try testing.expectEqual(0x130, mapped(0x130, .upper));
    try testing.expectEqualStrings("SS", specialCase(0xDF, .upper).?);
    try testing.expectEqualStrings("i\u{307}", specialCase(0x130, .lower).?);
    try testing.expect(isCased(0x3C3) and !isCased('1') and isCaseIgnorable(0x301) and isCaseIgnorable('.'));
    try testing.expect(isSoftDotted('i') and isSoftDotted(0x1E2D) and isSoftDotted(0x1E068) and !isSoftDotted('k') and !isSoftDotted(0x131));
    try testing.expect(isIdStart(0x4E2D) and !isIdStart(0x301) and isIdContinue(0x301) and !isIdStart(0x2E2F));
}

/// Reads a set as `unicode/properties.zig` writes it: `gap` or `gap+more`, in hexadecimal.
pub const RangeReader = struct {
    text: []const u8,
    pos: usize = 0,
    code: u32 = 0,

    pub fn next(self: *RangeReader) ?[2]u21 {
        if (self.pos >= self.text.len) return null;
        const first = self.code + self.number();
        const last = if (self.text.len > self.pos and self.text[self.pos] == '+') last: {
            self.pos += 1;
            break :last first + self.number();
        } else first;
        // Between two ranges is a space or the end of a line.
        self.pos += 1;
        self.code = last + 1;
        return .{ @intCast(first), @intCast(last) };
    }

    fn number(self: *RangeReader) u32 {
        var n: u32 = 0;
        while (self.pos < self.text.len) : (self.pos += 1) {
            const c = self.text[self.pos];
            n = switch (c) {
                '0'...'9' => n * 16 + (c - '0'),
                'a'...'f' => n * 16 + (c - 'a' + 10),
                else => return n,
            };
        }
        return n;
    }
};

test "identifiers" {
    try std.testing.expect(isIdStart('$') and isIdStart(0xE9) and isIdStart(0x20BB7) and !isIdStart('1') and !isIdStart(0x200D));
    try std.testing.expect(isIdContinue('1') and isIdContinue(0x200D) and isIdContinue(0x300) and !isIdContinue(0x2E2F));
    try std.testing.expect(!isIdStart(0x1F600) and !isIdContinue(0x10FFFF));
}

test "sets are read as ranges in order" {
    var ranges: RangeReader = .{ .text = "41+19 6+19\n2f" };
    try std.testing.expectEqual([2]u21{ 'A', 'Z' }, ranges.next().?);
    try std.testing.expectEqual([2]u21{ 'a', 'z' }, ranges.next().?);
    try std.testing.expectEqual([2]u21{ 0xAA, 0xAA }, ranges.next().?);
    try std.testing.expectEqual(null, ranges.next());
}

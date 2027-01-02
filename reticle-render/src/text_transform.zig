const std = @import("std");

pub const Transform = enum {
    none,
    uppercase,
    lowercase,
    capitalize,

    pub fn parse(value: []const u8) Transform {
        inline for (.{ Transform.uppercase, Transform.lowercase, Transform.capitalize }) |kind| {
            if (std.ascii.eqlIgnoreCase(value, @tagName(kind))) return kind;
        }
        return .none;
    }

    /// The layout tree borrows these bytes for both line breaking and glyph runs.
    pub fn apply(self: Transform, arena: std.mem.Allocator, text: []const u8) ![]const u8 {
        var in_word = false;
        return self.applyInFlow(arena, text, &in_word);
    }

    pub fn applyInFlow(self: Transform, arena: std.mem.Allocator, text: []const u8, in_word: *bool) ![]const u8 {
        if (text.len == 0) return text;
        if (self == .none) {
            // Only the last non-apostrophe can affect a following capital.
            var end = text.len;
            while (end != 0) {
                var start = end - 1;
                while (start > 0 and text[start] & 0xc0 == 0x80) start -= 1;
                if (end - start > 4) break;
                const cp = std.unicode.utf8Decode(text[start..end]) catch break;
                if (cp != '\'' and cp != 0x2019) {
                    in_word.* = word(cp);
                    break;
                }
                end = start;
            }
            return text;
        }
        const view = std.unicode.Utf8View.init(text) catch return text;
        var it = view.iterator();
        // Unconditional Unicode mappings expand by at most three bytes per input byte.
        const out = try arena.alloc(u8, text.len * 3);
        var at: usize = 0;
        var after_cased = false;
        while (it.nextCodepoint()) |cp| {
            const final_sigma = self == .lowercase and cp == 0x3a3 and after_cased and !beforeCased(it);
            if (self == .lowercase and !inRanges(&case.ignorable, cp)) after_cased = inRanges(&case.cased, cp);
            const change = self != .capitalize or !in_word.*;
            if (cp != '\'' and cp != 0x2019) in_word.* = word(cp);
            const to: Case = if (self == .lowercase) .lower else .upper;
            if (change and cp >= 128) {
                if (specialCase(cp, to)) |many| {
                    var letters = (std.unicode.Utf8View.init(many) catch unreachable).iterator();
                    var first = true;
                    while (letters.nextCodepoint()) |letter| {
                        const value = if (!first and self == .capitalize) mapped(letter, .lower) else letter;
                        at += std.unicode.utf8Encode(value, out[at..]) catch unreachable;
                        first = false;
                    }
                    continue;
                }
            }
            const value = if (final_sigma) @as(u21, 0x3c2) else if (!change) cp else if (self == .capitalize) titled(cp) else mapped(cp, to);
            at += std.unicode.utf8Encode(value, out[at..]) catch unreachable;
        }
        return out[0..at];
    }
};

const case = @import("unicode_case.zig");

fn beforeCased(rest: std.unicode.Utf8Iterator) bool {
    var it = rest;
    while (it.nextCodepoint()) |cp| {
        if (!inRanges(&case.ignorable, cp)) return inRanges(&case.cased, cp);
    }
    return false;
}

fn word(cp: u21) bool {
    if (cp < 128) return std.ascii.isAlphanumeric(@intCast(cp)) or cp == '_';
    return inRanges(&case.continue_ranges, cp) or cp == 0x200c or cp == 0x200d;
}

test "none borrows the original bytes without allocation" {
    const source: []const u8 = "As written";
    const shown = try Transform.none.apply(std.testing.failing_allocator, source);
    try std.testing.expect(source.ptr == shown.ptr);
}

fn inRanges(ranges: []const [2]u21, cp: u21) bool {
    var low: usize = 0;
    var high = ranges.len;
    while (low < high) {
        const middle = (low + high) / 2;
        if (cp > ranges[middle][1]) low = middle + 1 else high = middle;
    }
    return low < ranges.len and cp >= ranges[low][0];
}

const Case = enum { lower, upper };

/// The simple mapping of one character.
fn mapped(cp: u21, to: Case) u21 {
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
fn specialCase(cp: u21, to: Case) ?[]const u8 {
    const list: []const case.Special = if (to == .lower) &case.special_lower else &case.special_upper;
    const i = std.sort.binarySearch(case.Special, list, cp, struct {
        fn order(wanted: u21, entry: case.Special) std.math.Order {
            return std.math.order(wanted, entry.char);
        }
    }.order) orelse return null;
    return list[i].to;
}

fn titled(cp: u21) u21 {
    return switch (cp) {
        0x1C4...0x1CC => 0x1C5 + (cp - 0x1C4) / 3 * 3,
        0x1F1...0x1F3 => 0x1F2,
        else => mapped(cp, .upper),
    };
}

//! Numbers as counters show them (CSS Counter Styles 3, 6 and 7).

const std = @import("std");

const Allocator = std.mem.Allocator;

const Weight = struct { u16, []const u8 };

const roman = [_]Weight{
    .{ 1000, "m" }, .{ 900, "cm" }, .{ 500, "d" }, .{ 400, "cd" }, .{ 100, "c" }, .{ 90, "xc" }, .{ 50, "l" },
    .{ 40, "xl" },  .{ 10, "x" },   .{ 9, "ix" },  .{ 5, "v" },    .{ 4, "iv" },  .{ 1, "i" },
};

/// The letters of a script in the order of their values: 1 to 9, 10 to 90 and so on.
const Letters = struct { first: []const u21, max: u32 };

const armenian: Letters = .{ .max = 9999, .first = &.{
    0x531, 0x532, 0x533, 0x534, 0x535, 0x536, 0x537, 0x538, 0x539, 0x53A, 0x53B, 0x53C, 0x53D, 0x53E, 0x53F, 0x540, 0x541, 0x542,
    0x543, 0x544, 0x545, 0x546, 0x547, 0x548, 0x549, 0x54A, 0x54B, 0x54C, 0x54D, 0x54E, 0x54F, 0x550, 0x551, 0x552, 0x553, 0x554,
} };
const georgian: Letters = .{ .max = 19999, .first = &.{
    0x10D0, 0x10D1, 0x10D2, 0x10D3, 0x10D4, 0x10D5, 0x10D6, 0x10F1, 0x10D7, 0x10D8, 0x10D9, 0x10DA, 0x10DB, 0x10DC, 0x10F2, 0x10DD, 0x10DE, 0x10DF,
    0x10E0, 0x10E1, 0x10E2, 0x10F3, 0x10E4, 0x10E5, 0x10E6, 0x10E7, 0x10E8, 0x10E9, 0x10EA, 0x10EB, 0x10EC, 0x10ED, 0x10EE, 0x10F4, 0x10EF, 0x10F0,
    0x10F5,
} };

/// Adds `value` in a style with this name. One that cannot show it, or that is unknown, is `decimal`.
pub fn append(a: Allocator, out: *std.ArrayList(u8), value: i32, style: []const u8) Allocator.Error!void {
    const is = std.ascii.eqlIgnoreCase;
    if (is(style, "none")) return;
    if (is(style, "disc")) return out.appendSlice(a, "\u{2022}");
    if (is(style, "circle")) return out.appendSlice(a, "\u{25E6}");
    if (is(style, "square")) return out.appendSlice(a, "\u{25AA}");
    if (is(style, "decimal-leading-zero") and @abs(value) < 10) return out.print(a, "{s}0{d}", .{ if (value < 0) "-" else "", @abs(value) });
    if (value > 0) {
        const n: u32 = @intCast(value);
        const upper = std.ascii.startsWithIgnoreCase(style, "upper-");
        if (upper or std.ascii.startsWithIgnoreCase(style, "lower-")) {
            const kind = style["upper-".len..];
            if (is(kind, "roman") and n < 4000) return addRoman(a, out, n, upper);
            if (is(kind, "alpha") or is(kind, "latin")) return addAlphabetic(a, out, n, if (upper) 'A' else 'a', 26);
            // The last form of sigma has no value.
            if (is(kind, "greek") and !upper) return addAlphabetic(a, out, n, 0x3B1, 24);
            if (is(kind, "armenian") and n <= armenian.max) return addLetters(a, out, n, armenian.first, if (upper) 0 else 0x30);
        }
        if (is(style, "armenian") and n <= armenian.max) return addLetters(a, out, n, armenian.first, 0);
        if (is(style, "georgian") and n <= georgian.max) return addLetters(a, out, n, georgian.first, 0);
    }
    return out.print(a, "{d}", .{value});
}

fn addRoman(a: Allocator, out: *std.ArrayList(u8), value: u32, upper: bool) Allocator.Error!void {
    var left = value;
    for (roman) |weight| while (left >= weight[0]) {
        for (weight[1]) |c| try out.append(a, if (upper) std.ascii.toUpper(c) else c);
        left -= weight[0];
    };
}

fn addAlphabetic(a: Allocator, out: *std.ArrayList(u8), value: u32, first: u21, count: u32) Allocator.Error!void {
    var letters: [8]u21 = undefined;
    var at = letters.len;
    var left = value;
    while (left > 0) {
        left -= 1;
        at -= 1;
        letters[at] = first + @as(u21, @intCast(left % count));
        if (first == 0x3B1 and left % count > 16) letters[at] += 1;
        left /= count;
    }
    for (letters[at..]) |letter| try addCodepoint(a, out, letter);
}

fn addLetters(a: Allocator, out: *std.ArrayList(u8), value: u32, letters: []const u21, shift: u21) Allocator.Error!void {
    var power: u32 = 10_000;
    var rank: usize = 4;
    while (true) {
        const digit = value / power % 10;
        if (digit > 0) try addCodepoint(a, out, letters[9 * rank + digit - 1] + shift);
        if (rank == 0) return;
        power /= 10;
        rank -= 1;
    }
}

fn addCodepoint(a: Allocator, out: *std.ArrayList(u8), codepoint: u21) Allocator.Error!void {
    var buf: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(codepoint, &buf) catch return;
    try out.appendSlice(a, buf[0..len]);
}

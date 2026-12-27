//! Names of hosts outside of ASCII, as UTS #46 writes them for the network: `xn--` and Punycode.
//!
//! Its table of characters is not here. What it says follows from the normalization, the letter case
//! and the categories of Unicode for nearly all characters; which way a script runs and how its
//! letters join is judged by the script. A name that is in doubt is refused.

const std = @import("std");
const string = @import("../value/string.zig");
const unicode = @import("../unicode.zig");

const Allocator = std.mem.Allocator;
const Char = unicode.Char;
const Chars = std.ArrayListUnmanaged(Char);
const Text = std.ArrayListUnmanaged(u8);

pub const Error = error{ OutOfMemory, InvalidUrl };

/// Longer names outside of ASCII are refused, as the work grows with the square of their length.
/// The network takes 253 bytes.
pub const max_bytes = 1024;

const zwnj = 0x200C;
const zwj = 0x200D;

/// "Domain to ASCII", not strict.
pub fn toAscii(arena: Allocator, domain: []const u8) Error![]const u8 {
    if (string.asciiLen(domain) == domain.len) return try std.ascii.allocLowerString(arena, domain);
    if (domain.len > max_bytes) return error.InvalidUrl;
    const chars = try mapped(arena, domain);
    var out: Text = .empty;
    var start: usize = 0;
    while (true) {
        const end = for (chars[start..], start..) |c, i| {
            if (c.cp == '.') break i;
        } else chars.len;
        try appendLabel(arena, &out, chars[start..end]);
        if (end == chars.len) return out.items;
        try out.append(arena, '.');
        start = end + 1;
    }
}

/// The characters of `text` in the form in which names are compared.
fn mapped(arena: Allocator, text: []const u8) Error![]Char {
    var out: Chars = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const step = string.decode(text[i..]);
        i += step.len;
        const cp = step.cp orelse return error.InvalidUrl;
        if (isIgnored(cp)) continue;
        if (cp == 0x1E9E) {
            try out.append(arena, .{ .cp = 0xDF, .class = 0 });
            continue;
        }
        var parts: Chars = .empty;
        try unicode.decompose(arena, &parts, cp, true);
        for (parts.items) |part| {
            // Such as "1." in one character, which would divide the name where nobody sees it.
            if (part.cp == '.' and parts.items.len > 1) return error.InvalidUrl;
            if (isIgnored(part.cp)) continue;
            try unicode.decompose(arena, &out, if (part.cp == 0x3002) '.' else unicode.mapped(part.cp, .lower), true);
        }
    }
    unicode.reorder(out.items);
    return out.items[0..unicode.compose(out.items)];
}

fn isIgnored(cp: u21) bool {
    return switch (cp) {
        0xAD, 0x34F, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x180B...0x180F, 0x200B, 0x2060...0x2064, 0x206A...0x206F, 0x3164, 0xFE00...0xFE0F, 0xFEFF, 0xFFA0, 0xE0100...0xE01EF => true,
        else => false,
    };
}

fn appendLabel(arena: Allocator, out: *Text, label: []const Char) Error!void {
    const is_ascii = for (label) |c| {
        if (c.cp >= 0x80) break false;
    } else true;
    const has_prefix = label.len >= 4 and label[0].cp == 'x' and label[1].cp == 'n' and label[2].cp == '-' and label[3].cp == '-';
    if (has_prefix) {
        if (!is_ascii) return error.InvalidUrl;
        try checkEncoded(arena, label[4..]);
    } else if (!is_ascii) {
        try check(label);
        try out.appendSlice(arena, "xn--");
        return encode(arena, out, label);
    }
    for (label) |c| try out.append(arena, @intCast(c.cp));
}

/// What was encoded before has to be a name that would have been encoded.
fn checkEncoded(arena: Allocator, digits: []const Char) Error!void {
    const chars = try decode(arena, digits);
    var text: Text = .empty;
    var is_ascii = true;
    for (chars) |c| {
        if (c.cp >= 0x80) is_ascii = false;
        try string.appendCodePoint(arena, &text, c.cp);
    }
    if (is_ascii) return error.InvalidUrl;
    const again = try mapped(arena, text.items);
    if (again.len != chars.len) return error.InvalidUrl;
    for (chars, again) |a, b| if (a.cp != b.cp) return error.InvalidUrl;
    try check(again);
}

const marks = unicode.Category("M");
const letters = unicode.Category("L");
const others = unicode.Category("C");
const separators = unicode.Category("Z");

/// The "validity criteria" of a label.
fn check(label: []const Char) Error!void {
    if (marks.has(label[0].cp)) return error.InvalidUrl;
    var runs_left = false;
    var runs_right = false;
    for (label, 0..) |c, i| {
        if (c.cp == zwnj or c.cp == zwj) {
            if (!isJoinerAllowed(label, i)) return error.InvalidUrl;
            continue;
        }
        if (c.cp < 0x80) {
            // The host parser looks at these once the name is complete.
        } else if (others.has(c.cp) or separators.has(c.cp) or c.cp == '.' or c.cp == 0xFFFC or c.cp == 0xFFFD or (c.cp >= 0x2FF0 and c.cp <= 0x2FFF)) {
            return error.InvalidUrl;
        }
        if (isRightToLeft(c.cp)) {
            if (letters.has(c.cp) or c.cp == 0x5BE) runs_left = true;
        } else if (letters.has(c.cp)) runs_right = true;
    }
    if (runs_left and (runs_right or (!isRightToLeft(label[0].cp)))) return error.InvalidUrl;
}

/// After the sign that joins letters of India, and between letters of a script that is joined.
fn isJoinerAllowed(label: []const Char, i: usize) bool {
    if (i == 0) return false;
    if (label[i - 1].class == 9) return true;
    if (label[i].cp == zwj) return false;
    return i + 1 < label.len and isJoined(label[i - 1].cp) and isJoined(label[i + 1].cp);
}

fn isJoined(cp: u21) bool {
    return switch (cp) {
        0x620...0x64A, 0x66E...0x6D3, 0x6FA...0x6FC, 0x710...0x72F, 0x74D...0x77F, 0x8A0...0x8C7 => true,
        else => false,
    };
}

fn isRightToLeft(cp: u21) bool {
    return switch (cp) {
        0x590...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF => true,
        else => false,
    };
}

// Punycode, RFC 3492.

const base = 36;
const t_min = 1;
const t_max = 26;
const first_bias = 72;
const first_n = 128;

fn adapt(delta: u32, count: u32, is_first: bool) u32 {
    var left = delta / @as(u32, if (is_first) 700 else 2);
    left += left / count;
    var k: u32 = 0;
    while (left > (base - t_min) * t_max / 2) : (k += base) left /= base - t_min;
    return k + (base - t_min + 1) * left / (left + 38);
}

fn threshold(k: u32, bias: u32) u32 {
    return if (k <= bias) t_min else @min(k - bias, t_max);
}

fn digit(n: u32) u8 {
    return @intCast(if (n < 26) 'a' + n else '0' + n - 26);
}

fn encode(arena: Allocator, out: *Text, label: []const Char) error{OutOfMemory}!void {
    var done: u32 = 0;
    for (label) |c| if (c.cp < 0x80) {
        try out.append(arena, @intCast(c.cp));
        done += 1;
    };
    const plain = done;
    if (plain > 0) try out.append(arena, '-');
    var n: u32 = first_n;
    var delta: u32 = 0;
    var bias: u32 = first_bias;
    while (done < label.len) {
        var next: u32 = std.math.maxInt(u32);
        for (label) |c| if (c.cp >= n) {
            next = @min(next, c.cp);
        };
        // At most `max_bytes` characters, so that this stays small enough.
        delta += (next - n) * (done + 1);
        n = next;
        for (label) |c| {
            if (c.cp < n) delta += 1;
            if (c.cp != n) continue;
            var q = delta;
            var k: u32 = base;
            while (true) : (k += base) {
                const t = threshold(k, bias);
                if (q < t) break;
                try out.append(arena, digit(t + (q - t) % (base - t)));
                q = (q - t) / (base - t);
            }
            try out.append(arena, digit(q));
            bias = adapt(delta, done + 1, done == plain);
            delta = 0;
            done += 1;
        }
        delta += 1;
        n += 1;
    }
}

fn decode(arena: Allocator, digits: []const Char) Error![]const Char {
    var out: Chars = .empty;
    var i: usize = 0;
    for (digits, 0..) |c, at| if (c.cp == '-') {
        i = at + 1;
    };
    if (i > 0) try out.appendSlice(arena, digits[0 .. i - 1]);
    var n: u32 = first_n;
    var place: u32 = 0;
    var bias: u32 = first_bias;
    while (i < digits.len) {
        const before = place;
        var weight: u32 = 1;
        var k: u32 = base;
        while (true) : (k += base) {
            if (i == digits.len) return error.InvalidUrl;
            const value: u32 = switch (digits[i].cp) {
                'a'...'z' => |c| c - 'a',
                '0'...'9' => |c| c - '0' + 26,
                else => return error.InvalidUrl,
            };
            i += 1;
            place = std.math.add(u32, place, std.math.mul(u32, value, weight) catch return error.InvalidUrl) catch return error.InvalidUrl;
            const t = threshold(k, bias);
            if (value < t) break;
            weight = std.math.mul(u32, weight, base - t) catch return error.InvalidUrl;
        }
        const count: u32 = @intCast(out.items.len + 1);
        bias = adapt(place - before, count, before == 0);
        n = std.math.add(u32, n, place / count) catch return error.InvalidUrl;
        if (n > 0x10FFFF or (n >= 0xD800 and n < 0xE000)) return error.InvalidUrl;
        place %= count;
        try out.insert(arena, place, .{ .cp = @intCast(n), .class = unicode.combiningClass(@intCast(n)) });
        place += 1;
    }
    return out.items;
}

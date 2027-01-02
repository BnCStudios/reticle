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
    if (string.asciiLen(domain) == domain.len) {
        const lower = try std.ascii.allocLowerString(arena, domain);
        var labels = std.mem.splitScalar(u8, lower, '.');
        while (labels.next()) |label| {
            if (std.mem.startsWith(u8, label, "xn--")) {
                if (label.len > max_bytes) return error.InvalidUrl;
                _ = try checkEncoded(arena, try mapped(arena, label[4..]));
            }
        }
        return lower;
    }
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
        // A compatibility decomposition must not create a label separator.
        if (cp == 0xFE12) return error.InvalidUrl;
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
        0xAD, 0x34F, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x180B...0x180F, 0x200B, 0x2060...0x2064, 0x206A...0x206F, 0x3164, 0xFE00...0xFE0F, 0xFEFF, 0xFFA0, 0x1D173...0x1D17A, 0xE0100...0xE01EF => true,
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
        _ = try checkEncoded(arena, label[4..]);
    } else if (!is_ascii) {
        try check(label);
        try out.appendSlice(arena, "xn--");
        return encode(arena, out, label);
    }
    for (label) |c| try out.append(arena, @intCast(c.cp));
}

/// What was encoded before has to be a name that would have been encoded.
fn checkEncoded(arena: Allocator, digits: []const Char) Error![]const u8 {
    if (digits.len == 0) return error.InvalidUrl;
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
    return text.items;
}

/// Return validated Unicode labels for display, preserving empty labels.
pub fn toUnicode(arena: Allocator, domain: []const u8) Error![]const u8 {
    const ascii = try toAscii(arena, domain);
    var labels = std.mem.splitScalar(u8, ascii, '.');
    var out: Text = .empty;
    while (labels.next()) |label| {
        if (std.mem.startsWith(u8, label, "xn--")) {
            try out.appendSlice(arena, try checkEncoded(arena, try mapped(arena, label[4..])));
        } else try out.appendSlice(arena, label);
        if (labels.peek() != null) try out.append(arena, '.');
    }
    return out.items;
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
    var before = i;
    var after = i + 1;
    while (before > 0 and marks.has(label[before - 1].cp)) before -= 1;
    while (after < label.len and marks.has(label[after].cp)) after += 1;
    return before > 0 and after < label.len and isJoined(label[before - 1].cp, .left) and isJoined(label[after].cp, .right);
}

// Unicode 17 DerivedJoiningType.txt, L, R and D for the ContextJ rule.
fn isJoined(cp: u21, side: enum { left, right }) bool {
    return switch (cp) {
        0xA872, 0x10ACD, 0x10AD7, 0x10D00, 0x10FCB => side == .left,
        0x0622...0x0625, 0x0627, 0x0629, 0x062F...0x0632, 0x0648, 0x0671...0x0673, 0x0675...0x0677, 0x0688...0x0699, 0x06C0, 0x06C3...0x06CB, 0x06CD, 0x06CF, 0x06D2...0x06D3, 0x06D5, 0x06EE...0x06EF, 0x0710, 0x0715...0x0719, 0x071E, 0x0728, 0x072A, 0x072C, 0x072F, 0x074D, 0x0759...0x075B, 0x076B...0x076C, 0x0771, 0x0773...0x0774, 0x0778...0x0779, 0x0840, 0x0846...0x0847, 0x0849, 0x0854, 0x0856...0x0858, 0x0867, 0x0869...0x086A, 0x0870...0x0882, 0x088E, 0x08AA...0x08AC, 0x08AE, 0x08B1...0x08B2, 0x08B9, 0x10AC5, 0x10AC7, 0x10AC9...0x10ACA, 0x10ACE...0x10AD2, 0x10ADD, 0x10AE1, 0x10AE4, 0x10AEF, 0x10B81, 0x10B83...0x10B85, 0x10B89, 0x10B8C, 0x10B8E...0x10B8F, 0x10B91, 0x10BA9...0x10BAC, 0x10D22, 0x10EC2, 0x10F33, 0x10F54, 0x10F74...0x10F75, 0x10FB4...0x10FB6, 0x10FB9...0x10FBA, 0x10FBD, 0x10FC2...0x10FC3, 0x10FC9 => side == .right,
        0x0620, 0x0626, 0x0628, 0x062A...0x062E, 0x0633...0x063F, 0x0641...0x0647, 0x0649...0x064A, 0x066E...0x066F, 0x0678...0x0687, 0x069A...0x06BF, 0x06C1...0x06C2, 0x06CC, 0x06CE, 0x06D0...0x06D1, 0x06FA...0x06FC, 0x06FF, 0x0712...0x0714, 0x071A...0x071D, 0x071F...0x0727, 0x0729, 0x072B, 0x072D...0x072E, 0x074E...0x0758, 0x075C...0x076A, 0x076D...0x0770, 0x0772, 0x0775...0x0777, 0x077A...0x077F, 0x07CA...0x07EA, 0x0841...0x0845, 0x0848, 0x084A...0x0853, 0x0855, 0x0860, 0x0862...0x0865, 0x0868, 0x0886, 0x0889...0x088D, 0x088F, 0x08A0...0x08A9, 0x08AF...0x08B0, 0x08B3...0x08B8, 0x08BA...0x08C8, 0x1807, 0x1820...0x1842, 0x1843, 0x1844...0x1878, 0x1887...0x18A8, 0x18AA, 0xA840...0xA871, 0x10AC0...0x10AC4, 0x10AD3...0x10AD6, 0x10AD8...0x10ADC, 0x10ADE...0x10AE0, 0x10AEB...0x10AEE, 0x10B80, 0x10B82, 0x10B86...0x10B88, 0x10B8A...0x10B8B, 0x10B8D, 0x10B90, 0x10BAD...0x10BAE, 0x10D01...0x10D21, 0x10D23, 0x10EC3...0x10EC4, 0x10EC6...0x10EC7, 0x10F30...0x10F32, 0x10F34...0x10F44, 0x10F51...0x10F53, 0x10F70...0x10F73, 0x10F76...0x10F81, 0x10FB0, 0x10FB2...0x10FB3, 0x10FB8, 0x10FBB...0x10FBC, 0x10FBE...0x10FBF, 0x10FC1, 0x10FC4, 0x10FCA, 0x1E900...0x1E943 => true,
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
    if (i == 1) return error.InvalidUrl;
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

test "RFC 3492 and UTS 46 round trips and invalid A-labels" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const plain = "b\u{fc}cher.ma\u{f1}ana.\u{4f8b}\u{3048}.";
    const ascii = "xn--bcher-kva.xn--maana-pta.xn--r8jz45g.";
    try std.testing.expectEqualStrings(ascii, try toAscii(arena, plain));
    try std.testing.expectEqualStrings(plain, try toUnicode(arena, ascii));
    for ([_][]const u8{ "xn--", "xn--abc-", "XN--a", "xn---zca", "xn--999999999999", "a\u{200c}b", "\u{fe12}" }) |bad| {
        try std.testing.expectError(error.InvalidUrl, toAscii(arena, bad));
    }
}

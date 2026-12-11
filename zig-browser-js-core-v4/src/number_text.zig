//! Pure ECMAScript numeric text conversion and binary64 rounding.
//! The VM owns observable coercion, string capacity and exceptions.
const std = @import("std");

pub fn radixBits(prefix_byte: u8) ?u3 {
    return switch (prefix_byte) {
        'b', 'B' => 1,
        'o', 'O' => 3,
        'x', 'X' => 4,
        else => null,
    };
}

pub fn digitForRadix(c: u8, radix: u8) ?u8 {
    return std.fmt.charToDigit(c, radix) catch null;
}

// A Number integer literal denotes the mathematical integer rounded once to
// binary64. Using f64 multiply/add for each digit would double-round past 53
// significant bits. Keep the significand plus guard and sticky bits instead.
pub fn parseRadix(bytes: []const u8) f64 {
    return parseIntegerRadix(bytes[2..], radixBits(bytes[1]).?);
}

pub fn parseIntegerRadix(bytes: []const u8, bits: u3) f64 {
    const radix = @as(u8, 1) << bits;
    var count: usize = 0;
    var mantissa: u64 = 0;
    var guard = false;
    var sticky = false;
    for (bytes) |c| {
        if (c == '_') continue;
        const digit = digitForRadix(c, radix).?;
        var shift = bits;
        while (shift > 0) {
            shift -= 1;
            const bit = (digit >> shift) & 1;
            if (count == 0 and bit == 0) continue;
            count += 1;
            if (count <= 53) {
                mantissa = mantissa * 2 + bit;
            } else if (count == 54) {
                guard = bit != 0;
            } else if (bit != 0) {
                sticky = true;
            }
        }
    }
    if (count <= 53) return @floatFromInt(mantissa);
    var exponent = count - 1;
    if (guard and (sticky or mantissa & 1 != 0)) {
        mantissa += 1;
        if (mantissa == @as(u64, 1) << 53) {
            exponent += 1;
            mantissa >>= 1;
        }
    }
    if (exponent > 1023) return std.math.inf(f64);
    return @bitCast((@as(u64, @intCast(exponent + 1023)) << 52) | (mantissa & ((@as(u64, 1) << 52) - 1)));
}

pub fn spaceWidth(bytes: []const u8) usize {
    if (bytes.len == 0) return 0;
    switch (bytes[0]) {
        0x09...0x0d, ' ' => return 1,
        0xc2 => if (bytes.len >= 2 and bytes[1] == 0xa0) return 2,
        0xe1 => if (bytes.len >= 3 and bytes[1] == 0x9a and bytes[2] == 0x80) return 3,
        0xe2 => if (bytes.len >= 3 and ((bytes[1] == 0x80 and
            (bytes[2] >= 0x80 and bytes[2] <= 0x8a or bytes[2] == 0xa8 or bytes[2] == 0xa9 or bytes[2] == 0xaf)) or
            (bytes[1] == 0x81 and bytes[2] == 0x9f))) return 3,
        0xe3 => if (bytes.len >= 3 and bytes[1] == 0x80 and bytes[2] == 0x80) return 3,
        0xef => if (bytes.len >= 3 and bytes[1] == 0xbb and bytes[2] == 0xbf) return 3,
        else => {},
    }
    return 0;
}

pub fn trimStart(bytes: []const u8) []const u8 {
    var left: usize = 0;
    while (left < bytes.len) {
        const n = spaceWidth(bytes[left..]);
        if (n == 0) break;
        left += n;
    }
    return bytes[left..];
}

pub fn trimNumber(bytes: []const u8) []const u8 {
    return trimEnd(trimStart(bytes));
}

pub fn trimEnd(left: []const u8) []const u8 {
    var end = left.len;
    while (end > 0) {
        var start = end - 1;
        while (start > 0 and left[start] & 0xc0 == 0x80) start -= 1;
        if (spaceWidth(left[start..end]) != end - start) break;
        end = start;
    }
    return left[0..end];
}

fn leadingDigits(bytes: []const u8, from: usize) usize {
    var i = from;
    while (i < bytes.len and std.ascii.isDigit(bytes[i])) : (i += 1) {}
    return i;
}

pub fn decimalPrefix(bytes: []const u8) usize {
    var i: usize = if (bytes.len > 0 and (bytes[0] == '-' or bytes[0] == '+')) 1 else 0;
    if (std.mem.startsWith(u8, bytes[i..], "Infinity")) return i + "Infinity".len;
    const whole = leadingDigits(bytes, i);
    var has_digit = whole != i;
    i = whole;
    if (i < bytes.len and bytes[i] == '.') {
        i += 1;
        const fraction = leadingDigits(bytes, i);
        has_digit = has_digit or fraction != i;
        i = fraction;
    }
    if (!has_digit) return 0;
    if (i < bytes.len and (bytes[i] == 'e' or bytes[i] == 'E')) {
        var j = i + 1;
        if (j < bytes.len and (bytes[j] == '+' or bytes[j] == '-')) j += 1;
        const exponent = leadingDigits(bytes, j);
        if (exponent != j) i = exponent;
    }
    return i;
}

pub fn floatFromText(bytes: []const u8) f64 {
    return std.fmt.parseFloat(f64, bytes) catch std.math.nan(f64);
}

pub fn numberFromString(raw: []const u8) f64 {
    const bytes = trimNumber(raw);
    if (bytes.len == 0) return 0;
    if (bytes.len > 2 and bytes[0] == '0') {
        if (radixBits(bytes[1])) |bits| {
            const radix = @as(u8, 1) << bits;
            for (bytes[2..]) |c| if (digitForRadix(c, radix) == null) return std.math.nan(f64);
            return parseRadix(bytes);
        }
    }
    if (decimalPrefix(bytes) != bytes.len) return std.math.nan(f64);
    return floatFromText(bytes);
}

pub fn toInt32(value: f64) i32 {
    if (!std.math.isFinite(value) or value == 0) return 0;
    const residue = @mod(@trunc(value), 4294967296.0);
    const bits: u32 = @intFromFloat(residue);
    return @bitCast(bits);
}

pub fn parseInteger(comptime max_string: usize, input: []const u8, default_radix: i32) f64 {
    const raw = trimStart(input);
    var i: usize = 0;
    var negative = false;
    if (raw.len > 0 and (raw[0] == '-' or raw[0] == '+')) {
        negative = raw[0] == '-';
        i += 1;
    }
    var radix: u8 = 10;
    if (default_radix != 0) {
        if (default_radix < 2 or default_radix > 36) return std.math.nan(f64);
        radix = @intCast(default_radix);
    }
    if ((default_radix == 0 or radix == 16) and raw.len - i >= 2 and raw[i] == '0' and
        (raw[i + 1] == 'x' or raw[i + 1] == 'X'))
    {
        radix = 16;
        i += 2;
    }
    const first = i;
    // Parse into bounded, little-endian limbs and round just once. A
    // per-digit float accumulator loses low bits before its final round.
    const max_limbs = (max_string * 6 + 63) / 64;
    var words: [max_limbs]u64 = @splat(0);
    var used: usize = 1;
    while (i < raw.len) : (i += 1) {
        var carry: u64 = digitForRadix(raw[i], radix) orelse break;
        for (words[0..used]) |*word| {
            const product: u128 = @as(u128, word.*) * radix + carry;
            word.* = @truncate(product);
            carry = @truncate(product >> 64);
        }
        if (carry != 0) {
            if (used == words.len) return if (negative) -std.math.inf(f64) else std.math.inf(f64);
            words[used] = carry;
            used += 1;
        }
    }
    if (i == first) return std.math.nan(f64);
    const rounded = integerAsNumber(words[0..used]);
    return if (negative) -rounded else rounded;
}

fn integerAsNumber(words: []const u64) f64 {
    const bits = (words.len - 1) * 64 + 64 - @clz(words[words.len - 1]);
    if (bits <= 53) return @floatFromInt(words[0]);
    var exponent = bits - 1;
    if (exponent > 1023) return std.math.inf(f64);
    const low = bits - 53;
    const word = low / 64;
    const offset: u6 = @intCast(low % 64);
    var mantissa = words[word] >> offset;
    if (offset != 0 and word + 1 < words.len) {
        mantissa |= words[word + 1] << @as(u6, @intCast(64 - @as(u7, offset)));
    }
    const guard_position = low - 1;
    const guard_word = guard_position / 64;
    const guard = @as(u64, 1) << @as(u6, @intCast(guard_position % 64));
    var sticky = words[guard_word] & (guard - 1) != 0;
    for (words[0..guard_word]) |w| sticky = sticky or w != 0;
    if ((words[guard_word] & guard) != 0 and (sticky or mantissa & 1 != 0)) {
        mantissa += 1;
        if (mantissa == @as(u64, 1) << 53) {
            exponent += 1;
            mantissa >>= 1;
        }
    }
    if (exponent > 1023) return std.math.inf(f64);
    return @bitCast((@as(u64, @intCast(exponent + 1023)) << 52) | (mantissa & ((@as(u64, 1) << 52) - 1)));
}
test "numeric String conversion differs from parseFloat prefix and the lexer radix path" {
    try std.testing.expectEqual(@as(f64, 16), numberFromString("\xef\xbb\xbf0x10\xc2\xa0"));
    try std.testing.expect(std.math.isNan(numberFromString("0x1_0")));
    try std.testing.expectEqual(@as(f64, 16), parseRadix("0x1_0"));
    try std.testing.expect(std.math.isNan(numberFromString("1e+")));
    try std.testing.expectEqual(@as(usize, 1), decimalPrefix("1e+"));
    try std.testing.expectEqual(@as(usize, 9), decimalPrefix("-Infinity extra"));
    try std.testing.expectEqual(@as(u64, 0x8000_0000_0000_0000), @as(u64, @bitCast(parseInteger(1024, "-0x", 10))));
}

test "numeric integer rounding and 32-bit residues preserve historical binary64 semantics" {
    try std.testing.expectEqual(@as(f64, 9007199254740992), parseInteger(1024, "9007199254740993!", 10));
    try std.testing.expectEqual(@as(f64, 9007199254740996), parseInteger(1024, "9007199254740995!", 10));
    try std.testing.expect(std.math.isNan(parseInteger(1024, "11", 1)));
    try std.testing.expectEqual(@as(i32, -1), toInt32(4294967295));
    try std.testing.expectEqual(@as(i32, -1), toInt32(-1.9));
}

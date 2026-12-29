//! Bounded arbitrary-precision signed integer (`BigInt`) arithmetic for JS.
//!
//! Representation: sign-magnitude with little-endian `u64` limbs.
//! Invariants:
//! - No trailing zero limbs (`limbs.len == 0 or limbs[limbs.len - 1] != 0`).
//! - Zero is canonical (`limbs.len == 0 and negative == false`).
//! - All operations enforce `max_limbs` strictly to prevent memory/CPU DoS.

const std = @import("std");

pub const default_max_limbs: usize = 64; // 4096 bits (~1233 decimal digits)

pub const BigIntError = error{
    OutOfMemory,
    BigIntLimitExceeded,
    DivisionByZero,
    NegativeExponent,
    InvalidSyntax,
    InvalidRadix,
    RangeError,
};

pub const JsBigInt = struct {
    negative: bool = false,
    limbs: []u64 = &.{},

    pub fn isZero(self: *const JsBigInt) bool {
        return self.limbs.len == 0;
    }

    pub fn bitLength(self: *const JsBigInt) usize {
        if (self.limbs.len == 0) return 0;
        const top = self.limbs[self.limbs.len - 1];
        const top_bits: usize = 64 - @as(usize, @clz(top));
        return (self.limbs.len - 1) * 64 + top_bits;
    }

    pub fn toI64Sat(self: *const JsBigInt) ?i64 {
        if (self.limbs.len == 0) return 0;
        if (self.limbs.len > 1) return null;
        const mag = self.limbs[0];
        if (!self.negative) {
            if (mag > @as(u64, std.math.maxInt(i64))) return null;
            return @intCast(mag);
        } else {
            const min_mag: u64 = @as(u64, 1) << 63;
            if (mag > min_mag) return null;
            if (mag == min_mag) return std.math.minInt(i64);
            return -@as(i64, @intCast(mag));
        }
    }

    pub fn toU64Checked(self: *const JsBigInt) ?u64 {
        if (self.negative) return null;
        if (self.limbs.len == 0) return 0;
        if (self.limbs.len > 1) return null;
        return self.limbs[0];
    }

    /// The value modulo 2^64.
    pub fn lowBits(self: *const JsBigInt) u64 {
        if (self.isZero()) return 0;
        return if (self.negative) 0 -% self.limbs[0] else self.limbs[0];
    }

    pub fn toF64(self: *const JsBigInt) f64 {
        if (self.limbs.len == 0) return 0.0;
        const bits = self.bitLength();
        if (bits > 1024) {
            return if (self.negative) -std.math.inf(f64) else std.math.inf(f64);
        }
        const mag: f64 = if (self.limbs.len == 1) @floatFromInt(self.limbs[0]) else blk: {
            // Round exactly once: take the 64 most significant bits, fold every
            // discarded bit into the lowest one (far below the f64 round bit),
            // convert, then scale by a power of two, which is exact or overflows
            // to infinity.
            const shift = bits - 64;
            const word = shift / 64;
            const bit: u6 = @intCast(shift % 64);
            var top = self.limbs[word] >> bit;
            var sticky = false;
            if (bit != 0) {
                top |= self.limbs[word + 1] << @intCast(@as(u7, 64) - bit);
                sticky = (self.limbs[word] & ((@as(u64, 1) << bit) - 1)) != 0;
            }
            for (self.limbs[0..word]) |l| sticky = sticky or l != 0;
            if (sticky) top |= 1;
            const scale: f64 = @bitCast((@as(u64, shift) + 1023) << 52);
            break :blk @as(f64, @floatFromInt(top)) * scale;
        };
        return if (self.negative) -mag else mag;
    }
};

pub const one = JsBigInt{ .limbs = @constCast(&[_]u64{1}) };

fn trimLen(limbs: []const u64) usize {
    var len = limbs.len;
    while (len > 0 and limbs[len - 1] == 0) : (len -= 1) {}
    return len;
}

pub fn makeFromSlice(alloc: std.mem.Allocator, negative: bool, raw_limbs: []const u64, max_limbs: usize) BigIntError!*JsBigInt {
    const len = trimLen(raw_limbs);
    if (len > max_limbs) return error.BigIntLimitExceeded;
    const bi = try alloc.create(JsBigInt);
    errdefer alloc.destroy(bi);
    if (len == 0) {
        bi.* = .{ .negative = false, .limbs = &.{} };
        return bi;
    }
    const duped = try alloc.dupe(u64, raw_limbs[0..len]);
    bi.* = .{ .negative = negative, .limbs = duped };
    return bi;
}

pub fn zero(alloc: std.mem.Allocator) BigIntError!*JsBigInt {
    const bi = try alloc.create(JsBigInt);
    bi.* = .{ .negative = false, .limbs = &.{} };
    return bi;
}

pub fn fromU64(alloc: std.mem.Allocator, v: u64) BigIntError!*JsBigInt {
    if (v == 0) return zero(alloc);
    const limbs = try alloc.alloc(u64, 1);
    errdefer alloc.free(limbs);
    limbs[0] = v;
    const bi = try alloc.create(JsBigInt);
    bi.* = .{ .negative = false, .limbs = limbs };
    return bi;
}

pub fn fromI64(alloc: std.mem.Allocator, v: i64) BigIntError!*JsBigInt {
    if (v == 0) return zero(alloc);
    const is_neg = v < 0;
    const mag: u64 = if (v == std.math.minInt(i64))
        (@as(u64, 1) << 63)
    else if (is_neg)
        @intCast(-v)
    else
        @intCast(v);
    const limbs = try alloc.alloc(u64, 1);
    errdefer alloc.free(limbs);
    limbs[0] = mag;
    const bi = try alloc.create(JsBigInt);
    bi.* = .{ .negative = is_neg, .limbs = limbs };
    return bi;
}

pub fn fromF64(alloc: std.mem.Allocator, num: f64, max_limbs: usize) BigIntError!*JsBigInt {
    if (std.math.isNan(num) or std.math.isInf(num) or @trunc(num) != num) {
        return error.RangeError;
    }
    if (num == 0.0) return zero(alloc);
    const bits: u64 = @bitCast(num);
    const negative = (bits >> 63) != 0;
    const biased_exp: i32 = @intCast((bits >> 52) & 0x7FF);
    const exp: i32 = biased_exp - 1023;
    const mantissa: u64 = (bits & ((@as(u64, 1) << 52) - 1)) | (@as(u64, 1) << 52);

    if (exp < 52) {
        const shift: u6 = @intCast(52 - exp);
        const val = mantissa >> shift;
        if (val == 0) return zero(alloc);
        const limbs = try alloc.alloc(u64, 1);
        errdefer alloc.free(limbs);
        limbs[0] = val;
        const bi = try alloc.create(JsBigInt);
        bi.* = .{ .negative = negative, .limbs = limbs };
        return bi;
    }

    const left_shift: usize = @intCast(exp - 52);
    const total_bits = 53 + left_shift;
    const num_limbs = (total_bits + 63) / 64;
    if (num_limbs > max_limbs) return error.BigIntLimitExceeded;

    const limbs = try alloc.alloc(u64, num_limbs);
    defer alloc.free(limbs);
    @memset(limbs, 0);
    const limb_shift = left_shift / 64;
    const bit_shift: u6 = @intCast(left_shift % 64);
    limbs[limb_shift] = mantissa << bit_shift;
    if (bit_shift != 0 and limb_shift + 1 < num_limbs) {
        const rev_shift: u6 = @intCast(@as(u7, 64) - bit_shift);
        limbs[limb_shift + 1] = mantissa >> rev_shift;
    }
    return makeFromSlice(alloc, negative, limbs, max_limbs);
}

fn digitValue(ch: u8) ?u64 {
    return switch (ch) {
        '0'...'9' => ch - '0',
        'a'...'z' => ch - 'a' + 10,
        'A'...'Z' => ch - 'A' + 10,
        else => null,
    };
}

fn parseUnsignedDigits(
    alloc: std.mem.Allocator,
    scratch_alloc: std.mem.Allocator,
    digits: []const u8,
    radix: u64,
    allow_underscores: bool,
    negative: bool,
    max_limbs: usize,
) BigIntError!*JsBigInt {
    if (digits.len == 0) return error.InvalidSyntax;

    // Validate the whole text first so malformed input is always a syntax error,
    // even when a valid prefix already exceeds the limb budget.
    var prev_underscore = false;
    for (digits, 0..) |ch, idx| {
        if (ch == '_') {
            if (!allow_underscores or idx == 0 or idx + 1 == digits.len or prev_underscore) {
                return error.InvalidSyntax;
            }
            prev_underscore = true;
            continue;
        }
        prev_underscore = false;
        const dv = digitValue(ch) orelse return error.InvalidSyntax;
        if (dv >= radix) return error.InvalidSyntax;
    }

    var buf: std.ArrayListUnmanaged(u64) = .empty;
    defer buf.deinit(scratch_alloc);
    for (digits) |ch| {
        const dv = digitValue(ch) orelse continue;
        var carry: u128 = dv;
        for (buf.items) |*limb| {
            const prod: u128 = @as(u128, limb.*) * @as(u128, radix) + carry;
            limb.* = @truncate(prod);
            carry = prod >> 64;
        }
        if (carry != 0) {
            if (buf.items.len >= max_limbs) return error.BigIntLimitExceeded;
            try buf.append(scratch_alloc, @truncate(carry));
        }
    }
    return makeFromSlice(alloc, negative, buf.items, max_limbs);
}

/// Parse a JS BigInt literal (e.g. `123n`, `0xffn`, `0o77n`, `0b1010n`, `1_000n`).
pub fn parseLiteral(
    alloc: std.mem.Allocator,
    scratch_alloc: std.mem.Allocator,
    raw: []const u8,
    max_limbs: usize,
) BigIntError!*JsBigInt {
    var s = raw;
    if (s.len > 0 and s[s.len - 1] == 'n') {
        s = s[0 .. s.len - 1];
    }
    if (s.len == 0) return error.InvalidSyntax;
    if (s.len >= 2 and s[0] == '0') {
        if (s[1] == 'x' or s[1] == 'X') {
            return parseUnsignedDigits(alloc, scratch_alloc, s[2..], 16, true, false, max_limbs);
        } else if (s[1] == 'o' or s[1] == 'O') {
            return parseUnsignedDigits(alloc, scratch_alloc, s[2..], 8, true, false, max_limbs);
        } else if (s[1] == 'b' or s[1] == 'B') {
            return parseUnsignedDigits(alloc, scratch_alloc, s[2..], 2, true, false, max_limbs);
        }
    }
    return parseUnsignedDigits(alloc, scratch_alloc, s, 10, true, false, max_limbs);
}

/// Byte length of the `StrWhiteSpaceChar` (ECMA-262 WhiteSpace or LineTerminator)
/// that `s` starts with, or 0.
pub fn whitespaceLen(s: []const u8) usize {
    if (s.len == 0) return 0;
    switch (s[0]) {
        '\t', '\n', 0x0b, 0x0c, '\r', ' ' => return 1,
        else => {},
    }
    // U+00A0
    if (s.len >= 2 and s[0] == 0xc2 and s[1] == 0xa0) return 2;
    if (s.len < 3) return 0;
    const cp: u32 = (@as(u32, s[0]) << 16) | (@as(u32, s[1]) << 8) | s[2];
    return switch (cp) {
        0xe19a80, // U+1680
        0xe28080...0xe2808a, // U+2000..U+200A
        0xe280a8, // U+2028
        0xe280a9, // U+2029
        0xe280af, // U+202F
        0xe2819f, // U+205F
        0xe38080, // U+3000
        0xefbbbf, // U+FEFF
        => 3,
        else => 0,
    };
}

/// Trim leading and trailing `StrWhiteSpaceChar`s from UTF-8 text.
pub fn trimWhitespace(text: []const u8) []const u8 {
    var s = text;
    while (true) {
        const n = whitespaceLen(s);
        if (n == 0) break;
        s = s[n..];
    }
    trailing: while (true) {
        for (1..4) |n| {
            if (n <= s.len and whitespaceLen(s[s.len - n ..]) == n) {
                s = s[0 .. s.len - n];
                continue :trailing;
            }
        }
        return s;
    }
}

/// Parse a JS string per `StringToBigInt` (ES2020 7.1.14).
pub fn parseString(
    alloc: std.mem.Allocator,
    scratch_alloc: std.mem.Allocator,
    text: []const u8,
    max_limbs: usize,
) BigIntError!*JsBigInt {
    const trimmed = trimWhitespace(text);
    if (trimmed.len == 0) return zero(alloc);

    if (trimmed.len >= 2 and trimmed[0] == '0') {
        if (trimmed[1] == 'x' or trimmed[1] == 'X') {
            return parseUnsignedDigits(alloc, scratch_alloc, trimmed[2..], 16, false, false, max_limbs);
        } else if (trimmed[1] == 'o' or trimmed[1] == 'O') {
            return parseUnsignedDigits(alloc, scratch_alloc, trimmed[2..], 8, false, false, max_limbs);
        } else if (trimmed[1] == 'b' or trimmed[1] == 'B') {
            return parseUnsignedDigits(alloc, scratch_alloc, trimmed[2..], 2, false, false, max_limbs);
        }
    }

    var negative = false;
    var rest = trimmed;
    if (rest[0] == '+') {
        rest = rest[1..];
    } else if (rest[0] == '-') {
        negative = true;
        rest = rest[1..];
    }
    return parseUnsignedDigits(alloc, scratch_alloc, rest, 10, false, negative, max_limbs);
}

pub fn toString(
    alloc: std.mem.Allocator,
    scratch_alloc: std.mem.Allocator,
    bi: *const JsBigInt,
    radix: u8,
) BigIntError![]u8 {
    if (radix < 2 or radix > 36) return error.InvalidRadix;
    if (bi.isZero()) {
        const s = try alloc.alloc(u8, 1);
        s[0] = '0';
        return s;
    }

    var work = try scratch_alloc.dupe(u64, bi.limbs);
    defer scratch_alloc.free(work);
    var work_len = work.len;

    var digits: std.ArrayListUnmanaged(u8) = .empty;
    defer digits.deinit(scratch_alloc);

    const r: u128 = radix;
    const alphabet = "0123456789abcdefghijklmnopqrstuvwxyz";

    while (work_len > 0) {
        var rem: u128 = 0;
        var i = work_len;
        while (i > 0) {
            i -= 1;
            const cur: u128 = (rem << 64) | @as(u128, work[i]);
            work[i] = @truncate(cur / r);
            rem = cur % r;
        }
        try digits.append(scratch_alloc, alphabet[@as(usize, @intCast(rem))]);
        while (work_len > 0 and work[work_len - 1] == 0) : (work_len -= 1) {}
    }

    const total_len = digits.items.len + @as(usize, if (bi.negative) 1 else 0);
    const out = try alloc.alloc(u8, total_len);
    var dst: usize = 0;
    if (bi.negative) {
        out[0] = '-';
        dst = 1;
    }
    var j = digits.items.len;
    while (j > 0) {
        j -= 1;
        out[dst] = digits.items[j];
        dst += 1;
    }
    return out;
}

pub fn cmpMag(a: []const u64, b: []const u64) std.math.Order {
    const al = trimLen(a);
    const bl = trimLen(b);
    if (al < bl) return .lt;
    if (al > bl) return .gt;
    var i = al;
    while (i > 0) {
        i -= 1;
        if (a[i] < b[i]) return .lt;
        if (a[i] > b[i]) return .gt;
    }
    return .eq;
}

pub fn cmp(a: *const JsBigInt, b: *const JsBigInt) std.math.Order {
    if (a.negative != b.negative) {
        return if (a.negative) .lt else .gt;
    }
    const mag_ord = cmpMag(a.limbs, b.limbs);
    if (!a.negative) return mag_ord;
    return switch (mag_ord) {
        .lt => .gt,
        .gt => .lt,
        .eq => .eq,
    };
}

pub fn eql(a: *const JsBigInt, b: *const JsBigInt) bool {
    return cmp(a, b) == .eq;
}

/// Exact comparison between a BigInt and an IEEE-754 `f64` per ES spec.
/// Returns `null` when `num` is `NaN`.
pub fn cmpWithF64(scratch_alloc: std.mem.Allocator, a: *const JsBigInt, num: f64) BigIntError!?std.math.Order {
    if (std.math.isNan(num)) return null;
    if (std.math.isInf(num)) {
        return if (num > 0) .lt else .gt;
    }
    if (num == 0.0) {
        if (a.isZero()) return .eq;
        return if (a.negative) .lt else .gt;
    }
    const num_neg = num < 0.0;
    if (a.isZero()) {
        return if (num_neg) .gt else .lt;
    }
    if (a.negative != num_neg) {
        return if (a.negative) .lt else .gt;
    }

    const floored = @floor(num);
    const is_int = floored == num;
    var arena = std.heap.ArenaAllocator.init(scratch_alloc);
    defer arena.deinit();
    // 17 limbs = 1088 bits > max f64 exponent (1024), so `fromF64` never hits limb limit.
    const f_bi = try fromF64(arena.allocator(), floored, 20);
    const ord = cmp(a, f_bi);
    if (is_int) return ord;
    // `num` is strictly between `floored` and `floored + 1`.
    return switch (ord) {
        .lt, .eq => .lt,
        .gt => .gt,
    };
}

pub fn neg(alloc: std.mem.Allocator, a: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (a.isZero()) return zero(alloc);
    return makeFromSlice(alloc, !a.negative, a.limbs, max_limbs);
}

fn addMag(scratch_alloc: std.mem.Allocator, a: []const u64, b: []const u64, max_limbs: usize) BigIntError![]u64 {
    const n = @max(a.len, b.len);
    if (n > max_limbs) return error.BigIntLimitExceeded;
    const out = try scratch_alloc.alloc(u64, n + 1);
    var carry: u128 = 0;
    for (0..n) |i| {
        const av: u128 = if (i < a.len) a[i] else 0;
        const bv: u128 = if (i < b.len) b[i] else 0;
        const sum = av + bv + carry;
        out[i] = @truncate(sum);
        carry = sum >> 64;
    }
    out[n] = @truncate(carry);
    const len = trimLen(out);
    if (len > max_limbs) {
        scratch_alloc.free(out);
        return error.BigIntLimitExceeded;
    }
    return out;
}

/// Assumes `a >= b` in magnitude.
fn subMag(scratch_alloc: std.mem.Allocator, a: []const u64, b: []const u64) BigIntError![]u64 {
    const out = try scratch_alloc.alloc(u64, a.len);
    var borrow: u128 = 0;
    for (0..a.len) |i| {
        const av: u128 = a[i];
        const bv: u128 = if (i < b.len) b[i] else 0;
        const sub_total = bv + borrow;
        if (av >= sub_total) {
            out[i] = @truncate(av - sub_total);
            borrow = 0;
        } else {
            out[i] = @truncate(((@as(u128, 1) << 64) + av) - sub_total);
            borrow = 1;
        }
    }
    return out;
}

pub fn add(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, b: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (a.isZero()) return makeFromSlice(alloc, b.negative, b.limbs, max_limbs);
    if (b.isZero()) return makeFromSlice(alloc, a.negative, a.limbs, max_limbs);
    if (a.negative == b.negative) {
        const tmp = try addMag(scratch_alloc, a.limbs, b.limbs, max_limbs);
        defer scratch_alloc.free(tmp);
        return makeFromSlice(alloc, a.negative, tmp, max_limbs);
    }
    switch (cmpMag(a.limbs, b.limbs)) {
        .eq => return zero(alloc),
        .gt => {
            const tmp = try subMag(scratch_alloc, a.limbs, b.limbs);
            defer scratch_alloc.free(tmp);
            return makeFromSlice(alloc, a.negative, tmp, max_limbs);
        },
        .lt => {
            const tmp = try subMag(scratch_alloc, b.limbs, a.limbs);
            defer scratch_alloc.free(tmp);
            return makeFromSlice(alloc, b.negative, tmp, max_limbs);
        },
    }
}

pub fn sub(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, b: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (b.isZero()) return makeFromSlice(alloc, a.negative, a.limbs, max_limbs);
    const neg_b = JsBigInt{ .negative = !b.negative, .limbs = b.limbs };
    return add(alloc, scratch_alloc, a, &neg_b, max_limbs);
}

pub fn mul(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, b: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (a.isZero() or b.isZero()) return zero(alloc);
    const max_bits = a.bitLength() + b.bitLength();
    if ((max_bits + 63) / 64 > max_limbs + 1) return error.BigIntLimitExceeded;

    const out_len = a.limbs.len + b.limbs.len;
    const out = try scratch_alloc.alloc(u64, out_len);
    defer scratch_alloc.free(out);
    @memset(out, 0);

    for (a.limbs, 0..) |al, i| {
        var carry: u128 = 0;
        for (b.limbs, 0..) |bl, j| {
            const prod: u128 = @as(u128, al) * @as(u128, bl) + @as(u128, out[i + j]) + carry;
            out[i + j] = @truncate(prod);
            carry = prod >> 64;
        }
        out[i + b.limbs.len] = @truncate(carry);
    }
    return makeFromSlice(alloc, a.negative != b.negative, out, max_limbs);
}

pub const DivRemResult = struct {
    quot: *JsBigInt,
    rem: *JsBigInt,
};

fn getBit(limbs: []const u64, bit_idx: usize) bool {
    const li = bit_idx / 64;
    if (li >= limbs.len) return false;
    const bi: u6 = @intCast(bit_idx % 64);
    return ((limbs[li] >> bi) & 1) != 0;
}

fn setBit(limbs: []u64, bit_idx: usize) void {
    const li = bit_idx / 64;
    const bi: u6 = @intCast(bit_idx % 64);
    limbs[li] |= (@as(u64, 1) << bi);
}

fn shlOneInPlace(limbs: []u64, low_bit: bool) void {
    var carry: u64 = if (low_bit) 1 else 0;
    for (limbs) |*l| {
        const next_carry = l.* >> 63;
        l.* = (l.* << 1) | carry;
        carry = next_carry;
    }
}

fn subInPlace(a: []u64, b: []const u64) void {
    var borrow: u128 = 0;
    for (0..a.len) |i| {
        const av: u128 = a[i];
        const bv: u128 = if (i < b.len) b[i] else 0;
        const sub_total = bv + borrow;
        if (av >= sub_total) {
            a[i] = @truncate(av - sub_total);
            borrow = 0;
        } else {
            a[i] = @truncate(((@as(u128, 1) << 64) + av) - sub_total);
            borrow = 1;
        }
    }
}

pub fn divRem(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, b: *const JsBigInt, max_limbs: usize) BigIntError!DivRemResult {
    if (b.isZero()) return error.DivisionByZero;
    if (a.isZero()) {
        return .{ .quot = try zero(alloc), .rem = try zero(alloc) };
    }
    const ord = cmpMag(a.limbs, b.limbs);
    if (ord == .lt) {
        return .{
            .quot = try zero(alloc),
            .rem = try makeFromSlice(alloc, a.negative, a.limbs, max_limbs),
        };
    }
    if (ord == .eq) {
        const q = try makeFromSlice(alloc, a.negative != b.negative, &.{1}, max_limbs);
        return .{ .quot = q, .rem = try zero(alloc) };
    }

    // Fast path for single-limb divisor.
    if (b.limbs.len == 1) {
        const d: u128 = b.limbs[0];
        const q_limbs = try scratch_alloc.alloc(u64, a.limbs.len);
        defer scratch_alloc.free(q_limbs);
        var rem: u128 = 0;
        var i = a.limbs.len;
        while (i > 0) {
            i -= 1;
            const cur: u128 = (rem << 64) | @as(u128, a.limbs[i]);
            q_limbs[i] = @truncate(cur / d);
            rem = cur % d;
        }
        const q = try makeFromSlice(alloc, a.negative != b.negative, q_limbs, max_limbs);
        const r_val: u64 = @truncate(rem);
        const r = if (r_val == 0)
            try zero(alloc)
        else
            try makeFromSlice(alloc, a.negative, &.{r_val}, max_limbs);
        return .{ .quot = q, .rem = r };
    }

    // Binary long division (bounded by `a.bitLength() <= max_limbs * 64`).
    const q_limbs = try scratch_alloc.alloc(u64, a.limbs.len);
    defer scratch_alloc.free(q_limbs);
    @memset(q_limbs, 0);

    const r_limbs = try scratch_alloc.alloc(u64, b.limbs.len + 1);
    defer scratch_alloc.free(r_limbs);
    @memset(r_limbs, 0);

    var bit = a.bitLength();
    while (bit > 0) {
        bit -= 1;
        shlOneInPlace(r_limbs, getBit(a.limbs, bit));
        if (cmpMag(r_limbs, b.limbs) != .lt) {
            subInPlace(r_limbs, b.limbs);
            setBit(q_limbs, bit);
        }
    }

    return .{
        .quot = try makeFromSlice(alloc, a.negative != b.negative, q_limbs, max_limbs),
        .rem = try makeFromSlice(alloc, a.negative, r_limbs, max_limbs),
    };
}

pub fn pow(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, base: *const JsBigInt, exp: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (exp.negative) return error.NegativeExponent;
    if (exp.isZero()) return fromU64(alloc, 1);
    if (base.isZero()) return zero(alloc);
    if (base.limbs.len == 1 and base.limbs[0] == 1) {
        const is_odd = (exp.limbs[0] & 1) != 0;
        return makeFromSlice(alloc, base.negative and is_odd, &.{1}, max_limbs);
    }

    const e_u64 = exp.toU64Checked() orelse return error.BigIntLimitExceeded;
    const base_bits = base.bitLength();
    const max_bits = max_limbs * 64;
    // Lower bound on result bits: (base_bits - 1) * e_u64 + 1 <= max_bits
    if (base_bits >= 2) {
        const min_result_bits = std.math.mul(u64, @as(u64, base_bits - 1), e_u64) catch return error.BigIntLimitExceeded;
        if (min_result_bits >= max_bits) return error.BigIntLimitExceeded;
    }

    var arena = std.heap.ArenaAllocator.init(scratch_alloc);
    defer arena.deinit();
    const tmp_alloc = arena.allocator();

    var result = try fromU64(tmp_alloc, 1);
    var cur = try makeFromSlice(tmp_alloc, base.negative, base.limbs, max_limbs);
    var e = e_u64;

    while (e > 0) {
        if ((e & 1) != 0) {
            result = try mul(tmp_alloc, scratch_alloc, result, cur, max_limbs);
        }
        e >>= 1;
        if (e > 0) {
            cur = try mul(tmp_alloc, scratch_alloc, cur, cur, max_limbs);
        }
    }
    return makeFromSlice(alloc, result.negative, result.limbs, max_limbs);
}

fn fillTwosComplement(dst: []u64, bi: *const JsBigInt) void {
    @memset(dst, 0);
    for (bi.limbs, 0..) |l, i| {
        if (i < dst.len) dst[i] = l;
    }
    if (!bi.negative) return;
    // Two's complement: invert all bits and add 1.
    var carry: u128 = 1;
    for (dst) |*l| {
        const sum: u128 = @as(u128, ~l.*) + carry;
        l.* = @truncate(sum);
        carry = sum >> 64;
    }
}

fn fromTwosComplement(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, tc: []u64, result_neg: bool, max_limbs: usize) BigIntError!*JsBigInt {
    if (!result_neg) {
        return makeFromSlice(alloc, false, tc, max_limbs);
    }
    // Magnitude of negative two's complement: invert and add 1.
    const mag = try scratch_alloc.alloc(u64, tc.len + 1);
    defer scratch_alloc.free(mag);
    var carry: u128 = 1;
    for (tc, 0..) |l, i| {
        const sum: u128 = @as(u128, ~l) + carry;
        mag[i] = @truncate(sum);
        carry = sum >> 64;
    }
    mag[tc.len] = @truncate(carry);
    return makeFromSlice(alloc, true, mag, max_limbs);
}

pub const BitOp = enum { bit_and, bit_or, bit_xor };

pub fn bitBinary(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, b: *const JsBigInt, op: BitOp, max_limbs: usize) BigIntError!*JsBigInt {
    const n = @max(a.limbs.len, b.limbs.len) + 1;
    if (n > max_limbs + 1) return error.BigIntLimitExceeded;

    const ta = try scratch_alloc.alloc(u64, n);
    defer scratch_alloc.free(ta);
    const tb = try scratch_alloc.alloc(u64, n);
    defer scratch_alloc.free(tb);

    fillTwosComplement(ta, a);
    fillTwosComplement(tb, b);

    for (0..n) |i| {
        ta[i] = switch (op) {
            .bit_and => ta[i] & tb[i],
            .bit_or => ta[i] | tb[i],
            .bit_xor => ta[i] ^ tb[i],
        };
    }

    const res_neg = switch (op) {
        .bit_and => a.negative and b.negative,
        .bit_or => a.negative or b.negative,
        .bit_xor => a.negative != b.negative,
    };
    return fromTwosComplement(alloc, scratch_alloc, ta, res_neg, max_limbs);
}

pub fn bitNot(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    // ~a == -(a + 1)
    const plus_one = try add(scratch_alloc, scratch_alloc, a, &one, max_limbs);
    defer {
        if (plus_one.limbs.len > 0) scratch_alloc.free(plus_one.limbs);
        scratch_alloc.destroy(plus_one);
    }
    return neg(alloc, plus_one, max_limbs);
}

fn shlUnsigned(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, shift: u64, max_limbs: usize) BigIntError!*JsBigInt {
    if (a.isZero() or shift == 0) return makeFromSlice(alloc, a.negative, a.limbs, max_limbs);
    const max_bits: u64 = @as(u64, max_limbs) * 64;
    const total_bits = std.math.add(u64, @as(u64, a.bitLength()), shift) catch return error.BigIntLimitExceeded;
    if (total_bits > max_bits) return error.BigIntLimitExceeded;

    const out_limbs_len: usize = @intCast((total_bits + 63) / 64);
    const out = try scratch_alloc.alloc(u64, out_limbs_len);
    defer scratch_alloc.free(out);
    @memset(out, 0);

    const word_shift: usize = @intCast(shift / 64);
    const bit_shift: u6 = @intCast(shift % 64);
    for (a.limbs, 0..) |l, i| {
        out[i + word_shift] |= l << bit_shift;
        if (bit_shift != 0 and i + word_shift + 1 < out.len) {
            const rev: u6 = @intCast(@as(u7, 64) - bit_shift);
            out[i + word_shift + 1] |= l >> rev;
        }
    }
    return makeFromSlice(alloc, a.negative, out, max_limbs);
}

fn shrUnsigned(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, shift: u64, max_limbs: usize) BigIntError!*JsBigInt {
    if (a.isZero() or shift == 0) return makeFromSlice(alloc, a.negative, a.limbs, max_limbs);
    const bits: u64 = a.bitLength();
    if (shift >= bits) {
        return if (a.negative) fromI64(alloc, -1) else zero(alloc);
    }

    const word_shift: usize = @intCast(shift / 64);
    const bit_shift: u6 = @intCast(shift % 64);

    // Track whether any shifted-out bit was 1 (needed for floor-rounding negative values).
    var lost_nonzero = false;
    if (a.negative) {
        for (0..word_shift) |i| {
            if (a.limbs[i] != 0) {
                lost_nonzero = true;
                break;
            }
        }
        if (!lost_nonzero and bit_shift != 0) {
            const mask = (@as(u64, 1) << bit_shift) - 1;
            if ((a.limbs[word_shift] & mask) != 0) lost_nonzero = true;
        }
    }

    const out_len = a.limbs.len - word_shift;
    const out = try scratch_alloc.alloc(u64, out_len + 1);
    defer scratch_alloc.free(out);
    @memset(out, 0);

    for (0..out_len) |i| {
        const lo = a.limbs[i + word_shift] >> bit_shift;
        const hi: u64 = if (bit_shift != 0 and i + word_shift + 1 < a.limbs.len)
            a.limbs[i + word_shift + 1] << @intCast(@as(u7, 64) - bit_shift)
        else
            0;
        out[i] = lo | hi;
    }

    if (a.negative and lost_nonzero) {
        var carry: u128 = 1;
        for (out) |*l| {
            const sum: u128 = @as(u128, l.*) + carry;
            l.* = @truncate(sum);
            carry = sum >> 64;
            if (carry == 0) break;
        }
    }
    return makeFromSlice(alloc, a.negative, out, max_limbs);
}

pub fn shl(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, shift_bi: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (a.isZero() or shift_bi.isZero()) return makeFromSlice(alloc, a.negative, a.limbs, max_limbs);
    if (shift_bi.negative) {
        if (shift_bi.limbs.len > 1) {
            return if (a.negative) fromI64(alloc, -1) else zero(alloc);
        }
        return shrUnsigned(alloc, scratch_alloc, a, shift_bi.limbs[0], max_limbs);
    }
    const shift_u64 = shift_bi.toU64Checked() orelse return error.BigIntLimitExceeded;
    return shlUnsigned(alloc, scratch_alloc, a, shift_u64, max_limbs);
}

pub fn shr(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, a: *const JsBigInt, shift_bi: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (a.isZero() or shift_bi.isZero()) return makeFromSlice(alloc, a.negative, a.limbs, max_limbs);
    if (shift_bi.negative) {
        if (shift_bi.limbs.len > 1) return error.BigIntLimitExceeded;
        return shlUnsigned(alloc, scratch_alloc, a, shift_bi.limbs[0], max_limbs);
    }
    if (shift_bi.limbs.len > 1) {
        return if (a.negative) fromI64(alloc, -1) else zero(alloc);
    }
    return shrUnsigned(alloc, scratch_alloc, a, shift_bi.limbs[0], max_limbs);
}

pub fn asUintN(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, bits: u64, a: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (bits == 0) return zero(alloc);
    // Already in range: no width, however large, needs more storage.
    if (!a.negative and a.bitLength() <= bits) return makeFromSlice(alloc, false, a.limbs, max_limbs);
    // A negative value wraps to `2^bits - |a|`, which needs `bits` bits here.
    if (bits > @as(u64, max_limbs) * 64) return error.BigIntLimitExceeded;
    const n: usize = @intCast((bits + 63) / 64);
    const tc = try scratch_alloc.alloc(u64, n);
    defer scratch_alloc.free(tc);
    fillTwosComplement(tc, a);
    const rem_bits: u6 = @intCast(bits % 64);
    if (rem_bits != 0) {
        const mask = (@as(u64, 1) << rem_bits) - 1;
        tc[n - 1] &= mask;
    }
    return makeFromSlice(alloc, false, tc, max_limbs);
}

pub fn asIntN(alloc: std.mem.Allocator, scratch_alloc: std.mem.Allocator, bits: u64, a: *const JsBigInt, max_limbs: usize) BigIntError!*JsBigInt {
    if (bits == 0) return zero(alloc);
    // Already in range (strictly inside `[-2^(bits-1), 2^(bits-1))`).
    if (a.bitLength() < bits) return makeFromSlice(alloc, a.negative, a.limbs, max_limbs);
    if (bits > @as(u64, max_limbs) * 64) return error.BigIntLimitExceeded;
    const n: usize = @intCast((bits + 63) / 64);
    const tc = try scratch_alloc.alloc(u64, n);
    defer scratch_alloc.free(tc);
    fillTwosComplement(tc, a);

    const sign_bit_idx: usize = @intCast(bits - 1);
    const is_neg = getBit(tc, sign_bit_idx);
    const rem_bits: u6 = @intCast(bits % 64);
    if (rem_bits != 0) {
        const mask = (@as(u64, 1) << rem_bits) - 1;
        if (is_neg) {
            tc[n - 1] |= ~mask;
        } else {
            tc[n - 1] &= mask;
        }
    }
    return fromTwosComplement(alloc, scratch_alloc, tc, is_neg, max_limbs);
}

// Work estimates, in units of roughly one limb step, that the VM charges against
// its instruction budget before running an operation.

/// Add, subtract, negate, compare, bitwise, and truncation.
pub fn linearCost(a_limbs: usize, b_limbs: usize) usize {
    return @max(1, a_limbs, b_limbs);
}

pub fn shiftCost(a: *const JsBigInt, shift_bi: *const JsBigInt, max_limbs: usize) usize {
    if (a.isZero() or shift_bi.isZero()) return linearCost(a.limbs.len, 0);
    const words: usize = @intCast(@min(shift_bi.limbs[0] / 64, max_limbs));
    return linearCost(a.limbs.len + words, 0);
}

/// Multiplying two limbs is one of the fastest things here.
const products_per_instruction = 32;

pub fn mulCost(a: *const JsBigInt, b: *const JsBigInt) usize {
    return 1 +| a.limbs.len *| b.limbs.len / products_per_instruction;
}

pub fn divRemCost(a: *const JsBigInt, b: *const JsBigInt) usize {
    if (a.limbs.len < b.limbs.len) return linearCost(a.limbs.len, 0);
    return @max(1, 2 *| a.limbs.len *| b.limbs.len);
}

pub fn powCost(base: *const JsBigInt, exp: *const JsBigInt, max_limbs: usize) usize {
    const base_bits: u64 = base.bitLength();
    if (base_bits < 2 or exp.negative) return 1;
    const e = exp.toU64Checked() orelse return 1;
    // Results past the limit are rejected before any multiplication.
    if ((base_bits - 1) *| e >= @as(u64, max_limbs) *| 64) return 1;
    const result_limbs: usize = @intCast(@min((base_bits *| e) / 64 + 1, max_limbs));
    return 1 +| result_limbs *| result_limbs / products_per_instruction;
}

pub fn toStringCost(a: *const JsBigInt, radix: u8) usize {
    if (radix < 2) return 1;
    const digits = a.bitLength() / std.math.log2_int(u8, radix) + 1;
    return @max(1, digits *| a.limbs.len / 8);
}

pub fn parseCost(text_len: usize, max_limbs: usize) usize {
    // Conversion stops at the limb limit; only validation sees longer text.
    const digits = @min(text_len, max_limbs *| 64);
    const limbs = @min(digits / 16 + 1, max_limbs);
    return 1 +| text_len / 16 +| digits *| limbs / 16;
}

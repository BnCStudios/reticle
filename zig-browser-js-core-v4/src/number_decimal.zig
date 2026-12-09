const std = @import("std");

pub const Mode = enum { toFixed, toExponential, toPrecision };
pub const FormatError = error{ BufferTooSmall, InvalidPrecision };

const Exact = struct {
    // A finite binary64's exact decimal expansion requires at most 767
    // significant digits (53-bit significand times at most 5^1074).
    digits: [768]u8 = undefined,
    len: usize,
    point: i32,

    fn fromFinite(x: f64) Exact {
        if (x == 0) {
            var result: Exact = .{ .len = 1, .point = 1 };
            result.digits[0] = '0';
            return result;
        }
        const bits: u64 = @bitCast(x);
        const field: u11 = @truncate(bits >> 52);
        const fraction = bits & ((@as(u64, 1) << 52) - 1);
        const sig = if (field == 0) fraction else fraction | (@as(u64, 1) << 52);
        const exponent: i32 = if (field == 0) -1074 else @as(i32, field) - 1075;
        const decimal_scale = @min(0, exponent);
        const factor: u32 = if (exponent < 0) 5 else 2;
        var remaining: u32 = @abs(exponent);
        const chunk: u32 = if (factor == 5) 12 else 29;

        const base: u64 = 1_000_000_000;
        var limbs: [86]u32 = undefined;
        limbs[0] = @intCast(sig % base);
        limbs[1] = @intCast(sig / base);
        var count: usize = if (limbs[1] == 0) 1 else 2;
        while (remaining > 0) {
            const step = @min(remaining, chunk);
            remaining -= step;
            var power: u32 = 1;
            for (0..step) |_| power *= factor;
            var carry: u64 = 0;
            for (limbs[0..count]) |*limb| {
                const product = @as(u64, limb.*) * power + carry;
                limb.* = @intCast(product % base);
                carry = product / base;
            }
            if (carry != 0) {
                limbs[count] = @intCast(carry);
                count += 1;
            }
        }
        var result: Exact = .{ .len = 0, .point = undefined };
        var first = limbs[count - 1];
        var reverse: [9]u8 = undefined;
        while (first > 0) : (first /= 10) {
            reverse[result.len] = '0' + @as(u8, @intCast(first % 10));
            result.len += 1;
        }
        for (0..result.len) |i| result.digits[i] = reverse[result.len - 1 - i];
        while (count > 1) {
            count -= 1;
            var limb = limbs[count - 1];
            for (0..9) |i| {
                result.digits[result.len + 8 - i] = '0' + @as(u8, @intCast(limb % 10));
                limb /= 10;
            }
            result.len += 9;
        }
        result.point = @as(i32, @intCast(result.len)) + decimal_scale;
        return result;
    }

    fn rounded(self: *Exact, keep: i32) void {
        if (keep <= 0) {
            const up = keep == 0 and self.digits[0] >= '5';
            self.digits[0] = if (up) '1' else '0';
            self.len = 1;
            self.point = if (up) self.point + 1 else 1;
            return;
        }
        const size: usize = @intCast(keep);
        if (size >= self.len) return;
        const up = self.digits[size] >= '5';
        self.len = size;
        if (!up) return;
        var i = size;
        while (i > 0) {
            i -= 1;
            if (self.digits[i] != '9') {
                self.digits[i] += 1;
                return;
            }
            self.digits[i] = '0';
        }
        self.digits[0] = '1';
        self.point += 1;
    }

    fn digit(self: *const Exact, at: i32) u8 {
        if (at < 0 or at >= self.len) return '0';
        return self.digits[@intCast(at)];
    }
};

const Output = struct {
    buf: []u8,
    len: usize = 0,

    fn put(self: *Output, c: u8) FormatError!void {
        if (self.len == self.buf.len) return error.BufferTooSmall;
        self.buf[self.len] = c;
        self.len += 1;
    }

    fn write(self: *Output, data: []const u8) FormatError!void {
        for (data) |c| try self.put(c);
    }

    fn exponential(self: *Output, exact: *const Exact, fraction: u8) FormatError!void {
        try self.put(exact.digit(0));
        if (fraction != 0) try self.put('.');
        for (0..fraction) |i| try self.put(exact.digit(@as(i32, @intCast(i)) + 1));
        const exponent = exact.point - 1;
        try self.write("e");
        try self.put(if (exponent < 0) '-' else '+');
        var temp: [3]u8 = undefined;
        const mag = std.fmt.bufPrint(&temp, "{d}", .{@abs(exponent)}) catch unreachable;
        try self.write(mag);
    }

    fn fixed(self: *Output, exact: *const Exact, fraction: u16) FormatError!void {
        var i: i32 = if (exact.point <= 0) exact.point - 1 else 0;
        while (i < exact.point) : (i += 1) try self.put(exact.digit(i));
        if (fraction > 0) try self.put('.');
        for (0..fraction) |offset| try self.put(exact.digit(exact.point + @as(i32, @intCast(offset))));
    }
};

/// Finite binary64, after the caller has applied ToIntegerOrInfinity and
/// builtin-specific ordering/range checks. Caller handles the spec's ordinary
/// Number::toString fallback for >=1e21 or undefined precision.
pub fn format(buf: []u8, x: f64, mode: Mode, precision: ?u8) FormatError![]const u8 {
    std.debug.assert(std.math.isFinite(x));
    var out: Output = .{ .buf = buf };
    if (x < 0) try out.put('-'); // -0 is not negative; rounded negative nonzero is.
    if (mode == .toExponential and precision == null) {
        var shortest: [32]u8 = undefined;
        const text = std.fmt.bufPrint(&shortest, "{e}", .{@abs(x)}) catch unreachable;
        const exp = std.mem.indexOfScalar(u8, text, 'e') orelse unreachable;
        try out.write(text[0 .. exp + 1]);
        if (text[exp + 1] != '-' and text[exp + 1] != '+') try out.put('+');
        try out.write(text[exp + 1 ..]);
        return out.buf[0..out.len];
    }
    const p: i32 = precision orelse return error.InvalidPrecision;
    if (p > 100 or (mode == .toPrecision and p == 0)) return error.InvalidPrecision;
    var exact = Exact.fromFinite(@abs(x));
    switch (mode) {
        .toFixed => {
            exact.rounded(exact.point + p);
            try out.fixed(&exact, @intCast(p));
        },
        .toExponential => {
            exact.rounded(p + 1);
            try out.exponential(&exact, @intCast(p));
        },
        .toPrecision => {
            exact.rounded(p);
            if (exact.point - 1 < -6 or exact.point > p) {
                try out.exponential(&exact, @intCast(p - 1));
            } else {
                try out.fixed(&exact, @intCast(p - exact.point));
            }
        },
    }
    return out.buf[0..out.len];
}

test "exact digits rather than reformatting a shortest decimal" {
    var out: [160]u8 = undefined;
    try std.testing.expectEqualStrings("2.5", try format(&out, 2.55, .toFixed, 1));
    try std.testing.expectEqualStrings("1.3", try format(&out, 1.25, .toFixed, 1));
    try std.testing.expectEqualStrings("1000000000000000128", try format(&out, 1000000000000000128.0, .toFixed, 0));
    try std.testing.expectEqualStrings("-0.00", try format(&out, -0.001, .toFixed, 2));
    try std.testing.expectEqualStrings("0.00", try format(&out, -0.0, .toFixed, 2));
    try std.testing.expectEqualStrings("0.0000010", try format(&out, 9.9999999e-7, .toPrecision, 2));
    try std.testing.expectEqualStrings("1.0e+2", try format(&out, 99.99, .toPrecision, 2));
    try std.testing.expectEqualStrings("4.9406564584124654e-324", try format(&out, @bitCast(@as(u64, 1)), .toExponential, 16));
    try std.testing.expectEqualStrings("1.7976931348623157e+308", try format(&out, std.math.floatMax(f64), .toExponential, 16));
    try std.testing.expectEqualStrings("0e+0", try format(&out, -0.0, .toExponential, null));
}

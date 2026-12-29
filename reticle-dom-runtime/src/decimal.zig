//! Decimal numbers, in which number fields count: 0.1 + 0.2 is 0.3 here. They keep as many digits
//! as those of Chrome and lose the rest at the same places, so that steps end where Chrome's do.

const std = @import("std");

pub const Decimal = struct {
    /// The number is `digits` times ten to the power of `exponent`.
    digits: u64 = 0,
    exponent: i32 = 0,
    negative: bool = false,

    /// The number of digits that are kept.
    const precision = 18;
    const limit = pow10(precision);
    const least_exponent = -1023;
    const greatest_exponent = 1023;
    /// As many digits as a double is sure to keep.
    const shown_digits = 15;

    pub const one: Decimal = .{ .digits = 1 };
    /// The largest double.
    const largest: Decimal = .{ .digits = 17976931348623157, .exponent = 292 };

    /// Longest text that `format` makes.
    pub const max_text = 48;

    /// Null when the text is no number, or one too large for a double.
    pub fn parse(text: []const u8) ?Decimal {
        var rest = text;
        const negative = std.mem.startsWith(u8, rest, "-");
        if (negative) rest = rest[1..];
        const mantissa_end = std.mem.indexOfAny(u8, rest, "eE") orelse rest.len;

        var digits: u64 = 0;
        var kept: usize = 0;
        var exponent: i32 = 0;
        var in_fraction = false;
        var any = false;
        for (rest[0..mantissa_end]) |c| {
            if (c == '.' and !in_fraction) {
                in_fraction = true;
                continue;
            }
            if (!std.ascii.isDigit(c)) return null;
            any = true;
            if (kept == precision) {
                if (!in_fraction) exponent +|= 1;
                continue;
            }
            digits = digits * 10 + (c - '0');
            // Zeros before the point take no room, but those after it do, in Chrome too: there
            // 0.0000000000000000001 is 0 and 1e-19 is not.
            if (digits > 0 or in_fraction) kept += 1;
            if (in_fraction) exponent -= 1;
        }
        if (!any) return null;
        if (mantissa_end < rest.len) exponent +|= exponentOf(rest[mantissa_end + 1 ..]) orelse return null;
        if (digits == 0 or exponent < least_exponent) return .{};
        if (exponent > greatest_exponent) return null;
        return .{ .digits = digits, .exponent = exponent, .negative = negative };
    }

    fn exponentOf(text: []const u8) ?i32 {
        const signed = text.len > 0 and (text[0] == '-' or text[0] == '+');
        const number = if (signed) text[1..] else text;
        if (number.len == 0) return null;
        var out: i32 = 0;
        for (number) |c| {
            if (!std.ascii.isDigit(c)) return null;
            out = out *| 10 +| (c - '0');
        }
        return if (text[0] == '-') -out else out;
    }

    /// Keeps the first digits of a number that has too many.
    fn of(negative: bool, digits: u128, exponent: i32) Decimal {
        var left = digits;
        var to = exponent;
        while (left >= limit) : (to += 1) left /= 10;
        return .{ .digits = @intCast(left), .exponent = to, .negative = negative };
    }

    fn negated(self: Decimal) Decimal {
        return .{ .digits = self.digits, .exponent = self.exponent, .negative = !self.negative };
    }

    fn magnitude(self: Decimal) Decimal {
        return .{ .digits = self.digits, .exponent = self.exponent };
    }

    /// Brings the number with the greater exponent down to the other one, as far as its digits
    /// have room. The other one loses what is below that.
    fn bringDown(high: *Decimal, low: *Decimal) void {
        if (high.digits == 0) {
            high.exponent = low.exponent;
            return;
        }
        const room: i32 = precision - @as(i32, digitCount(high.digits));
        const apart = high.exponent - low.exponent;
        const up = @min(room, apart);
        high.digits *= pow10(@intCast(up));
        high.exponent -= up;
        const lost = apart - up;
        low.digits = if (lost > precision) 0 else low.digits / pow10(@intCast(lost));
        low.exponent = high.exponent;
    }

    fn plus(a: Decimal, b: Decimal) Decimal {
        var x = a;
        var y = b;
        if (x.exponent > y.exponent) bringDown(&x, &y) else if (y.exponent > x.exponent) bringDown(&y, &x);
        if (x.negative == y.negative) return of(x.negative, @as(u128, x.digits) + y.digits, x.exponent);
        if (x.digits == y.digits) return .{ .exponent = x.exponent };
        const more = if (x.digits > y.digits) x else y;
        return of(more.negative, @max(x.digits, y.digits) - @min(x.digits, y.digits), x.exponent);
    }

    fn minus(a: Decimal, b: Decimal) Decimal {
        return a.plus(b.negated());
    }

    fn times(a: Decimal, b: Decimal) Decimal {
        return of(a.negative != b.negative, @as(u128, a.digits) * b.digits, a.exponent + b.exponent);
    }

    /// `b` is not zero.
    fn over(a: Decimal, b: Decimal) Decimal {
        var exponent = a.exponent - b.exponent;
        if (a.digits == 0) return .{};
        var remainder = a.digits;
        var out: u64 = 0;
        while (remainder > 0) {
            while (remainder < b.digits and out < (limit - 1) / 10) {
                remainder *= 10;
                out *= 10;
                exponent -= 1;
            }
            const quotient = remainder / b.digits;
            if (quotient == 0 or out > limit - 1 - quotient) break;
            out += quotient;
            remainder %= b.digits;
        }
        if (remainder > b.digits / 2) out += 1;
        return of(a.negative != b.negative, out, exponent);
    }

    const Rounding = enum { nearest, floor, ceil };

    fn whole(self: Decimal, how: Rounding) Decimal {
        if (self.exponent >= 0) return self;
        const drop: u32 = @intCast(-self.exponent);
        const unit = if (drop > precision) limit * 10 else pow10(drop);
        const below = self.digits / unit;
        const rest = self.digits % unit;
        const up = switch (how) {
            .nearest => rest >= unit / 2,
            .floor => self.negative and rest > 0,
            .ceil => !self.negative and rest > 0,
        };
        return .{ .digits = below + @intFromBool(up), .negative = self.negative };
    }

    pub fn order(a: Decimal, b: Decimal) std.math.Order {
        const apart = a.minus(b);
        if (apart.digits == 0) return .eq;
        return if (apart.negative) .lt else .gt;
    }

    pub fn isBelow(a: Decimal, b: Decimal) bool {
        return a.order(b) == .lt;
    }

    pub fn isAbove(a: Decimal, b: Decimal) bool {
        return a.order(b) == .gt;
    }

    fn least(a: Decimal, b: Decimal) Decimal {
        return if (b.isBelow(a)) b else a;
    }

    fn most(a: Decimal, b: Decimal) Decimal {
        return if (b.isAbove(a)) b else a;
    }

    /// Writes the number as Chrome does for `value`.
    pub fn format(self: Decimal, buf: *[max_text]u8) []const u8 {
        if (self.digits == 0) return "0";
        var digits = self.digits;
        var exponent = self.exponent;
        if (exponent < 0) {
            var last: u64 = 0;
            while (digitCount(digits) > shown_digits) : (exponent += 1) {
                last = digits % 10;
                digits /= 10;
            }
            if (last >= 5) digits += 1;
            while (exponent < 0 and digits % 10 == 0) : (exponent += 1) digits /= 10;
        }
        var digit_buf: [20]u8 = undefined;
        const text = std.fmt.bufPrint(&digit_buf, "{d}", .{digits}) catch unreachable;
        var out: std.Io.Writer = .fixed(buf);
        write(&out, text, exponent, self.negative) catch unreachable;
        return out.buffered();
    }

    fn write(out: *std.Io.Writer, text: []const u8, exponent: i32, negative: bool) !void {
        if (negative) try out.writeByte('-');
        // The exponent of the first digit.
        const first = exponent + @as(i32, @intCast(text.len)) - 1;
        if (exponent > 0 or first < -6) {
            try out.writeByte(text[0]);
            const rest = std.mem.trimEnd(u8, text[1..], "0");
            if (rest.len > 0) try out.print(".{s}", .{rest});
            if (first != 0) try out.print("e{s}{d}", .{ if (first > 0) "+" else "", first });
        } else if (first < 0) {
            try out.writeAll("0.");
            try out.splatByteAll('0', @intCast(-first - 1));
            try out.writeAll(text);
        } else {
            const split: usize = @intCast(first + 1);
            try out.writeAll(text[0..split]);
            if (split < text.len) try out.print(".{s}", .{text[split..]});
        }
    }
};

fn pow10(n: u32) u64 {
    return std.math.pow(u64, 10, n);
}

fn digitCount(digits: u64) u8 {
    return if (digits == 0) 0 else std.math.log10_int(digits) + 1;
}

/// Which numbers a field takes. Without a limit there is none.
pub const Range = struct {
    min: ?Decimal = null,
    max: ?Decimal = null,
    /// Where the steps are counted from.
    base: Decimal = .{},
    /// Null when any number will do.
    step: ?Decimal = .one,

    fn least(self: Range) Decimal {
        return self.min orelse Decimal.largest.negated();
    }

    fn greatest(self: Range) Decimal {
        return self.max orelse .largest;
    }

    /// The number in step beside `value`.
    fn inStep(self: Range, value: Decimal, step: Decimal, how: Decimal.Rounding) Decimal {
        return self.base.plus(value.minus(self.base).over(step).whole(how).times(step));
    }

    fn isOutOfStep(self: Range, value: Decimal) bool {
        const step = self.step orelse return false;
        const from_base = value.minus(self.base).magnitude();
        // A number so far off has no digit left that tells of the step.
        if (from_base.over(.{ .digits = 1 << 53 }).isAbove(step)) return false;
        const off = from_base.minus(step.times(from_base.over(step).whole(.nearest))).magnitude();
        const tolerance = step.over(.{ .digits = 1 << 24 });
        return tolerance.isBelow(off) and off.isBelow(step.minus(tolerance));
    }

    fn clamped(self: Range, value: Decimal) Decimal {
        const min = self.least();
        const max = self.greatest();
        const inside = min.most(value.least(max));
        const step = self.step orelse return inside;
        var near = self.inStep(inside, step, .nearest);
        if (near.isAbove(max)) near = near.minus(step) else if (near.isBelow(min)) near = near.plus(step);
        return if (near.isBelow(min) or near.isAbove(max)) inside else near;
    }

    /// Where a step starts. An empty field is as far from the limits as one step leads.
    fn start(self: Range, current: ?Decimal, up: bool) Decimal {
        if (current) |number| return number;
        const step = self.step orelse Decimal.one;
        const way = if (up) step else step.negated();
        return (Decimal{}).most(self.least().minus(way)).least(self.greatest().minus(way));
    }

    /// Whether a step brings a number from outside the range to its near end, whatever the step is.
    pub fn enters(self: Range, current: ?Decimal, up: bool) bool {
        const from = self.start(current, up);
        return if (up) from.isBelow(self.least()) else from.isAbove(self.greatest());
    }

    /// The numbers of the range on either side of one that no step reaches. The second is null when
    /// only one is within the limits; null for a number that is in step.
    pub fn around(self: Range, value: Decimal) ?struct { Decimal, ?Decimal } {
        if (!self.isOutOfStep(value)) return null;
        const near = self.clamped(value);
        const is_below = near.isBelow(value);
        const other = if (is_below) near.plus(self.step.?) else near.minus(self.step.?);
        if (other.isBelow(self.least()) or other.isAbove(self.greatest())) return .{ near, null };
        return if (is_below) .{ near, other } else .{ other, near };
    }

    /// The greatest number in step within the limits, if steps lead anywhere from the base.
    fn lastInStep(self: Range, step: Decimal) ?Decimal {
        if (self.base.minus(step).order(self.base) == .eq) return null;
        const max = self.greatest();
        const count = max.minus(self.base).over(step);
        var last = if (count.order(count.whole(.floor)) == .eq) max else self.inStep(max, step, .floor);
        if (last.isAbove(max)) last = last.minus(step);
        return if (last.isBelow(self.least())) null else last;
    }

    /// One step from `current`, or from an empty field. Null when there is no way to go.
    pub fn stepped(self: Range, current: ?Decimal, up: bool) ?Decimal {
        const step = self.step orelse Decimal.one;
        const min = self.least();
        const max = self.greatest();
        const from = self.start(current, up);
        if (self.enters(current, up)) return if (up) min else max;
        if (if (up) !from.isBelow(max) else !from.isAbove(min)) return null;

        const last = self.lastInStep(step) orelse return null;
        const off = self.isOutOfStep(from);
        var to = if (off)
            self.inStep(from, step, if (up) .ceil else .floor)
        else
            from.plus(if (up) step else step.negated());
        // From here on, the digits of a number do not reach down to a step of one.
        const no_digits: Decimal = .{ .digits = 1, .exponent = 21 };
        if (self.step != null and !off and to.isBelow(no_digits)) to = self.inStep(to, step, .nearest);
        if (to.isBelow(min)) to = self.inStep(min, step, .ceil);
        if (to.isAbove(max)) to = last;
        return if (!off and (if (up) from.isAbove(to) else from.isBelow(to))) null else to;
    }

    /// The nearest number that the range has.
    pub fn nearest(self: Range, wanted: ?Decimal) Decimal {
        var own = self;
        own.max = self.greatest().most(self.least());
        return own.clamped(wanted orelse own.least().plus(own.greatest()).over(.{ .digits = 2 }));
    }
};

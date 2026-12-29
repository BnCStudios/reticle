//! Durations of Temporal: ten fields that a script sees as numbers, and the exact
//! nanoseconds that their time part amounts to.

const std = @import("std");
const units = @import("units.zig");

const Unit = units.Unit;

pub const Invalid = error{InvalidDuration};

/// The longest time that a duration can have, in nanoseconds.
pub const max_time: i128 = (1 << 53) * 1_000_000_000 - 1;

/// Integral fields that all have the same sign, or are 0 and never -0.
pub const Duration = struct {
    fields: std.EnumArray(Unit, f64) = .initFill(0),

    pub fn get(self: Duration, unit: Unit) f64 {
        return self.fields.get(unit);
    }

    pub fn sign(self: Duration) i2 {
        for (self.fields.values) |n| {
            if (n != 0) return if (n < 0) -1 else 1;
        }
        return 0;
    }

    pub fn negated(self: Duration) Duration {
        var result = self;
        // The sum keeps 0 from turning into -0.
        for (&result.fields.values) |*n| n.* = -n.* + 0.0;
        return result;
    }

    /// The largest unit that is not 0, or nanoseconds.
    pub fn largestUnit(self: Duration) Unit {
        for (self.fields.values, 0..) |n, i| {
            if (n != 0) return @fromBackingInt(@intCast(i));
        }
        return .nanosecond;
    }

    /// `IsValidDuration`
    pub fn check(self: Duration) Invalid!Duration {
        const positive = self.sign() >= 0;
        for (self.fields.values) |n| {
            if (n != 0 and (n > 0) != positive) return error.InvalidDuration;
        }
        for ([_]Unit{ .year, .month, .week }) |unit| {
            if (@abs(self.get(unit)) >= 1 << 32) return error.InvalidDuration;
        }
        _ = try self.timeWithDays();
        return self;
    }

    fn sum(self: Duration, first: Unit) Invalid!i128 {
        var total: i128 = 0;
        for (self.fields.values[@backingInt(first)..], @backingInt(first)..) |n, i| {
            const unit: Unit = @fromBackingInt(@intCast(i));
            const size = unit.nanoseconds();
            // Far above the limit, and far below what the integers can hold.
            if (!(@abs(n) < 1e26 / @as(f64, @floatFromInt(size)))) return error.InvalidDuration;
            total += @as(i128, @intFromFloat(n)) * size;
        }
        return if (@abs(total) > max_time) error.InvalidDuration else total;
    }

    /// Nanoseconds of all fields from the hours down.
    pub fn time(self: Duration) i128 {
        return self.sum(.hour) catch unreachable;
    }

    /// Nanoseconds of the days, which count as 24 hours, and all smaller fields.
    pub fn timeWithDays(self: Duration) Invalid!i128 {
        return self.sum(.day);
    }

    /// Nanoseconds of the seconds and all smaller fields.
    pub fn seconds(self: Duration) i128 {
        return self.sum(.second) catch unreachable;
    }

    /// The date fields of `self` with `total` nanoseconds, put into `largest` and
    /// smaller units. Days that this makes are added to those of `self`.
    pub fn withTime(self: Duration, total: i128, largest: Unit) Invalid!Duration {
        var result: Duration = .{};
        for ([_]Unit{ .year, .month, .week, .day }) |unit| result.fields.set(unit, self.get(unit));
        var rest = total;
        const first: Unit = if (largest.isDate()) .day else largest;
        for (@backingInt(first)..@backingInt(Unit.nanosecond) + 1) |i| {
            const unit: Unit = @fromBackingInt(@intCast(i));
            const size = unit.nanoseconds();
            const count: f64 = @floatFromInt(@divTrunc(rest, size));
            result.fields.set(unit, result.get(unit) + count);
            rest = @rem(rest, size);
        }
        return result.check();
    }
};

/// How many digits of a second to write.
pub const Digits = union(enum) {
    /// As many as it takes.
    auto,
    count: u4,
};

/// Append a fraction of a second, with its point.
pub fn writeFraction(writer: *std.Io.Writer, nanoseconds: u32, digits: Digits) std.Io.Writer.Error!void {
    var buf: [9]u8 = undefined;
    const all = std.fmt.bufPrint(&buf, "{d:0>9}", .{nanoseconds}) catch unreachable;
    const shown = switch (digits) {
        .auto => std.mem.trimEnd(u8, all, "0"),
        .count => |count| all[0..count],
    };
    if (shown.len > 0) try writer.print(".{s}", .{shown});
}

/// Room for the text of every duration.
pub const max_text = 128;

/// `TemporalDurationToString`
pub fn write(writer: *std.Io.Writer, duration: Duration, digits: Digits) std.Io.Writer.Error!void {
    if (duration.sign() < 0) try writer.writeByte('-');
    try writer.writeByte('P');
    for ([_]Unit{ .year, .month, .week, .day }, "YMWD") |unit, letter| try writeField(writer, duration.get(unit), letter);
    const seconds = @abs(duration.seconds());
    const largest = duration.largestUnit();
    const has_seconds = seconds != 0 or digits != .auto or @backingInt(largest) >= @backingInt(Unit.second);
    if (duration.get(.hour) != 0 or duration.get(.minute) != 0 or has_seconds) try writer.writeByte('T');
    try writeField(writer, duration.get(.hour), 'H');
    try writeField(writer, duration.get(.minute), 'M');
    if (has_seconds) {
        try writer.print("{d}", .{seconds / 1_000_000_000});
        try writeFraction(writer, @intCast(seconds % 1_000_000_000), digits);
        try writer.writeByte('S');
    }
}

fn writeField(writer: *std.Io.Writer, n: f64, letter: u8) std.Io.Writer.Error!void {
    if (n != 0) try writer.print("{d}{c}", .{ @as(u64, @intFromFloat(@abs(n))), letter });
}

/// Read a text such as `P1Y2M3DT4H5M6.789S`; null when it is no such text or no
/// valid duration.
pub fn parse(text: []const u8) ?Duration {
    var rest = text;
    var negative = false;
    if (rest.len > 0 and (rest[0] == '+' or rest[0] == '-')) {
        negative = rest[0] == '-';
        rest = rest[1..];
    }
    if (rest.len == 0 or std.ascii.toUpper(rest[0]) != 'P') return null;
    rest = rest[1..];

    var result: Duration = .{};
    var next: usize = 0;
    var in_time = false;
    const letters = "YMWDHMS";
    while (rest.len > 0) {
        if (!in_time and std.ascii.toUpper(rest[0]) == 'T') {
            in_time = true;
            next = @backingInt(Unit.hour);
            rest = rest[1..];
            if (rest.len == 0) return null;
        }
        const digits = digitCount(rest);
        if (digits == 0) return null;
        const whole = std.fmt.parseFloat(f64, rest[0..digits]) catch return null;
        rest = rest[digits..];
        var fraction: ?u64 = null;
        if (rest.len > 0 and (rest[0] == '.' or rest[0] == ',')) {
            const count = digitCount(rest[1..]);
            if (count == 0 or count > 9) return null;
            fraction = fractionOf(rest[1..][0..count]);
            rest = rest[1 + count ..];
        }
        if (rest.len == 0) return null;
        const last: usize = @backingInt(if (in_time) Unit.second else Unit.day);
        while (next <= last and letters[next] != std.ascii.toUpper(rest[0])) next += 1;
        if (next > last) return null;
        const unit: Unit = @fromBackingInt(@intCast(next));
        next += 1;
        rest = rest[1..];
        result.fields.set(unit, whole);
        if (fraction) |billionths| {
            // Only the last part can have a fraction, and only one of a time.
            if (!in_time or rest.len > 0) return null;
            const total = billionths * @as(u64, @intCast(@divExact(unit.nanoseconds(), 1_000_000_000)));
            var left = total;
            for (next..@backingInt(Unit.nanosecond) + 1) |i| {
                const size: u64 = @intCast(@as(Unit, @fromBackingInt(@intCast(i))).nanoseconds());
                result.fields.values[i] = @floatFromInt(left / size);
                left %= size;
            }
        }
    }
    if (next == 0) return null;
    return (if (negative) result.negated() else result).check() catch null;
}

fn digitCount(text: []const u8) usize {
    for (text, 0..) |c, i| if (!std.ascii.isDigit(c)) return i;
    return text.len;
}

/// Billionths that the digits after a point, at most nine, stand for.
pub fn fractionOf(digits: []const u8) u32 {
    var result: u32 = 0;
    for (0..9) |i| result = result * 10 + if (i < digits.len) digits[i] - '0' else 0;
    return result;
}

fn expectText(expected: []const u8, duration: Duration, digits: Digits) !void {
    var buf: [max_text]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    try write(&writer, duration, digits);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}

test "durations from and to text" {
    for ([_][2][]const u8{
        .{ "P1Y2M3W4DT5H6M7.008009010S", "P1Y2M3W4DT5H6M7.00800901S" },
        .{ "-p1dt1m", "-P1DT1M" },
        .{ "PT0S", "PT0S" },
        .{ "+PT1,5H", "PT1H30M" },
        .{ "PT0.000000001H", "PT0.0000036S" },
        .{ "PT1.03125H", "PT1H1M52.5S" },
        .{ "-PT0.5M", "-PT30S" },
        .{ "PT9007199254740991.999999999S", "PT9007199254740991.999999999S" },
        .{ "P1W", "P1W" },
    }) |case| try expectText(case[1], parse(case[0]).?, .auto);
    for ([_][]const u8{
        "",                "P",    "-P",                  "PT",           "P1",    "P1DT", "P1H", "PT1D", "P1M1Y", "P1Y1Y", "PT1.5H1M", "P0.5D", "PT1.S", "PT.5S",
        "PT0.1234567890S", "P1Y ", "PT9007199254740992S", "P4294967296Y", "--P1D", "P-1D",
    }) |text| try std.testing.expectEqual(null, parse(text));
    try std.testing.expectEqual(null, parse("P" ++ @as([400]u8, @splat('9')) ++ "D"));
    try expectText("PT1.50S", parse("PT1.5S").?, .{ .count = 2 });
    try expectText("PT0S", .{}, .{ .count = 0 });
}

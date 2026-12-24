//! Dates and times in the text format of Temporal, RFC 9557:
//! `2020-01-02T03:04:05.678+01:00[Europe/Paris][u-ca=iso8601]`.

const std = @import("std");
const civil = @import("civil.zig");
const duration = @import("duration.zig");
const units = @import("units.zig");

const Unit = units.Unit;

pub const Time = struct {
    hour: u8 = 0,
    minute: u8 = 0,
    second: u8 = 0,
    nanosecond: u32 = 0,

    pub fn nanoseconds(self: Time) i64 {
        return self.hour * Unit.hour.nanoseconds() + self.minute * Unit.minute.nanoseconds() +
            self.second * Unit.second.nanoseconds() + self.nanosecond;
    }
};

pub const Offset = struct {
    nanoseconds: i64,
    /// Whether the text gave seconds, even if they are 0.
    has_seconds: bool,
};

pub const DateTime = struct {
    date: civil.Date,
    time: ?Time = null,
    zone: union(enum) { none, utc, offset: Offset } = .none,
    /// The time zone in brackets.
    zone_name: ?[]const u8 = null,
    /// The calendar in brackets, in the letter case of the text.
    calendar: ?[]const u8 = null,

    /// Nanoseconds since 1970 of the date and time, as if they were in UTC.
    pub fn nanoseconds(self: DateTime) i128 {
        const time = self.time orelse Time{};
        return @as(i128, civil.toDays(self.date)) * Unit.day.nanoseconds() + time.nanoseconds();
    }
};

const Failure = error{InvalidText};

const Reader = struct {
    rest: []const u8,

    fn peek(self: *const Reader) u8 {
        return if (self.rest.len > 0) self.rest[0] else 0;
    }

    fn skip(self: *Reader, char: u8) bool {
        if (self.rest.len == 0 or self.rest[0] != char) return false;
        self.rest = self.rest[1..];
        return true;
    }

    fn need(self: *Reader, char: u8) Failure!void {
        if (!self.skip(char)) return error.InvalidText;
    }

    /// A number of exactly `len` digits.
    fn digits(self: *Reader, len: usize) Failure!i32 {
        if (self.rest.len < len) return error.InvalidText;
        var result: i32 = 0;
        for (self.rest[0..len]) |c| {
            if (!std.ascii.isDigit(c)) return error.InvalidText;
            result = result * 10 + (c - '0');
        }
        self.rest = self.rest[len..];
        return result;
    }

    fn pair(self: *Reader, min: u8, max: u8) Failure!u8 {
        const n = try self.digits(2);
        return if (n < min or n > max) error.InvalidText else @intCast(n);
    }

    fn date(self: *Reader) Failure!civil.Date {
        var year: i32 = undefined;
        if (self.peek() == '+' or self.peek() == '-') {
            const negative = self.peek() == '-';
            self.rest = self.rest[1..];
            year = try self.digits(6);
            if (negative and year == 0) return error.InvalidText;
            if (negative) year = -year;
        } else year = try self.digits(4);
        const extended = self.skip('-');
        const month = try self.pair(1, 12);
        if (extended) try self.need('-');
        return .{ .year = year, .month = month, .day = try self.pair(1, civil.daysInMonth(year, month)) };
    }

    const Clock = struct { time: Time, has_seconds: bool };

    /// Hours, and then minutes and seconds that are all set off by colons or all not.
    fn clock(self: *Reader, last_second: u8) Failure!Clock {
        var time: Time = .{ .hour = try self.pair(0, 23) };
        const extended = self.skip(':');
        if (!extended and !std.ascii.isDigit(self.peek())) return .{ .time = time, .has_seconds = false };
        time.minute = try self.pair(0, 59);
        const more = if (extended) self.skip(':') else std.ascii.isDigit(self.peek());
        if (!more) return .{ .time = time, .has_seconds = false };
        time.second = try self.pair(0, last_second);
        if (self.skip('.') or self.skip(',')) {
            var len: usize = 0;
            while (len < self.rest.len and std.ascii.isDigit(self.rest[len])) len += 1;
            if (len == 0 or len > 9) return error.InvalidText;
            time.nanosecond = duration.fractionOf(self.rest[0..len]);
            self.rest = self.rest[len..];
        }
        return .{ .time = time, .has_seconds = true };
    }

    fn offset(self: *Reader) Failure!Offset {
        const negative = self.peek() == '-';
        if (!negative and self.peek() != '+') return error.InvalidText;
        self.rest = self.rest[1..];
        const amount = try self.clock(59);
        const nanoseconds = amount.time.nanoseconds();
        return .{ .nanoseconds = if (negative) -nanoseconds else nanoseconds, .has_seconds = amount.has_seconds };
    }

    /// The parts in brackets, up to the end of the text.
    fn annotations(self: *Reader, result: *DateTime) Failure!void {
        var is_first = true;
        var calendars: usize = 0;
        var critical_calendar = false;
        while (self.rest.len > 0) : (is_first = false) {
            try self.need('[');
            const critical = self.skip('!');
            const end = std.mem.indexOfScalar(u8, self.rest, ']') orelse return error.InvalidText;
            const inside = self.rest[0..end];
            self.rest = self.rest[end + 1 ..];
            const equals = std.mem.indexOfScalar(u8, inside, '=') orelse {
                if (!is_first or !isZoneText(inside)) return error.InvalidText;
                result.zone_name = inside;
                continue;
            };
            const key = inside[0..equals];
            const val = inside[equals + 1 ..];
            if (!isKey(key) or !isAnnotationValue(val)) return error.InvalidText;
            if (std.mem.eql(u8, key, "u-ca")) {
                if (calendars == 0) result.calendar = val;
                calendars += 1;
                critical_calendar = critical_calendar or critical;
            } else if (critical) return error.InvalidText;
        }
        if (calendars > 1 and critical_calendar) return error.InvalidText;
    }
};

fn isKey(key: []const u8) bool {
    if (key.len == 0) return false;
    for (key, 0..) |c, i| switch (c) {
        'a'...'z', '_' => {},
        '0'...'9', '-' => if (i == 0) return false,
        else => return false,
    };
    return true;
}

fn isAnnotationValue(val: []const u8) bool {
    var parts = std.mem.splitScalar(u8, val, '-');
    while (parts.next()) |part| {
        if (part.len == 0) return false;
        for (part) |c| if (!std.ascii.isAlphanumeric(c)) return false;
    }
    return true;
}

/// Whether `text` could name a time zone: an offset in minutes, or names with
/// slashes between them.
fn isZoneText(text: []const u8) bool {
    if (parseOffsetMinutes(text) != null) return true;
    var names = std.mem.splitScalar(u8, text, '/');
    while (names.next()) |name| {
        if (name.len == 0) return false;
        for (name, 0..) |c, i| switch (c) {
            'A'...'Z', 'a'...'z', '.', '_' => {},
            '0'...'9', '-', '+' => if (i == 0) return false,
            else => return false,
        };
    }
    return true;
}

/// An offset such as `+01:30` that has no seconds, in minutes.
pub fn parseOffsetMinutes(text: []const u8) ?i16 {
    var reader: Reader = .{ .rest = text };
    const offset = reader.offset() catch return null;
    if (reader.rest.len > 0 or offset.has_seconds) return null;
    return @intCast(@divExact(offset.nanoseconds, Unit.minute.nanoseconds()));
}

/// A date with an optional time, or null when `text` is something else.
pub fn parseDateTime(text: []const u8) ?DateTime {
    return readDateTime(text) catch null;
}

fn readDateTime(text: []const u8) Failure!DateTime {
    var reader: Reader = .{ .rest = text };
    var result: DateTime = .{ .date = try reader.date() };
    if (reader.skip('T') or reader.skip('t') or reader.skip(' ')) {
        result.time = (try reader.clock(60)).time;
        // A leap second is taken for the one before it.
        result.time.?.second = @min(result.time.?.second, 59);
        if (reader.skip('Z') or reader.skip('z')) {
            result.zone = .utc;
        } else if (reader.peek() == '+' or reader.peek() == '-') {
            result.zone = .{ .offset = try reader.offset() };
        }
    }
    try reader.annotations(&result);
    return result;
}

test "dates and times from text" {
    const full = parseDateTime("2020-02-29T03:04:05.678+01:30[Europe/Paris][x=y][u-ca=iso8601]").?;
    try std.testing.expectEqual(civil.Date{ .year = 2020, .month = 2, .day = 29 }, full.date);
    try std.testing.expectEqual(Time{ .hour = 3, .minute = 4, .second = 5, .nanosecond = 678_000_000 }, full.time.?);
    try std.testing.expectEqual(5_400_000_000_000, full.zone.offset.nanoseconds);
    try std.testing.expectEqualStrings("Europe/Paris", full.zone_name.?);
    try std.testing.expectEqualStrings("iso8601", full.calendar.?);

    const compact = parseDateTime("-0000010102t030405,5z").?;
    try std.testing.expectEqual(civil.Date{ .year = -1, .month = 1, .day = 2 }, compact.date);
    try std.testing.expectEqual(.utc, std.meta.activeTag(compact.zone));
    try std.testing.expectEqual(500_000_000, compact.time.?.nanosecond);
    try std.testing.expectEqual(59, parseDateTime("2016-12-31 23:59:60").?.time.?.second);
    try std.testing.expectEqual(null, parseDateTime("2020-01-01[u-ca=a][!foo-b=1]"));
    try std.testing.expectEqualStrings("a", parseDateTime("2020-01-01[u-ca=a][u-ca=b]").?.calendar.?);

    for ([_][]const u8{
        "",                      "2020-02-30",                 "2021-02-29",                  "2020-0101",            "202001-01",
        "-000000-01-01",         "2020-01-01T",                "2020-01-01T24",               "2020-01-01T0:00",      "2020-01-01T00:0000",
        "2020-01-01T0000:00",    "2020-01-01T00:00:61",        "2020-01-01T00:00:00.",        "2020-01-01Z",          "2020-01-01T00+24:00",
        "2020-01-01T00+00:0000", "2020-01-01T00:00+00:00:60",  "2020-01-01T00[UTC][UTC]",     "2020-01-01[x=y][UTC]", "2020-01-01[X=y]",
        "2020-01-01[x=]",        "2020-01-01[x=a--b]",         "2020-01-01[u-ca=a][!u-ca=b]", "2020-01-01[/a]",       "2020-01-01[+01:00:00]",
        "2020-01-01[UTC",        "2020-01-01T00:00\u{2212}01", "2020-01-01T00.5",             "2020-01-01T00:00.5",   "2020-01-01 ",
    }) |text| {
        errdefer std.debug.print("accepted {s}\n", .{text});
        try std.testing.expectEqual(null, parseDateTime(text));
    }
    try std.testing.expectEqual(-90, parseOffsetMinutes("-0130"));
    try std.testing.expectEqual(null, parseOffsetMinutes("+01:30:00"));
}

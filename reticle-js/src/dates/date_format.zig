//! Text of a time value, as Date methods return it.

const std = @import("std");
const time_value = @import("time_value.zig");

const Fields = time_value.Fields;
const Zone = time_value.Zone;

/// Room for every form, apart from the name of the time zone.
pub const max_len = 64;

const weekdays = [_][]const u8{ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

fn print(buf: []u8, comptime format: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buf, format, args) catch unreachable;
}

const Year = struct { sign: []const u8, digits: u32 };

fn yearOf(f: Fields) Year {
    return .{ .sign = if (f.date.year < 0) "-" else "", .digits = @abs(f.date.year) };
}

/// `1970-01-01T00:00:00.000Z`
pub fn iso(buf: []u8, time: f64) []const u8 {
    const f = time_value.fields(time);
    var year_buf: [8]u8 = undefined;
    const year = if (f.date.year >= 0 and f.date.year <= 9999)
        print(&year_buf, "{d:0>4}", .{@abs(f.date.year)})
    else
        print(&year_buf, "{c}{d:0>6}", .{ @as(u8, if (f.date.year < 0) '-' else '+'), @abs(f.date.year) });
    return print(buf, "{s}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}Z", .{
        year, f.date.month, f.date.day, f.hour, f.minute, f.second, f.ms,
    });
}

/// `Thu, 01 Jan 1970 00:00:00 GMT`
pub fn utc(buf: []u8, time: f64) []const u8 {
    const f = time_value.fields(time);
    const year = yearOf(f);
    return print(buf, "{s}, {d:0>2} {s} {s}{d:0>4} {d:0>2}:{d:0>2}:{d:0>2} GMT", .{
        weekdays[f.weekday], f.date.day, months[f.date.month - 1], year.sign, year.digits, f.hour, f.minute, f.second,
    });
}

/// `Thu Jan 01 1970`
pub fn date(buf: []u8, time: f64, zone: Zone) []const u8 {
    const f = time_value.fields(zone.toLocal(time));
    const year = yearOf(f);
    return print(buf, "{s} {s} {d:0>2} {s}{d:0>4}", .{
        weekdays[f.weekday], months[f.date.month - 1], f.date.day, year.sign, year.digits,
    });
}

/// `00:00:00 GMT+0000`, which the name of the time zone follows.
pub fn timeOfDay(buf: []u8, time: f64, zone: Zone) []const u8 {
    const f = time_value.fields(zone.toLocal(time));
    const offset: u32 = @abs(zone.offset_minutes);
    return print(buf, "{d:0>2}:{d:0>2}:{d:0>2} GMT{c}{d:0>2}{d:0>2}", .{
        f.hour, f.minute, f.second, @as(u8, if (zone.offset_minutes < 0) '-' else '+'), offset / 60, offset % 60,
    });
}

/// `1/1/1970`
pub fn localeDate(buf: []u8, time: f64, zone: Zone) []const u8 {
    const f = time_value.fields(zone.toLocal(time));
    // Years before 1 count back from it, without a sign.
    const year = if (f.date.year > 0) f.date.year else 1 - f.date.year;
    return print(buf, "{d}/{d}/{d}", .{ f.date.month, f.date.day, @abs(year) });
}

/// `01/01/1970 00:00:00`
pub fn numeric(buf: []u8, time: f64, zone: Zone) []const u8 {
    const f = time_value.fields(zone.toLocal(time));
    return print(buf, "{d:0>2}/{d:0>2}/{d:0>4} {d:0>2}:{d:0>2}:{d:0>2}", .{ f.date.month, f.date.day, @abs(f.date.year), f.hour, f.minute, f.second });
}

/// `12:00:00 AM`
pub fn localeTime(buf: []u8, time: f64, zone: Zone) []const u8 {
    const f = time_value.fields(zone.toLocal(time));
    return print(buf, "{d}:{d:0>2}:{d:0>2} {s}", .{
        (@as(u32, f.hour) + 11) % 12 + 1, f.minute, f.second, if (f.hour < 12) "AM" else "PM",
    });
}

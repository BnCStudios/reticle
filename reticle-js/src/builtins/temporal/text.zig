//! Writing the dates and times of Temporal.

const std = @import("std");
const civil = @import("../../dates/civil.zig");
const durations = @import("../../dates/duration.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");

const Writer = std.Io.Writer;

/// Room for a date, a time, an offset and annotations.
pub const max = 128;

pub fn writeYear(writer: *Writer, year: i32) Writer.Error!void {
    if (year >= 0 and year <= 9999) return writer.print("{d:0>4}", .{@abs(year)});
    try writer.print("{c}{d:0>6}", .{ @as(u8, if (year < 0) '-' else '+'), @abs(year) });
}

pub fn writeDate(writer: *Writer, date: civil.Date) Writer.Error!void {
    try writeYear(writer, date.year);
    try writer.print("-{d:0>2}-{d:0>2}", .{ date.month, date.day });
}

/// Write a part of `date`, or all of it next to a calendar, which could otherwise not tell
/// what the part means.
pub fn writePartial(writer: *Writer, date: civil.Date, part: enum { year_month, month_day }, show: opts.ShowCalendar) Writer.Error!void {
    if (show == .always or show == .critical) {
        try writeDate(writer, date);
        return writeCalendar(writer, show);
    }
    switch (part) {
        .year_month => {
            try writeYear(writer, date.year);
            try writer.print("-{d:0>2}", .{date.month});
        },
        .month_day => try writer.print("{d:0>2}-{d:0>2}", .{ date.month, date.day }),
    }
}

/// Write the nanoseconds since midnight as a time.
pub fn writeTime(writer: *Writer, time: i64, precision: opts.Precision) Writer.Error!void {
    const ns: u64 = @intCast(time);
    const minutes = ns / 60_000_000_000;
    try writer.print("{d:0>2}:{d:0>2}", .{ minutes / 60, minutes % 60 });
    if (precision.minutes_only) return;
    try writer.print(":{d:0>2}", .{ns / 1_000_000_000 % 60});
    try durations.writeFraction(writer, @intCast(ns % 1_000_000_000), precision.digits);
}

pub fn writeDateTime(writer: *Writer, date_time: plain.DateTime, precision: opts.Precision) Writer.Error!void {
    try writeDate(writer, date_time.date);
    try writer.writeByte('T');
    try writeTime(writer, date_time.time, precision);
}

pub fn writeCalendar(writer: *Writer, show: opts.ShowCalendar) Writer.Error!void {
    switch (show) {
        .auto, .never => {},
        .always => try writer.writeAll("[u-ca=iso8601]"),
        .critical => try writer.writeAll("[!u-ca=iso8601]"),
    }
}

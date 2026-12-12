//! The deterministic ECMA-262 Date Time String Format. Nonconforming
//! strings are not reinterpreted with host locale or a system time zone.
const std = @import("std");
const date_time = @import("date_time.zig");

pub const Parsed = union(enum) {
    utc_epoch_ms: i64,
    invalid_iso,
    held_local_time,
    held_other_form,
};

const Cursor = struct {
    source: []const u8,
    at: usize = 0,

    fn end(self: Cursor) bool {
        return self.at == self.source.len;
    }

    fn take(self: *Cursor, expected: u8) bool {
        if (self.end() or self.source[self.at] != expected) return false;
        self.at += 1;
        return true;
    }

    fn decimal(self: *Cursor, count: usize) ?u32 {
        if (count > self.source.len - self.at) return null;
        var result: u32 = 0;
        for (self.source[self.at..][0..count]) |byte| {
            if (!std.ascii.isDigit(byte)) return null;
            result = 10 * result + (byte - '0');
        }
        self.at += count;
        return result;
    }
};

pub fn parse(input: []const u8) Parsed {
    if (input.len < 4 or input.len > 32) return .held_other_form;
    var cursor: Cursor = .{ .source = input };
    const negative = cursor.take('-');
    const expanded = negative or cursor.take('+');
    const magnitude = cursor.decimal(if (expanded) 6 else 4) orelse return .held_other_form;
    const signed_year = if (negative) -@as(i32, @intCast(magnitude)) else @as(i32, @intCast(magnitude));
    const month = if (cursor.take('-')) cursor.decimal(2) orelse return .held_other_form else 1;
    const day = if (cursor.at > (if (expanded) @as(usize, 7) else 4) and cursor.take('-'))
        cursor.decimal(2) orelse return .held_other_form
    else
        1;
    const bad_date = (negative and magnitude == 0) or month < 1 or month > 12 or day < 1 or day > 31;

    var fields: date_time.Inputs = .{
        .year = @floatFromInt(signed_year),
        .month = @as(f64, @floatFromInt(month)) - 1,
        .date = @floatFromInt(day),
    };
    if (cursor.end()) {
        // Invalid date-only forms are eligible for a legacy fallback in
        // browsers. In particular -000000-01-01 is locale-dependent in
        // Chromium. Never substitute a purported deterministic NaN.
        if (bad_date) return .held_other_form;
        return finish(fields, 0);
    }
    if (!cursor.take('T')) return .held_other_form;
    const hour = cursor.decimal(2) orelse return .held_other_form;
    if (!cursor.take(':')) return .held_other_form;
    const minute = cursor.decimal(2) orelse return .held_other_form;
    var second: u32 = 0;
    var milli: u32 = 0;
    if (cursor.take(':')) {
        second = cursor.decimal(2) orelse return .held_other_form;
        if (cursor.take('.')) milli = cursor.decimal(3) orelse return .held_other_form;
    }
    fields.hours = @floatFromInt(hour);
    fields.minutes = @floatFromInt(minute);
    fields.seconds = @floatFromInt(second);
    fields.milliseconds = @floatFromInt(milli);

    var offset: ?i32 = null;
    var bad_offset = false;
    if (cursor.take('Z')) {
        offset = 0;
    } else {
        const west = cursor.take('-');
        if (west or cursor.take('+')) {
            const offset_hours = cursor.decimal(2) orelse return .held_other_form;
            if (!cursor.take(':')) return .held_other_form;
            const offset_minutes = cursor.decimal(2) orelse return .held_other_form;
            bad_offset = offset_hours > 23 or offset_minutes > 59;
            const total: i32 = @intCast(offset_hours * 60 + offset_minutes);
            offset = if (west) -total else total;
        }
    }
    if (!cursor.end()) return .held_other_form;
    if (bad_date or bad_offset or hour > 24 or minute > 59 or second > 59 or
        (hour == 24 and (minute != 0 or second != 0 or milli != 0))) return .invalid_iso;
    // A valid date-time without an offset requires local zone rules.
    return finish(fields, offset orelse return .held_local_time);
}

fn finish(fields: date_time.Inputs, offset: i32) Parsed {
    return switch (date_time.utcWithOffset(fields, offset)) {
        .invalid => .invalid_iso,
        .epoch_ms => |ms| .{ .utc_epoch_ms = ms },
    };
}

test "bounded Date Time String Format recognizes rather than guessing" {
    const states = [_]struct { text: []const u8, want: Parsed }{
        .{ .text = "1970", .want = .{ .utc_epoch_ms = 0 } },
        .{ .text = "1970-01", .want = .{ .utc_epoch_ms = 0 } },
        .{ .text = "1970-01T00:01Z", .want = .{ .utc_epoch_ms = 60_000 } },
        .{ .text = "1970-01-01T00:01:02.003Z", .want = .{ .utc_epoch_ms = 62_003 } },
        .{ .text = "1970-01-01T00:01:02.3Z", .want = .held_other_form },
        .{ .text = "1970-01-01T00:00", .want = .held_local_time },
        .{ .text = "1970-01-01T00:00+1234", .want = .held_other_form },
        .{ .text = "1970-01-01T00:00+23:59", .want = .{ .utc_epoch_ms = -86_340_000 } },
        .{ .text = "1970-01-01T00:00+24:00", .want = .invalid_iso },
        .{ .text = "2000-02-29T24:00:00.000Z", .want = .{ .utc_epoch_ms = 951_868_800_000 } },
        .{ .text = "2000-02-29T24:00:00.001Z", .want = .invalid_iso },
        .{ .text = "2020-02-30", .want = .{ .utc_epoch_ms = 1_583_020_800_000 } },
        .{ .text = "-000000-01-01", .want = .held_other_form },
        .{ .text = "-000000-01-01T00:00Z", .want = .invalid_iso },
        .{ .text = "+000000", .want = .{ .utc_epoch_ms = -62_167_219_200_000 } },
        .{ .text = "+275760-09-13T23:59+23:59", .want = .{ .utc_epoch_ms = date_time.max_epoch_ms } },
        .{ .text = "+275760-09-13T23:59:00.001+23:59", .want = .invalid_iso },
        .{ .text = "-271821-04-19T00:01-23:59", .want = .{ .utc_epoch_ms = -date_time.max_epoch_ms } },
        .{ .text = "-271821-04-19T00:00:59.999-23:59", .want = .invalid_iso },
        .{ .text = "Thu, 01 Jan 1970 00:00:00 GMT", .want = .held_other_form },
    };
    for (states) |row| try std.testing.expectEqual(row.want, parse(row.text));
}

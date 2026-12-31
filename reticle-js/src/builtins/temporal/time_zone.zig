//! Time zones as Temporal gets them. Those with names other than UTC are not
//! there yet.

const std = @import("std");
const iso_text = @import("../../dates/iso_text.zig");
const plain = @import("../../dates/plain.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

const minute = units.Unit.minute.nanoseconds();

/// A time zone whose offset from UTC never changes.
pub const Zone = struct {
    /// Minutes to add to UTC, less than a day.
    offset: i16 = 0,
    /// Whether it is called `UTC` and not by its offset. The two are different zones.
    is_utc: bool = false,

    pub const utc: Zone = .{ .is_utc = true };

    pub fn nanoseconds(self: Zone) i64 {
        return @as(i64, self.offset) * minute;
    }

    /// `GetISODateTimeFor`
    pub fn local(self: Zone, ns: i128) plain.DateTime {
        return .fromNanoseconds(ns + self.nanoseconds());
    }

    /// `GetEpochNanosecondsFor`: every local time belongs to one instant here, so that
    /// there is nothing to disambiguate.
    pub fn instant(self: Zone, date_time: plain.DateTime) plain.OutOfRange!i128 {
        const origin: plain.Origin = .{ .at = date_time, .offset = self.offset };
        return origin.instant(date_time);
    }

    pub fn write(self: Zone, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.is_utc) try writer.writeAll("UTC") else try writeOffset(writer, self.offset);
    }
};

/// Write minutes from UTC as `+01:30`.
pub fn writeOffset(writer: *std.Io.Writer, minutes: i16) std.Io.Writer.Error!void {
    const amount = @abs(minutes);
    try writer.print("{c}{d:0>2}:{d:0>2}", .{ @as(u8, if (minutes < 0) '-' else '+'), amount / 60, amount % 60 });
}

/// `ToTemporalTimeZoneIdentifier`
pub fn fromValue(vm: *Vm, val: Value) Error!Zone {
    if (zoned_date_time.Slot.of(val)) |state| return state.zone;
    const text = try needText(vm, val);
    if (ofName(text)) |zone| return zone;
    if (iso_text.parseDateTime(text)) |parsed| {
        if (parsed.zone_name) |name| {
            if (ofName(name)) |zone| return zone;
        } else switch (parsed.zone) {
            .none => {},
            .utc => return .utc,
            .offset => |offset| if (!offset.has_seconds) {
                return .{ .offset = @intCast(@divExact(offset.nanoseconds, minute)) };
            },
        }
    }
    return unknown(vm);
}

/// The time zone whose name, and nothing more, is in `val`.
pub fn fromName(vm: *Vm, val: Value) Error!Zone {
    return ofName(try needText(vm, val)) orelse unknown(vm);
}

fn needText(vm: *Vm, val: Value) Error![]const u8 {
    if (val != .string) return vm.throwJsError("TypeError", "A time zone must be a string");
    const text = val.string.bytes;
    try vm.chargeText(text.len);
    return text;
}

pub fn unknown(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "Unknown time zone");
}

pub fn ofName(name: []const u8) ?Zone {
    if (std.ascii.eqlIgnoreCase(name, "UTC")) return .utc;
    return .{ .offset = iso_text.parseOffsetMinutes(name) orelse return null };
}

/// `SystemTimeZoneIdentifier`
pub fn ofSystem(vm: *const Vm) Zone {
    const offset = vm.limits.time_zone.offset_minutes;
    return if (offset == 0) .utc else .{ .offset = offset };
}

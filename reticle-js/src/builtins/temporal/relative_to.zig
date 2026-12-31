//! The option `relativeTo` of Temporal.Duration: where a duration starts, which
//! gives its years, months and weeks a length.

const civil = @import("../../dates/civil.zig");
const durations = @import("../../dates/duration.zig");
const fields_mod = @import("fields.zig");
const iso_text = @import("../../dates/iso_text.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");
const plain_date = @import("plain_date.zig");
const plain_date_time = @import("plain_date_time.zig");
const time_zone = @import("time_zone.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const Duration = durations.Duration;
const Error = vm_mod.Error;
const Origin = plain.Origin;
const OutOfRange = plain.OutOfRange;
const Value = value.Value;
const Vm = vm_mod.Vm;

const all_fields = [_]fields_mod.Field{
    .day, .hour, .microsecond, .millisecond, .minute, .month, .monthCode, .nanosecond, .offset, .second, .timeZone, .year,
};

/// Where `duration` ends, as `Origin.instant` gives it, and the local time then.
pub const End = struct {
    local: plain.DateTime,
    instant: i128,

    pub fn init(start: Origin, duration: Duration) OutOfRange!End {
        const time = start.at.time + (duration.timeWithDays() catch unreachable);
        var date: plain.DateDuration = .withoutDays(duration);
        date.days = @intCast(@divFloor(time, plain.day));
        const local: plain.DateTime = .{ .date = try plain.addDate(start.at.date, date, .constrain), .time = @intCast(@mod(time, plain.day)) };
        return .{ .local = local, .instant = try start.instant(local) };
    }
};

/// How many nanoseconds `duration` has. Without a time zone, only the end of its
/// years, months and weeks has to be in range.
pub fn length(start: Origin, duration: Duration) OutOfRange!i128 {
    if (start.offset != null) return (try End.init(start, duration)).instant - try start.instant(start.at);
    const end = try plain.addDate(start.at.date, .withoutDays(duration), .constrain);
    const days = civil.toDays(end) - civil.toDays(start.at.date);
    const result = @as(i128, days) * plain.day + (duration.timeWithDays() catch unreachable);
    return if (@abs(result) > durations.max_time) error.OutOfRange else result;
}

/// `GetTemporalRelativeToOption`
pub fn read(vm: *Vm, options: Value) Error!?Origin {
    const val = try opts.get(vm, options, "relativeTo");
    if (val == .undefined) return null;
    const start = if (val == .string)
        try fromText(vm, val.string.bytes)
    else if (val.isObjectLike())
        try fromObject(vm, val)
    else
        return vm.throwJsError("TypeError", "relativeTo must be an object or a string");
    _ = start.instant(start.at) catch return outOfRange(vm);
    return start;
}

pub fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The duration leaves the range of dates");
}

fn fromObject(vm: *Vm, obj: Value) Error!Origin {
    if (plain_date.Slot.of(obj)) |state| return .{ .at = .{ .date = state.date } };
    if (plain_date_time.Slot.of(obj)) |state| return .{ .at = .{ .date = state.date_time.date } };
    if (zoned_date_time.Slot.of(obj)) |state| return state.origin();
    try fields_mod.readCalendar(vm, obj);
    const fields: fields_mod.Fields = try .read(vm, obj, &all_fields);
    const date = try fields.toDate(vm, .constrain);
    const time = try fields.toTime(vm, .constrain);
    const zone = fields.zone orelse return .{ .at = .{ .date = date } };
    if (fields.offset) |offset| if (offset != zone.nanoseconds()) return wrongOffset(vm);
    return .{ .at = .{ .date = date, .time = time }, .offset = zone.offset };
}

fn wrongOffset(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The offset is not that of the time zone");
}

fn fromText(vm: *Vm, text: []const u8) Error!Origin {
    try vm.chargeText(text.len);
    const parsed = iso_text.parseDateTime(text) orelse return invalidText(vm);
    if (parsed.calendar) |name| try fields_mod.checkCalendarName(vm, name);
    const name = parsed.zone_name orelse {
        if (parsed.zone == .utc) return invalidText(vm);
        return .{ .at = .{ .date = plain.dateFromDays(civil.toDays(parsed.date)) catch return outOfRange(vm) } };
    };
    const zone = time_zone.ofName(name) orelse return time_zone.unknown(vm);
    var ns = parsed.nanoseconds();
    switch (parsed.zone) {
        .none => {},
        .utc => ns += zone.nanoseconds(),
        .offset => |offset| {
            plain.checkDays(parsed.date) catch return outOfRange(vm);
            if (offset.nanoseconds != zone.nanoseconds()) return wrongOffset(vm);
        },
    }
    return .{ .at = .fromNanoseconds(ns), .offset = zone.offset };
}

fn invalidText(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "Invalid text for relativeTo");
}

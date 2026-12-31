//! What the Temporal classes with dates or times share: reading the fields of
//! objects, the calendar, and the getters. The only calendar is `iso8601`.

const std = @import("std");
const civil = @import("../../dates/civil.zig");
const common = @import("../common.zig");
const install_fn = @import("../install.zig");
const iso_text = @import("../../dates/iso_text.zig");
const plain = @import("../../dates/plain.zig");
const plain_date = @import("plain_date.zig");
const plain_date_time = @import("plain_date_time.zig");
const plain_month_day = @import("plain_month_day.zig");
const plain_time = @import("plain_time.zig");
const plain_year_month = @import("plain_year_month.zig");
const time_zone = @import("time_zone.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const Date = civil.Date;
const Error = vm_mod.Error;
const Overflow = plain.Overflow;
const Unit = units.Unit;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// In the order in which they are read, that of the alphabet.
pub const Field = enum { day, hour, microsecond, millisecond, minute, month, monthCode, nanosecond, offset, second, timeZone, year };

pub const date_fields = [_]Field{ .day, .month, .monthCode, .year };
pub const time_fields = [_]Field{ .hour, .microsecond, .millisecond, .minute, .nanosecond, .second };

const time_units = [_]struct { Field, Unit }{
    .{ .hour, .hour },               .{ .minute, .minute },           .{ .second, .second },
    .{ .millisecond, .millisecond }, .{ .microsecond, .microsecond }, .{ .nanosecond, .nanosecond },
};

/// `ToIntegerWithTruncation`
pub fn toInteger(vm: *Vm, val: Value) Error!f64 {
    const n = try vm.toNumber(val);
    if (!std.math.isFinite(n)) return vm.throwJsError("RangeError", "The number must be finite");
    return @trunc(n) + 0.0;
}

fn toPositiveInteger(vm: *Vm, val: Value) Error!f64 {
    const n = try toInteger(vm, val);
    return if (n <= 0) vm.throwJsError("RangeError", "The number must be positive") else n;
}

fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "A field of the date or time is out of range");
}

/// The fields that an object has.
pub const Fields = struct {
    numbers: std.EnumArray(Field, ?f64) = .initFill(null),
    /// The digits of a month code, and whether an L follows them.
    month_code: ?struct { number: u8, is_leap: bool } = null,
    /// From UTC, in nanoseconds.
    offset: ?i64 = null,
    zone: ?time_zone.Zone = null,

    pub fn ofDate(date: Date) Fields {
        var result: Fields = .{ .month_code = .{ .number = date.month, .is_leap = false } };
        result.numbers.set(.year, @floatFromInt(date.year));
        result.numbers.set(.day, @floatFromInt(date.day));
        return result;
    }

    pub fn setTime(self: *Fields, time: i64) void {
        for (time_units) |entry| {
            const unit = entry[1];
            const count = @mod(@divFloor(time, unit.nanoseconds()), unit.perLarger().?);
            self.numbers.set(entry[0], @floatFromInt(count));
        }
    }

    /// Read `names` from `obj`, which must have one of them.
    pub fn read(vm: *Vm, obj: Value, comptime names: []const Field) Error!Fields {
        return readNeeding(vm, obj, names, null);
    }

    /// `read` where the field `needed` must not be missing.
    pub fn readNeeding(vm: *Vm, obj: Value, comptime names: []const Field, comptime needed: ?Field) Error!Fields {
        comptime std.debug.assert(std.sort.isSorted(Field, names, {}, struct {
            fn lessThan(_: void, a: Field, b: Field) bool {
                return @backingInt(a) < @backingInt(b);
            }
        }.lessThan));
        var result: Fields = .{};
        var found = false;
        inline for (names) |name| {
            const val = try vm.getNamed(obj, @tagName(name));
            if (val != .undefined) {
                found = true;
                switch (name) {
                    .monthCode => {
                        const prim = try vm.toPrimitive(val, .string);
                        if (prim != .string) return vm.throwJsError("TypeError", "monthCode must be a string");
                        const text = prim.string.bytes;
                        const is_leap = text.len == 4 and text[3] == 'L';
                        if ((text.len != 3 and !is_leap) or text[0] != 'M' or !std.ascii.isDigit(text[1]) or !std.ascii.isDigit(text[2]) or
                            std.mem.eql(u8, text, "M00")) return vm.throwJsError("RangeError", "Invalid monthCode");
                        result.month_code = .{ .number = (text[1] - '0') * 10 + text[2] - '0', .is_leap = is_leap };
                    },
                    .offset => {
                        const prim = try vm.toPrimitive(val, .string);
                        if (prim != .string) return vm.throwJsError("TypeError", "offset must be a string");
                        const parsed = iso_text.parseOffset(prim.string.bytes);
                        result.offset = (parsed orelse return vm.throwJsError("RangeError", "Invalid offset")).nanoseconds;
                    },
                    .timeZone => result.zone = try time_zone.fromValue(vm, val),
                    .day, .month => result.numbers.set(name, try toPositiveInteger(vm, val)),
                    else => result.numbers.set(name, try toInteger(vm, val)),
                }
            } else if (name == needed) return vm.throwJsError("TypeError", "The " ++ @tagName(name) ++ " is missing");
        }
        if (!found) return vm.throwJsError("TypeError", "The object has no field of a date or time");
        return result;
    }

    /// These with those of `newer` instead, where it has any.
    pub fn merge(self: Fields, newer: Fields) Fields {
        var result = self;
        for (&result.numbers.values, newer.numbers.values) |*n, given| n.* = given orelse n.*;
        result.offset = newer.offset orelse self.offset;
        if (newer.month_code != null or newer.numbers.get(.month) != null) {
            result.month_code = newer.month_code;
            result.numbers.set(.month, newer.numbers.get(.month));
        }
        return result;
    }

    /// `CalendarDateFromFields`
    pub fn toDate(self: Fields, vm: *Vm, overflow: Overflow) Error!Date {
        const year = self.numbers.get(.year) orelse return vm.throwJsError("TypeError", "The year is missing");
        const day = self.numbers.get(.day) orelse return vm.throwJsError("TypeError", "The day is missing");
        return dateFrom(year, try self.toMonth(vm), day, overflow) catch outOfRange(vm);
    }

    /// `CalendarYearMonthFromFields`: the first day of the month.
    pub fn toYearMonth(self: Fields, vm: *Vm, overflow: Overflow) Error!Date {
        const year = self.numbers.get(.year) orelse return vm.throwJsError("TypeError", "The year is missing");
        const date = regulate(year, try self.toMonth(vm), 1, overflow) catch return outOfRange(vm);
        plain.checkYearMonth(date) catch return outOfRange(vm);
        return date;
    }

    /// `CalendarMonthDayFromFields`: a date in `iso_text.reference_year`. A year only
    /// says whether February has 29 days, and can be any number.
    pub fn toMonthDay(self: Fields, vm: *Vm, overflow: Overflow) Error!Date {
        const day = self.numbers.get(.day) orelse return vm.throwJsError("TypeError", "The day is missing");
        const month = try self.toMonth(vm);
        const year = @mod(self.numbers.get(.year) orelse iso_text.reference_year, 400);
        var date = regulate(year, month, day, overflow) catch return outOfRange(vm);
        date.year = iso_text.reference_year;
        return date;
    }

    pub fn toDateTime(self: Fields, vm: *Vm, overflow: Overflow) Error!plain.DateTime {
        return .{ .date = try self.toDate(vm, overflow), .time = try self.toTime(vm, overflow) };
    }

    /// The month that both of its fields agree on. It can still be out of range.
    fn toMonth(self: Fields, vm: *Vm) Error!f64 {
        if (self.month_code == null and self.numbers.get(.month) == null) return vm.throwJsError("TypeError", "The month is missing");
        const month = self.numbers.get(.month) orelse @as(f64, @floatFromInt(self.month_code.?.number));
        if (self.month_code) |code| {
            if (code.is_leap or code.number > 12 or @as(f64, @floatFromInt(code.number)) != month) {
                return vm.throwJsError("RangeError", "The calendar has no such month");
            }
        }
        return month;
    }

    /// `RegulateTime`: missing fields count as 0.
    pub fn toTime(self: Fields, vm: *Vm, overflow: Overflow) Error!i64 {
        var time: i64 = 0;
        for (time_units) |entry| {
            const n = self.numbers.get(entry[0]) orelse 0;
            const unit = entry[1];
            const last: f64 = @floatFromInt(unit.perLarger().? - 1);
            if (overflow == .reject and !(n >= 0 and n <= last)) return outOfRange(vm);
            time += @as(i64, @intFromFloat(std.math.clamp(n, 0, last))) * unit.nanoseconds();
        }
        return time;
    }
};

/// A date within the limits of Temporal from integers of any size.
fn dateFrom(year: f64, month: f64, day: f64, overflow: Overflow) plain.OutOfRange!Date {
    return plain.dateFromDays(civil.toDays(try regulate(year, month, day, overflow)));
}

/// `RegulateISODate`: a date in years far beyond the limits of Temporal.
pub fn regulate(year: f64, month: f64, day: f64, overflow: Overflow) plain.OutOfRange!Date {
    if (!(@abs(year) <= 1e6)) return error.OutOfRange;
    if (overflow == .reject and !(month >= 1 and month <= 12)) return error.OutOfRange;
    const y: i32 = @intFromFloat(year);
    const m: u8 = @intFromFloat(std.math.clamp(month, 1, 12));
    const last: f64 = @floatFromInt(civil.daysInMonth(y, m));
    if (overflow == .reject and !(day >= 1 and day <= last)) return error.OutOfRange;
    return .{ .year = y, .month = m, .day = @intFromFloat(std.math.clamp(day, 1, last)) };
}

/// The numbers that a constructor got for a date and, after it, for a time. Those
/// of the time default to 0.
pub fn fromArguments(vm: *Vm, args: []const Value, comptime has_date: bool, comptime has_time: bool) Error![9]f64 {
    var numbers: [9]f64 = @splat(0);
    const first = if (has_date) 0 else 3;
    const last = if (has_time) 9 else 3;
    for (numbers[first..last], first.., 0..) |*n, place, i| {
        const val = common.arg(args, i);
        if (place < 3 or val != .undefined) n.* = try toInteger(vm, val);
    }
    return numbers;
}

pub fn dateOf(vm: *Vm, numbers: [9]f64) Error!Date {
    return dateFrom(numbers[0], numbers[1], numbers[2], .reject) catch outOfRange(vm);
}

pub fn timeOf(vm: *Vm, numbers: [9]f64) Error!i64 {
    var result: Fields = .{};
    for (time_units, numbers[3..]) |entry, n| result.numbers.set(entry[0], n);
    return result.toTime(vm, .reject);
}

/// The calendar in an argument of a constructor.
pub fn checkCalendar(vm: *Vm, val: Value) Error!void {
    if (val == .undefined) return;
    if (val != .string) return vm.throwJsError("TypeError", "A calendar must be a string");
    try checkCalendarName(vm, val.string.bytes);
}

/// `CanonicalizeCalendar`
pub fn checkCalendarName(vm: *Vm, name: []const u8) Error!void {
    if (!std.ascii.eqlIgnoreCase(name, "iso8601")) return vm.throwJsError("RangeError", "Unknown calendar");
}

/// `ToTemporalCalendarIdentifier`
pub fn toCalendar(vm: *Vm, val: Value) Error!void {
    if (hasCalendar(val)) return;
    if (val != .string) return vm.throwJsError("TypeError", "A calendar must be a string or an object that has one");
    const text = val.string.bytes;
    try vm.chargeText(text.len);
    try checkCalendarName(vm, iso_text.parseCalendar(text) orelse "");
}

/// Check the calendar that `obj` names, if it does.
pub fn readCalendar(vm: *Vm, obj: Value) Error!void {
    if (hasCalendar(obj)) return;
    const val = try vm.getNamed(obj, "calendar");
    if (val != .undefined) try toCalendar(vm, val);
}

fn hasCalendar(val: Value) bool {
    inline for (.{ plain_date, plain_date_time, plain_month_day, plain_year_month, zoned_date_time }) |class| {
        if (class.Slot.of(val) != null) return true;
    }
    return false;
}

/// The argument of `with`: an object that is not of Temporal and names neither a
/// calendar nor a time zone.
pub fn needPartial(vm: *Vm, val: Value) Error!void {
    if (!val.isObjectLike()) return vm.throwJsError("TypeError", "with() needs an object");
    if (!hasCalendar(val) and plain_time.Slot.of(val) == null) {
        const calendar = try vm.getNamed(val, "calendar");
        if (calendar == .undefined and try vm.getNamed(val, "timeZone") == .undefined) return;
    }
    return vm.throwJsError("TypeError", "with() needs a plain object without calendar and timeZone");
}

/// Text that must be a date, without a time zone that says which instant it is.
pub fn parseText(vm: *Vm, val: Value) Error!iso_text.DateTime {
    return parseTextWith(vm, val, iso_text.parseDateTime);
}

/// `parseText` for text that `parse` takes.
pub fn parseTextWith(vm: *Vm, val: Value, comptime parse: fn ([]const u8) ?iso_text.DateTime) Error!iso_text.DateTime {
    if (val != .string) return vm.throwJsError("TypeError", "A date must be an object or a string");
    const text = val.string.bytes;
    try vm.chargeText(text.len);
    const parsed = parse(text);
    if (parsed == null or parsed.?.zone == .utc) return vm.throwJsError("RangeError", "Invalid date text");
    if (parsed.?.calendar) |name| try checkCalendarName(vm, name);
    return parsed.?;
}

/// The getters of a class that has a date; `read` gets that.
pub fn installDate(vm: *Vm, proto: *value.JsObject, comptime read: fn (*Vm, Value) Error!Date) Error!void {
    try installGetters(vm, proto, read, comptime std.enums.values(DateGetter));
}

/// Some of the getters of `installDate`.
pub fn installGetters(vm: *Vm, proto: *value.JsObject, comptime read: fn (*Vm, Value) Error!Date, comptime names: []const DateGetter) Error!void {
    inline for (names) |which| {
        try install_fn.getter(vm, proto, @tagName(which), common.native(struct {
            fn get(inner: *Vm, this: Value, _: []const Value) Error!Value {
                return which.of(inner, try read(inner, this));
            }
        }.get));
    }
}

pub const DateGetter = enum {
    calendarId,
    era,
    eraYear,
    year,
    month,
    monthCode,
    day,
    dayOfWeek,
    dayOfYear,
    weekOfYear,
    yearOfWeek,
    daysInWeek,
    daysInMonth,
    daysInYear,
    monthsInYear,
    inLeapYear,

    fn of(comptime self: DateGetter, vm: *Vm, date: Date) Error!Value {
        const n: i64 = switch (self) {
            .calendarId => return .{ .string = try vm.heap.newString("iso8601") },
            .era, .eraYear => return .undefined,
            .monthCode => {
                var buf: [3]u8 = undefined;
                return .{ .string = try vm.heap.newString(std.fmt.bufPrint(&buf, "M{d:0>2}", .{date.month}) catch unreachable) };
            },
            .inLeapYear => return .{ .bool_val = civil.isLeapYear(date.year) },
            .year => date.year,
            .month => date.month,
            .day => date.day,
            // Sunday is the last day of the week.
            .dayOfWeek => @mod(@as(i64, civil.weekday(civil.toDays(date))) + 6, 7) + 1,
            .dayOfYear => civil.toDays(date) - civil.daysToMonth(date.year, 1) + 1,
            .weekOfYear => plain.weekOf(date).week,
            .yearOfWeek => plain.weekOf(date).year,
            .daysInWeek => 7,
            .daysInMonth => civil.daysInMonth(date.year, date.month),
            .daysInYear => if (civil.isLeapYear(date.year)) 366 else 365,
            .monthsInYear => 12,
        };
        return .{ .number = @floatFromInt(n) };
    }
};

/// The getters of a class that has a time; `read` gets the nanoseconds since midnight.
pub fn installTime(vm: *Vm, proto: *value.JsObject, comptime read: fn (*Vm, Value) Error!i64) Error!void {
    inline for (time_units) |entry| {
        try install_fn.getter(vm, proto, @tagName(entry[0]), common.native(struct {
            fn get(inner: *Vm, this: Value, _: []const Value) Error!Value {
                const unit = comptime entry[1];
                const time = try read(inner, this);
                return .{ .number = @floatFromInt(@mod(@divFloor(time, unit.nanoseconds()), unit.perLarger().?)) };
            }
        }.get));
    }
}

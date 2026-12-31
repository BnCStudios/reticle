//! Reading the options objects of Temporal. The order of the reads can be seen by
//! script, so callers read in the order of the specification, which is that of
//! the alphabet, and check combinations afterwards.

const std = @import("std");
const durations = @import("../../dates/duration.zig");
const plain = @import("../../dates/plain.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");

const Digits = durations.Digits;
const Error = vm_mod.Error;
const Overflow = plain.Overflow;
const RoundingMode = units.RoundingMode;
const Unit = units.Unit;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// `GetOptionsObject`. `undefined` stands for an object without options.
pub fn object(vm: *Vm, val: Value) Error!Value {
    if (val == .undefined or val.isObjectLike()) return val;
    return vm.throwJsError("TypeError", "Options must be an object");
}

pub fn get(vm: *Vm, options: Value, name: []const u8) Error!Value {
    return if (options == .undefined) .undefined else vm.getNamed(options, name);
}

fn text(vm: *Vm, options: Value, name: []const u8) Error!?[]const u8 {
    const val = try get(vm, options, name);
    return if (val == .undefined) null else (try vm.valueToString(val)).bytes;
}

pub fn invalid(vm: *Vm, name: []const u8) Error {
    const message = std.fmt.allocPrint(vm.backing, "Invalid value for option {s}", .{name}) catch return error.OutOfMemory;
    defer vm.backing.free(message);
    return vm.throwJsError("RangeError", message);
}

/// An option whose value is the name of a member of `T`.
pub fn choice(vm: *Vm, comptime T: type, options: Value, name: []const u8, default: T) Error!T {
    const given = try text(vm, options, name) orelse return default;
    return std.meta.stringToEnum(T, given) orelse invalid(vm, name);
}

/// `choice` without a default.
pub fn needChoice(vm: *Vm, comptime T: type, options: Value, name: []const u8) Error!T {
    const given = try text(vm, options, name) orelse return invalid(vm, name);
    return std.meta.stringToEnum(T, given) orelse invalid(vm, name);
}

pub fn roundingMode(vm: *Vm, options: Value, default: RoundingMode) Error!RoundingMode {
    return choice(vm, RoundingMode, options, "roundingMode", default);
}

pub fn overflow(vm: *Vm, options: Value) Error!Overflow {
    return choice(vm, Overflow, options, "overflow", .constrain);
}

/// Which instant a local time means that a time zone has twice or not at all.
pub const Disambiguation = enum { compatible, earlier, later, reject };

pub fn disambiguation(vm: *Vm, options: Value) Error!Disambiguation {
    return choice(vm, Disambiguation, options, "disambiguation", .compatible);
}

/// What counts when an offset is not that of the time zone.
pub const OffsetOption = enum { prefer, use, ignore, reject };

pub fn offset(vm: *Vm, options: Value, default: OffsetOption) Error!OffsetOption {
    return choice(vm, OffsetOption, options, "offset", default);
}

pub const ShowCalendar = enum { auto, always, never, critical };

pub fn showCalendar(vm: *Vm, options: Value) Error!ShowCalendar {
    return choice(vm, ShowCalendar, options, "calendarName", .auto);
}

pub fn roundingIncrement(vm: *Vm, options: Value) Error!i64 {
    const val = try get(vm, options, "roundingIncrement");
    if (val == .undefined) return 1;
    const n = @trunc(try vm.toNumber(val));
    if (!(n >= 1 and n <= 1e9)) return invalid(vm, "roundingIncrement");
    return @intFromFloat(n);
}

/// `ValidateTemporalRoundingIncrement`: the increment has to divide `whole`.
pub fn checkIncrement(vm: *Vm, increment: i64, whole: i64, can_be_whole: bool) Error!void {
    if (@mod(whole, increment) != 0 or (increment == whole and !can_be_whole)) return invalid(vm, "roundingIncrement");
}

pub fn fractionalSecondDigits(vm: *Vm, options: Value) Error!Digits {
    const name = "fractionalSecondDigits";
    const val = try get(vm, options, name);
    if (val == .undefined) return .auto;
    if (val != .number) {
        const given = try vm.valueToString(val);
        return if (std.mem.eql(u8, given.bytes, "auto")) .auto else invalid(vm, name);
    }
    const n = @floor(val.number);
    if (!(n >= 0 and n <= 9)) return invalid(vm, name);
    return .{ .count = @intFromFloat(n) };
}

pub const UnitOption = union(enum) { missing, auto, unit: Unit };

/// A unit in the singular or the plural, or `auto`.
pub fn unit(vm: *Vm, options: Value, name: []const u8) Error!UnitOption {
    return parseUnit(vm, try text(vm, options, name) orelse return .missing, name);
}

fn parseUnit(vm: *Vm, given: []const u8, name: []const u8) Error!UnitOption {
    if (std.mem.eql(u8, given, "auto")) return .auto;
    if (std.meta.stringToEnum(Unit, given)) |found| return .{ .unit = found };
    if (std.mem.endsWith(u8, given, "s")) {
        if (std.meta.stringToEnum(Unit, given[0 .. given.len - 1])) |found| return .{ .unit = found };
    }
    return invalid(vm, name);
}

pub const UnitGroup = enum {
    year_month,
    date,
    time,
    time_or_day,
    date_time,

    fn allows(self: UnitGroup, of: Unit) bool {
        return switch (self) {
            .year_month => of == .year or of == .month,
            .date => of.isDate(),
            .time => !of.isDate(),
            .time_or_day => !of.isCalendar(),
            .date_time => true,
        };
    }
};

/// The unit in a required or optional option that does not accept `auto`.
pub fn plainUnit(vm: *Vm, option: UnitOption, name: []const u8, group: UnitGroup) Error!?Unit {
    switch (option) {
        .missing => return null,
        .auto => return invalid(vm, name),
        .unit => |given| return if (group.allows(given)) given else invalid(vm, name),
    }
}

/// `argument` as an options object, where a string is short for `{ [name]: string }`.
pub const Short = struct {
    options: Value,
    name: []const u8,
    given: ?[]const u8 = null,

    pub fn init(vm: *Vm, argument: Value, name: []const u8) Error!Short {
        if (argument == .undefined) return vm.throwJsError("TypeError", "Options or a unit are required");
        if (argument == .string) return .{ .options = .undefined, .name = name, .given = argument.string.bytes };
        return .{ .options = try object(vm, argument), .name = name };
    }

    pub fn unit(self: Short, vm: *Vm) Error!UnitOption {
        return if (self.given) |given| parseUnit(vm, given, self.name) else readUnit(vm, self.options, self.name);
    }
};

const readUnit = unit;

/// How a text shows the seconds, from `smallestUnit` or `fractionalSecondDigits`.
pub const Precision = struct {
    digits: Digits,
    /// Whether the text ends with the minutes.
    minutes_only: bool = false,
    /// What to round to, in nanoseconds.
    increment: i64,

    /// `ToSecondsStringPrecisionRecord`
    pub fn init(smallest: ?Unit, digits: Digits) Precision {
        if (smallest) |given| return switch (given) {
            .minute => .{ .digits = .auto, .minutes_only = true, .increment = given.nanoseconds() },
            .second => .{ .digits = .{ .count = 0 }, .increment = given.nanoseconds() },
            .millisecond => .{ .digits = .{ .count = 3 }, .increment = given.nanoseconds() },
            .microsecond => .{ .digits = .{ .count = 6 }, .increment = given.nanoseconds() },
            .nanosecond => .{ .digits = .{ .count = 9 }, .increment = 1 },
            else => unreachable,
        };
        return .{ .digits = digits, .increment = switch (digits) {
            .auto => 1,
            .count => |count| std.math.powi(i64, 10, 9 - @as(i64, count)) catch unreachable,
        } };
    }
};

/// The options of `since` and `until`.
pub const Difference = struct {
    largest: Unit,
    smallest: Unit,
    increment: i64,
    mode: RoundingMode,

    pub const Direction = enum { since, until };

    /// Whether anything can change in a difference that is made of `finest`.
    pub fn isRounding(self: Difference, finest: Unit) bool {
        return self.smallest != finest or self.increment != 1;
    }

    pub fn rounding(self: Difference) plain.Rounding {
        return .{ .largest = self.largest, .smallest = self.smallest, .increment = self.increment, .mode = self.mode };
    }

    /// `GetDifferenceSettings`
    pub fn init(vm: *Vm, argument: Value, direction: Direction, group: UnitGroup, fallback: Unit, default_largest: Unit) Error!Difference {
        const options = try object(vm, argument);
        const largest_option = try readUnit(vm, options, "largestUnit");
        const increment = try roundingIncrement(vm, options);
        const mode = try roundingMode(vm, options, .trunc);
        const smallest_option = try readUnit(vm, options, "smallestUnit");

        const largest_given = if (largest_option == .auto) null else try plainUnit(vm, largest_option, "largestUnit", group);
        const smallest = try plainUnit(vm, smallest_option, "smallestUnit", group) orelse fallback;
        const largest = largest_given orelse default_largest.larger(smallest);
        if (largest.larger(smallest) != largest) return vm.throwJsError("RangeError", "smallestUnit is larger than largestUnit");
        if (smallest.perLarger()) |whole| try checkIncrement(vm, increment, whole, false);
        return .{
            .largest = largest,
            .smallest = smallest,
            .increment = increment,
            .mode = if (direction == .since) mode.negated() else mode,
        };
    }
};

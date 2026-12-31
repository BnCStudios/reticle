//! Temporal.ZonedDateTime, in the time zones that time_zone.zig knows.

const std = @import("std");
const civil = @import("../../dates/civil.zig");
const common = @import("../common.zig");
const duration_class = @import("duration.zig");
const durations = @import("../../dates/duration.zig");
const fields_mod = @import("fields.zig");
const install_fn = @import("../install.zig");
const instances = @import("../../vm/instances.zig");
const instant_class = @import("instant.zig");
const internal = @import("../../value/internal.zig");
const iso_text = @import("../../dates/iso_text.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");
const plain_date = @import("plain_date.zig");
const plain_date_time = @import("plain_date_time.zig");
const plain_time = @import("plain_time.zig");
const temporal = @import("../temporal.zig");
const text = @import("text.zig");
const time_zone = @import("time_zone.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");

const DateTime = plain.DateTime;
const Duration = durations.Duration;
const Error = vm_mod.Error;
const Fields = fields_mod.Fields;
const Unit = units.Unit;
const Value = value.Value;
const Vm = vm_mod.Vm;
const Zone = time_zone.Zone;
const arg = common.arg;
const native = common.native;

pub const State = struct {
    ns: i128,
    zone: Zone,

    pub fn trace(_: *State, _: *internal.Visitor) void {}

    pub fn local(self: State) DateTime {
        return self.zone.local(self.ns);
    }

    /// Where durations start that are counted from here.
    pub fn origin(self: State) plain.Origin {
        return .{ .at = self.local(), .offset = self.zone.offset };
    }
};

pub const Slot = internal.Slot(State, "Temporal.ZonedDateTime");

const all_fields = [_]fields_mod.Field{
    .day, .hour, .microsecond, .millisecond, .minute, .month, .monthCode, .nanosecond, .offset, .second, .timeZone, .year,
};
const with_fields = [_]fields_mod.Field{
    .day, .hour, .microsecond, .millisecond, .minute, .month, .monthCode, .nanosecond, .offset, .second, .year,
};

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_zoned_date_time_proto = proto;
    const ctor = try temporal.class(vm, "ZonedDateTime", 2, native(construct), proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    try fields_mod.installDate(vm, proto, needDate);
    try fields_mod.installTime(vm, proto, needTime);
    inline for (.{
        .{ "timeZoneId", timeZoneId },             .{ "epochMilliseconds", epochMilliseconds },
        .{ "epochNanoseconds", epochNanoseconds }, .{ "hoursInDay", hoursInDay },
        .{ "offsetNanoseconds", offsetOf },        .{ "offset", offsetText },
    }) |entry| try install_fn.getter(vm, proto, entry[0], native(entry[1]));
    inline for (.{
        .{ "add", 1, add(1) },                                  .{ "subtract", 1, add(-1) },
        .{ "with", 1, with },                                   .{ "withPlainTime", 0, withPlainTime },
        .{ "withTimeZone", 1, withTimeZone },                   .{ "withCalendar", 1, withCalendar },
        .{ "until", 1, difference(.until) },                    .{ "since", 1, difference(.since) },
        .{ "round", 1, round },                                 .{ "equals", 1, equals },
        .{ "toString", 0, toString },                           .{ "toJSON", 0, toJson },
        .{ "toLocaleString", 0, toJson },                       .{ "startOfDay", 0, startOfDay },
        .{ "toInstant", 0, toInstant },                         .{ "toPlainDate", 0, toPlainDate },
        .{ "toPlainTime", 0, toPlainTime },                     .{ "toPlainDateTime", 0, toPlainDateTime },
        .{ "getTimeZoneTransition", 1, getTimeZoneTransition },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
}

pub fn create(vm: *Vm, result: plain.OutOfRange!i128, zone: Zone) Error!Value {
    return createFor(vm, .undefined, result, zone);
}

fn createFor(vm: *Vm, new_target: Value, result: plain.OutOfRange!i128, zone: Zone) Error!Value {
    const ns = result catch return outOfRange(vm);
    if (@abs(ns) > plain.max_instant) return outOfRange(vm);
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_zoned_date_time_proto), .{ .ns = ns, .zone = zone });
}

fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The date and time are out of range");
}

fn need(vm: *Vm, this: Value) Error!State {
    return (try Slot.need(vm, this)).*;
}

fn needDate(vm: *Vm, this: Value) Error!civil.Date {
    return (try need(vm, this)).local().date;
}

fn needTime(vm: *Vm, this: Value) Error!i64 {
    return (try need(vm, this)).local().time;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.ZonedDateTime");
    const ns = try instant_class.fromBigInt(vm, arg(args, 0));
    if (@abs(ns) > plain.max_instant) return outOfRange(vm);
    const zone = try time_zone.fromName(vm, arg(args, 1));
    try fields_mod.checkCalendar(vm, arg(args, 2));
    return createFor(vm, new_target, ns, zone);
}

/// What an offset next to a time zone does: `InterpretISODateTimeOffset`.
const Interpretation = struct {
    /// Nanoseconds from UTC, or null when there is only the time of the wall clock.
    offset: ?i64,
    /// Whether the offset alone decides, as `Z` does.
    is_exact: bool = false,
    option: opts.OffsetOption,

    fn instant(self: Interpretation, date_time: DateTime, zone: Zone) plain.OutOfRange!i128 {
        const offset = self.offset orelse return zone.instant(date_time);
        if (self.is_exact or self.option == .use) {
            const ns = date_time.nanoseconds() - offset;
            return if (@abs(ns) > plain.max_instant) error.OutOfRange else ns;
        }
        if (self.option == .ignore) return zone.instant(date_time);
        try plain.checkDays(date_time.date);
        const ns = try zone.instant(date_time);
        // Offsets of zones are whole minutes, so that rounding them finds no more matches.
        if (offset == zone.nanoseconds() or self.option == .prefer) return ns;
        return error.OutOfRange;
    }
};

const Options = struct {
    offset: opts.OffsetOption,
    overflow: plain.Overflow,

    fn read(vm: *Vm, argument: Value, default: opts.OffsetOption) Error!Options {
        const options = try opts.object(vm, argument);
        _ = try opts.disambiguation(vm, options);
        const offset = try opts.offset(vm, options, default);
        return .{ .offset = offset, .overflow = try opts.overflow(vm, options) };
    }
};

/// `ToTemporalZonedDateTime`
fn fromValue(vm: *Vm, val: Value, argument: Value) Error!State {
    if (Slot.of(val)) |state| {
        const result = state.*;
        _ = try Options.read(vm, argument, .reject);
        return result;
    }
    if (val.isObjectLike()) {
        try fields_mod.readCalendar(vm, val);
        const fields: Fields = try .readNeeding(vm, val, &all_fields, .timeZone);
        const zone = fields.zone.?;
        const options = try Options.read(vm, argument, .reject);
        const local = try fields.toDateTime(vm, options.overflow);
        const how: Interpretation = .{ .offset = fields.offset, .option = options.offset };
        return .{ .ns = how.instant(local, zone) catch return outOfRange(vm), .zone = zone };
    }
    if (val != .string) return vm.throwJsError("TypeError", "A date with a time zone must be an object or a string");
    const given = val.string.bytes;
    try vm.chargeText(given.len);
    const parsed = iso_text.parseDateTime(given);
    if (parsed == null or parsed.?.zone_name == null) return vm.throwJsError("RangeError", "Invalid text for a date with a time zone");
    const zone = time_zone.ofName(parsed.?.zone_name.?) orelse return time_zone.unknown(vm);
    if (parsed.?.calendar) |name| try fields_mod.checkCalendarName(vm, name);
    const options = try Options.read(vm, argument, .reject);
    const how: Interpretation = .{
        .offset = switch (parsed.?.zone) {
            .none => null,
            .utc => 0,
            .offset => |offset| offset.nanoseconds,
        },
        .is_exact = parsed.?.zone == .utc,
        .option = options.offset,
    };
    return .{ .ns = how.instant(.fromNanoseconds(parsed.?.nanoseconds()), zone) catch return outOfRange(vm), .zone = zone };
}

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const state = try fromValue(vm, arg(args, 0), arg(args, 1));
    return create(vm, state.ns, state.zone);
}

fn compare(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const one = try fromValue(vm, arg(args, 0), .undefined);
    const two = try fromValue(vm, arg(args, 1), .undefined);
    return temporal.order(std.math.order(one.ns, two.ns));
}

fn timeZoneId(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return zoneText(vm, (try need(vm, this)).zone);
}

pub fn zoneText(vm: *Vm, zone: Zone) Error!Value {
    var buf: [8]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    zone.write(&writer) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

fn epochMilliseconds(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return instant_class.milliseconds((try need(vm, this)).ns);
}

fn epochNanoseconds(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return instant_class.toBigInt(vm, (try need(vm, this)).ns);
}

fn hoursInDay(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const state = try need(vm, this);
    const today = startOf(state, 0) catch return outOfRange(vm);
    const tomorrow = startOf(state, 1) catch return outOfRange(vm);
    return .{ .number = units.ratio(tomorrow - today, Unit.hour.nanoseconds()) };
}

/// The instant at which the local day begins that is `days` later: `GetStartOfDay`.
fn startOf(state: State, days: i64) plain.OutOfRange!i128 {
    return state.zone.instant(.{ .date = try plain.addDays(state.local().date, days) });
}

fn offsetOf(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return .{ .number = @floatFromInt((try need(vm, this)).zone.nanoseconds()) };
}

fn offsetText(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return zoneText(vm, .{ .offset = (try need(vm, this)).zone.offset });
}

fn with(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try need(vm, this);
    const local = state.local();
    var fields: Fields = .ofDate(local.date);
    fields.setTime(local.time);
    fields.offset = state.zone.nanoseconds();
    try fields_mod.needPartial(vm, arg(args, 0));
    const newer: Fields = try .read(vm, arg(args, 0), &with_fields);
    const options = try Options.read(vm, arg(args, 1), .prefer);
    const merged = fields.merge(newer);
    const how: Interpretation = .{ .offset = merged.offset, .option = options.offset };
    return create(vm, how.instant(try merged.toDateTime(vm, options.overflow), state.zone), state.zone);
}

fn withPlainTime(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try need(vm, this);
    const time = try plain_time.orMidnight(vm, arg(args, 0));
    return create(vm, state.zone.instant(.{ .date = state.local().date, .time = time }), state.zone);
}

fn withTimeZone(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try need(vm, this);
    return create(vm, state.ns, try time_zone.fromValue(vm, arg(args, 0)));
}

fn withCalendar(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try need(vm, this);
    try fields_mod.toCalendar(vm, arg(args, 0));
    return create(vm, state.ns, state.zone);
}

fn add(comptime sign: i2) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const state = try need(vm, this);
            const given = try duration_class.fromValue(vm, arg(args, 0));
            const duration = if (sign < 0) given.negated() else given;
            const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
            return create(vm, sum(state, duration, overflow), state.zone);
        }
    }.call;
}

/// `AddZonedDateTime`
fn sum(state: State, duration: Duration, overflow: plain.Overflow) plain.OutOfRange!i128 {
    // Only the time is exact: a day is as long as the time zone has it.
    if (!duration.largestUnit().isDate()) return state.ns + duration.time();
    var local = state.local();
    local.date = try plain.addDate(local.date, .of(duration), overflow);
    return try state.zone.instant(try local.check()) + duration.time();
}

fn difference(comptime direction: opts.Difference.Direction) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const state = try need(vm, this);
            const other = try fromValue(vm, arg(args, 0), .undefined);
            const settings: opts.Difference = try .init(vm, arg(args, 1), direction, .date_time, .nanosecond, .hour);
            if (!settings.largest.isDate()) return instant_class.differenceOf(vm, state.ns, other.ns, settings, direction);
            if (!std.meta.eql(state.zone, other.zone)) {
                return vm.throwJsError("RangeError", "Days are only counted between dates in the same time zone");
            }
            if (state.ns == other.ns) return duration_class.create(vm, .{});
            var span = plain.until(state.local(), other.local(), settings.largest);
            if (settings.isRounding(.nanosecond)) {
                span = plain.round(span, state.origin(), other.ns, settings.rounding()) catch return outOfRange(vm);
            }
            return duration_class.createSigned(vm, span.toDuration(.hour), direction);
        }
    }.call;
}

fn round(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try need(vm, this);
    const short = try opts.Short.init(vm, arg(args, 0), "smallestUnit");
    const increment = try opts.roundingIncrement(vm, short.options);
    const mode = try opts.roundingMode(vm, short.options, .halfExpand);
    const smallest = try opts.plainUnit(vm, try short.unit(vm), "smallestUnit", .time_or_day) orelse
        return opts.invalid(vm, "smallestUnit");
    try opts.checkIncrement(vm, increment, smallest.perLarger() orelse 1, smallest == .day);
    if (smallest == .nanosecond and increment == 1) return create(vm, state.ns, state.zone);
    return create(vm, rounded(state, increment, smallest, mode), state.zone);
}

fn rounded(state: State, increment: i64, smallest: Unit, mode: units.RoundingMode) plain.OutOfRange!i128 {
    const local = state.local();
    if (smallest == .day) {
        const start = try startOf(state, 0);
        const length = try startOf(state, 1) - start;
        return start + units.round(state.ns - start, length, mode);
    }
    const time = plain.roundTime(local.time, increment, smallest, mode);
    const result: DateTime = .fromNanoseconds((DateTime{ .date = local.date }).nanoseconds() + time);
    try plain.checkDays(result.date);
    return state.zone.instant(result);
}

fn equals(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try need(vm, this);
    const other = try fromValue(vm, arg(args, 0), .undefined);
    return .{ .bool_val = state.ns == other.ns and std.meta.eql(state.zone, other.zone) };
}

fn startOfDay(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const state = try need(vm, this);
    return create(vm, startOf(state, 0), state.zone);
}

/// These time zones have none, but the argument is checked.
fn getTimeZoneTransition(vm: *Vm, this: Value, args: []const Value) Error!Value {
    _ = try need(vm, this);
    const argument = arg(args, 0);
    if (argument == .undefined) return vm.throwJsError("TypeError", "A direction is required");
    const Direction = enum { next, previous };
    if (argument == .string) {
        if (std.meta.stringToEnum(Direction, argument.string.bytes) == null) return opts.invalid(vm, "direction");
    } else {
        _ = try opts.needChoice(vm, Direction, try opts.object(vm, argument), "direction");
    }
    return .null_val;
}

fn toInstant(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return instant_class.create(vm, (try need(vm, this)).ns);
}

fn toPlainDate(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return plain_date.create(vm, try needDate(vm, this));
}

fn toPlainTime(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return plain_time.create(vm, try needTime(vm, this));
}

fn toPlainDateTime(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return plain_date_time.create(vm, (try need(vm, this)).local());
}

const Shown = struct {
    calendar: opts.ShowCalendar = .auto,
    offset: enum { auto, never } = .auto,
    zone: enum { auto, never, critical } = .auto,
};

fn toString(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try need(vm, this);
    const options = try opts.object(vm, arg(args, 0));
    var shown: Shown = .{ .calendar = try opts.showCalendar(vm, options) };
    const digits = try opts.fractionalSecondDigits(vm, options);
    shown.offset = try opts.choice(vm, @TypeOf(shown.offset), options, "offset", .auto);
    const mode = try opts.roundingMode(vm, options, .trunc);
    const smallest_option = try opts.unit(vm, options, "smallestUnit");
    shown.zone = try opts.choice(vm, @TypeOf(shown.zone), options, "timeZoneName", .auto);
    const smallest = try opts.plainUnit(vm, smallest_option, "smallestUnit", .time);
    if (smallest == .hour) return opts.invalid(vm, "smallestUnit");
    const precision: opts.Precision = .init(smallest, digits);
    const ns = units.roundAsIfPositive(state.ns, precision.increment, mode);
    return textOf(vm, .{ .ns = ns, .zone = state.zone }, precision, shown);
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return textOf(vm, try need(vm, this), .init(null, .auto), .{});
}

fn textOf(vm: *Vm, state: State, precision: opts.Precision, shown: Shown) Error!Value {
    var buf: [text.max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    writeText(&writer, state, precision, shown) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

/// `TemporalZonedDateTimeToString`
fn writeText(writer: *std.Io.Writer, state: State, precision: opts.Precision, shown: Shown) std.Io.Writer.Error!void {
    try text.writeDateTime(writer, state.local(), precision);
    if (shown.offset != .never) try time_zone.writeOffset(writer, state.zone.offset);
    if (shown.zone != .never) {
        try writer.writeAll(if (shown.zone == .critical) "[!" else "[");
        try state.zone.write(writer);
        try writer.writeByte(']');
    }
    try text.writeCalendar(writer, shown.calendar);
}

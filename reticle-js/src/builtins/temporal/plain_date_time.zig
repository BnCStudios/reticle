//! Temporal.PlainDateTime.

const std = @import("std");
const civil = @import("../../dates/civil.zig");
const common = @import("../common.zig");
const duration_class = @import("duration.zig");
const fields_mod = @import("fields.zig");
const install_fn = @import("../install.zig");
const instances = @import("../../vm/instances.zig");
const internal = @import("../../value/internal.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");
const plain_date = @import("plain_date.zig");
const plain_time = @import("plain_time.zig");
const temporal = @import("../temporal.zig");
const text = @import("text.zig");
const time_zone = @import("time_zone.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const DateTime = plain.DateTime;
const Error = vm_mod.Error;
const Fields = fields_mod.Fields;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const State = struct {
    date_time: DateTime,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.PlainDateTime");

const all_fields = [_]fields_mod.Field{ .day, .hour, .microsecond, .millisecond, .minute, .month, .monthCode, .nanosecond, .second, .year };

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_plain_date_time_proto = proto;
    const ctor = try temporal.class(vm, "PlainDateTime", 3, native(construct), proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    try fields_mod.installDate(vm, proto, needDate);
    try fields_mod.installTime(vm, proto, needTime);
    inline for (.{
        .{ "add", 1, add(1) },               .{ "subtract", 1, add(-1) },         .{ "with", 1, with },
        .{ "until", 1, difference(.until) }, .{ "since", 1, difference(.since) }, .{ "withCalendar", 1, withCalendar },
        .{ "round", 1, round },              .{ "equals", 1, equals },            .{ "withPlainTime", 0, withPlainTime },
        .{ "toString", 0, toString },        .{ "toPlainDate", 0, toPlainDate },  .{ "toPlainTime", 0, toPlainTime },
        .{ "toJSON", 0, toJson },            .{ "toLocaleString", 0, toJson },    .{ "toZonedDateTime", 1, toZonedDateTime },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
}

pub fn create(vm: *Vm, date_time: DateTime) Error!Value {
    return createFor(vm, .undefined, date_time);
}

fn createFor(vm: *Vm, new_target: Value, date_time: DateTime) Error!Value {
    const checked = date_time.check() catch return outOfRange(vm);
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_plain_date_time_proto), .{ .date_time = checked });
}

fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The date and time are out of range");
}

fn need(vm: *Vm, this: Value) Error!DateTime {
    return (try Slot.need(vm, this)).date_time;
}

fn needDate(vm: *Vm, this: Value) Error!civil.Date {
    return (try need(vm, this)).date;
}

fn needTime(vm: *Vm, this: Value) Error!i64 {
    return (try need(vm, this)).time;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.PlainDateTime");
    const numbers = try fields_mod.fromArguments(vm, args, true, true);
    try fields_mod.checkCalendar(vm, arg(args, 9));
    return createFor(vm, new_target, .{ .date = try fields_mod.dateOf(vm, numbers), .time = try fields_mod.timeOf(vm, numbers) });
}

/// `ToTemporalDateTime`
fn fromValue(vm: *Vm, val: Value, options: Value) Error!DateTime {
    if (val.isObjectLike()) {
        const known: ?DateTime = if (Slot.of(val)) |state|
            state.date_time
        else if (plain_date.Slot.of(val)) |state|
            .{ .date = state.date }
        else if (zoned_date_time.Slot.of(val)) |state|
            state.local()
        else
            null;
        if (known == null) try fields_mod.readCalendar(vm, val);
        const given: Fields = if (known == null) try .read(vm, val, &all_fields) else .{};
        const overflow = try opts.overflow(vm, try opts.object(vm, options));
        const result = known orelse try given.toDateTime(vm, overflow);
        return result.check() catch outOfRange(vm);
    }
    const parsed = try fields_mod.parseText(vm, val);
    _ = try opts.overflow(vm, try opts.object(vm, options));
    const time = if (parsed.time) |time| time.nanoseconds() else 0;
    return (DateTime{ .date = parsed.date, .time = time }).check() catch outOfRange(vm);
}

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return create(vm, try fromValue(vm, arg(args, 0), arg(args, 1)));
}

fn compare(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const one = try fromValue(vm, arg(args, 0), .undefined);
    const two = try fromValue(vm, arg(args, 1), .undefined);
    return temporal.order(std.math.order(one.nanoseconds(), two.nanoseconds()));
}

fn add(comptime sign: i2) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const start = try need(vm, this);
            const given = try duration_class.fromValue(vm, arg(args, 0));
            const duration = if (sign < 0) given.negated() else given;
            const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
            const time = start.time + (duration.timeWithDays() catch unreachable);
            var date_part: plain.DateDuration = .withoutDays(duration);
            date_part.days = @intCast(@divFloor(time, plain.day));
            const date = plain.addDate(start.date, date_part, overflow) catch return outOfRange(vm);
            return create(vm, .{ .date = date, .time = @intCast(@mod(time, plain.day)) });
        }
    }.call;
}

fn with(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const start = try need(vm, this);
    var fields: Fields = .ofDate(start.date);
    fields.setTime(start.time);
    try fields_mod.needPartial(vm, arg(args, 0));
    const newer: Fields = try .read(vm, arg(args, 0), &all_fields);
    const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
    return create(vm, try fields.merge(newer).toDateTime(vm, overflow));
}

fn withCalendar(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const start = try need(vm, this);
    try fields_mod.toCalendar(vm, arg(args, 0));
    return create(vm, start);
}

fn withPlainTime(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const start = try need(vm, this);
    return create(vm, .{ .date = start.date, .time = try plain_time.orMidnight(vm, arg(args, 0)) });
}

fn difference(comptime direction: opts.Difference.Direction) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const start = try need(vm, this);
            const other = try fromValue(vm, arg(args, 0), .undefined);
            const settings: opts.Difference = try .init(vm, arg(args, 1), direction, .date_time, .nanosecond, .day);
            const end = other.nanoseconds();
            var span: plain.Span = .{};
            if (start.nanoseconds() != end) {
                span = plain.until(start, other, settings.largest);
                if (settings.isRounding(.nanosecond)) {
                    span = plain.round(span, .{ .at = start }, end, settings.rounding()) catch return outOfRange(vm);
                }
            }
            return duration_class.createSigned(vm, span.toDuration(settings.largest), direction);
        }
    }.call;
}

fn round(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const start = try need(vm, this);
    const short = try opts.Short.init(vm, arg(args, 0), "smallestUnit");
    const increment = try opts.roundingIncrement(vm, short.options);
    const mode = try opts.roundingMode(vm, short.options, .halfExpand);
    const smallest = try opts.plainUnit(vm, try short.unit(vm), "smallestUnit", .time_or_day) orelse
        return opts.invalid(vm, "smallestUnit");
    try opts.checkIncrement(vm, increment, smallest.perLarger() orelse 1, smallest == .day);
    return create(vm, plus(start.date, plain.roundTime(start.time, increment, smallest, mode)));
}

/// `time` nanoseconds after the midnight of `date`; can be the next midnight.
fn plus(date: civil.Date, time: i64) DateTime {
    return .fromNanoseconds((DateTime{ .date = date }).nanoseconds() + time);
}

fn equals(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const start = try need(vm, this);
    const other = try fromValue(vm, arg(args, 0), .undefined);
    return .{ .bool_val = start.nanoseconds() == other.nanoseconds() };
}

fn toPlainDate(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return plain_date.create(vm, try needDate(vm, this));
}

fn toPlainTime(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return plain_time.create(vm, try needTime(vm, this));
}

fn toZonedDateTime(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const start = try need(vm, this);
    const zone = try time_zone.fromValue(vm, arg(args, 0));
    _ = try opts.disambiguation(vm, try opts.object(vm, arg(args, 1)));
    return zoned_date_time.create(vm, zone.instant(start), zone);
}

fn toString(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const start = try need(vm, this);
    const options = try opts.object(vm, arg(args, 0));
    const show = try opts.showCalendar(vm, options);
    const digits = try opts.fractionalSecondDigits(vm, options);
    const mode = try opts.roundingMode(vm, options, .trunc);
    const smallest = try opts.plainUnit(vm, try opts.unit(vm, options, "smallestUnit"), "smallestUnit", .time);
    if (smallest == .hour) return opts.invalid(vm, "smallestUnit");
    const precision: opts.Precision = .init(smallest, digits);
    const time: i64 = @intCast(units.round(start.time, precision.increment, mode));
    const rounded = plus(start.date, time).check() catch return outOfRange(vm);
    return textOf(vm, rounded, precision, show);
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return textOf(vm, try need(vm, this), .init(null, .auto), .auto);
}

fn textOf(vm: *Vm, date_time: DateTime, precision: opts.Precision, show: opts.ShowCalendar) Error!Value {
    var buf: [text.max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    text.writeDateTime(&writer, date_time, precision) catch unreachable;
    text.writeCalendar(&writer, show) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

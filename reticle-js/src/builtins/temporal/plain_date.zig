//! Temporal.PlainDate.

const std = @import("std");
const civil = @import("../../dates/civil.zig");
const common = @import("../common.zig");
const duration_class = @import("duration.zig");
const fields_mod = @import("fields.zig");
const install_fn = @import("../install.zig");
const instances = @import("../../vm/instances.zig");
const internal = @import("../../value/internal.zig");
const iso_text = @import("../../dates/iso_text.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");
const plain_date_time = @import("plain_date_time.zig");
const plain_month_day = @import("plain_month_day.zig");
const plain_time = @import("plain_time.zig");
const plain_year_month = @import("plain_year_month.zig");
const temporal = @import("../temporal.zig");
const text = @import("text.zig");
const time_zone = @import("time_zone.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const Date = civil.Date;
const Error = vm_mod.Error;
const Fields = fields_mod.Fields;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const State = struct {
    date: Date,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.PlainDate");

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_plain_date_proto = proto;
    const ctor = try temporal.class(vm, "PlainDate", 3, native(construct), proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    try fields_mod.installDate(vm, proto, need);
    inline for (.{
        .{ "add", 1, add(1) },                      .{ "subtract", 1, add(-1) },                .{ "with", 1, with },
        .{ "until", 1, difference(.until) },        .{ "since", 1, difference(.since) },        .{ "withCalendar", 1, withCalendar },
        .{ "equals", 1, equals },                   .{ "toString", 0, toString },               .{ "toPlainDateTime", 0, toPlainDateTime },
        .{ "toJSON", 0, toJson },                   .{ "toLocaleString", 0, toJson },           .{ "toPlainYearMonth", 0, toPlainYearMonth },
        .{ "toPlainMonthDay", 0, toPlainMonthDay }, .{ "toZonedDateTime", 1, toZonedDateTime },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
}

pub fn create(vm: *Vm, result: plain.OutOfRange!Date) Error!Value {
    return createFor(vm, .undefined, result catch return outOfRange(vm));
}

fn createFor(vm: *Vm, new_target: Value, date: Date) Error!Value {
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_plain_date_proto), .{ .date = date });
}

fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The date is out of range");
}

fn need(vm: *Vm, this: Value) Error!Date {
    return (try Slot.need(vm, this)).date;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.PlainDate");
    const numbers = try fields_mod.fromArguments(vm, args, true, false);
    try fields_mod.checkCalendar(vm, arg(args, 3));
    return createFor(vm, new_target, try fields_mod.dateOf(vm, numbers));
}

/// `ToTemporalDate`
pub fn fromValue(vm: *Vm, val: Value, options: Value) Error!Date {
    if (val.isObjectLike()) {
        const known: ?Date = if (Slot.of(val)) |state|
            state.date
        else if (plain_date_time.Slot.of(val)) |state|
            state.date_time.date
        else if (zoned_date_time.Slot.of(val)) |state|
            state.local().date
        else
            null;
        if (known == null) try fields_mod.readCalendar(vm, val);
        const given: Fields = if (known == null) try .read(vm, val, &fields_mod.date_fields) else .{};
        const overflow = try opts.overflow(vm, try opts.object(vm, options));
        return known orelse given.toDate(vm, overflow);
    }
    const parsed = try fields_mod.parseText(vm, val);
    _ = try opts.overflow(vm, try opts.object(vm, options));
    return plain.dateFromDays(civil.toDays(parsed.date)) catch outOfRange(vm);
}

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return create(vm, try fromValue(vm, arg(args, 0), arg(args, 1)));
}

fn compare(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const one = try fromValue(vm, arg(args, 0), .undefined);
    return temporal.order(plain.orderDates(one, try fromValue(vm, arg(args, 1), .undefined)));
}

fn add(comptime sign: i2) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const date = try need(vm, this);
            const given = try duration_class.fromValue(vm, arg(args, 0));
            const duration = if (sign < 0) given.negated() else given;
            const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
            var date_part: plain.DateDuration = .withoutDays(duration);
            date_part.days = @intCast(@divTrunc(duration.timeWithDays() catch unreachable, plain.day));
            return create(vm, plain.addDate(date, date_part, overflow));
        }
    }.call;
}

fn with(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const fields: Fields = .ofDate(try need(vm, this));
    try fields_mod.needPartial(vm, arg(args, 0));
    const newer: Fields = try .read(vm, arg(args, 0), &fields_mod.date_fields);
    const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
    return create(vm, try fields.merge(newer).toDate(vm, overflow));
}

fn withCalendar(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const date = try need(vm, this);
    try fields_mod.toCalendar(vm, arg(args, 0));
    return create(vm, date);
}

fn difference(comptime direction: opts.Difference.Direction) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const date = try need(vm, this);
            const other = try fromValue(vm, arg(args, 0), .undefined);
            const settings: opts.Difference = try .init(vm, arg(args, 1), direction, .date, .day, .day);
            var span: plain.Span = .{ .date = plain.untilDate(date, other, settings.largest) };
            if (settings.isRounding(.day) and plain.orderDates(date, other) != .eq) {
                const end: plain.DateTime = .{ .date = other };
                span = plain.round(span, .{ .at = .{ .date = date } }, end.nanoseconds(), settings.rounding()) catch return outOfRange(vm);
            }
            return duration_class.createSigned(vm, span.toDuration(settings.largest), direction);
        }
    }.call;
}

fn equals(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const date = try need(vm, this);
    return .{ .bool_val = plain.orderDates(date, try fromValue(vm, arg(args, 0), .undefined)) == .eq };
}

fn toPlainDateTime(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const date = try need(vm, this);
    return plain_date_time.create(vm, .{ .date = date, .time = try plain_time.orMidnight(vm, arg(args, 0)) });
}

/// The day of a year and month is always the first, and the year of a month and day always
/// the same.
fn toPlainYearMonth(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const date = try need(vm, this);
    return plain_year_month.create(vm, .{ .year = date.year, .month = date.month, .day = 1 });
}

fn toPlainMonthDay(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const date = try need(vm, this);
    return plain_month_day.create(vm, .{ .year = iso_text.reference_year, .month = date.month, .day = date.day });
}

/// The argument is a time zone, or an object with one and a time.
fn toZonedDateTime(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const date = try need(vm, this);
    const item = arg(args, 0);
    const named = if (item.isObjectLike()) try vm.getNamed(item, "timeZone") else .undefined;
    const zone = try time_zone.fromValue(vm, if (named == .undefined) item else named);
    const time = if (named == .undefined) .undefined else try vm.getNamed(item, "plainTime");
    const local: plain.DateTime = .{ .date = date, .time = try plain_time.orMidnight(vm, time) };
    return zoned_date_time.create(vm, zone.instant(local.check() catch return outOfRange(vm)), zone);
}

fn toString(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const date = try need(vm, this);
    return textOf(vm, date, try opts.showCalendar(vm, try opts.object(vm, arg(args, 0))));
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return textOf(vm, try need(vm, this), .auto);
}

fn textOf(vm: *Vm, date: Date, show: opts.ShowCalendar) Error!Value {
    var buf: [text.max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    text.writeDate(&writer, date) catch unreachable;
    text.writeCalendar(&writer, show) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

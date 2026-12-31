//! Temporal.PlainYearMonth.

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
const plain_date = @import("plain_date.zig");
const temporal = @import("../temporal.zig");
const text = @import("text.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");

const Date = civil.Date;
const Error = vm_mod.Error;
const Fields = fields_mod.Fields;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const State = struct {
    /// Its day is 1 unless a constructor was given another one. Only the text shows it.
    date: Date,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.PlainYearMonth");

const all_fields = [_]fields_mod.Field{ .month, .monthCode, .year };

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_plain_year_month_proto = proto;
    const ctor = try temporal.class(vm, "PlainYearMonth", 2, native(construct), proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    try fields_mod.installGetters(vm, proto, need, &.{
        .calendarId, .era, .eraYear, .year, .month, .monthCode, .daysInYear, .daysInMonth, .monthsInYear, .inLeapYear,
    });
    inline for (.{
        .{ "add", 1, add(1) },               .{ "subtract", 1, add(-1) },         .{ "with", 1, with },
        .{ "until", 1, difference(.until) }, .{ "since", 1, difference(.since) }, .{ "equals", 1, equals },
        .{ "toString", 0, toString },        .{ "toJSON", 0, toJson },            .{ "toLocaleString", 0, toJson },
        .{ "toPlainDate", 1, toPlainDate },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
}

/// Make one of a date, whose day is only kept.
pub fn create(vm: *Vm, date: Date) Error!Value {
    return createFor(vm, .undefined, date);
}

fn createFor(vm: *Vm, new_target: Value, date: Date) Error!Value {
    plain.checkYearMonth(date) catch return outOfRange(vm);
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_plain_year_month_proto), .{ .date = date });
}

fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The month is out of range");
}

fn need(vm: *Vm, this: Value) Error!Date {
    return (try Slot.need(vm, this)).date;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.PlainYearMonth");
    const year = try fields_mod.toInteger(vm, arg(args, 0));
    const month = try fields_mod.toInteger(vm, arg(args, 1));
    try fields_mod.checkCalendar(vm, arg(args, 2));
    const day = if (arg(args, 3) == .undefined) 1 else try fields_mod.toInteger(vm, args[3]);
    return createFor(vm, new_target, fields_mod.regulate(year, month, day, .reject) catch return outOfRange(vm));
}

/// `ToTemporalYearMonth`
fn fromValue(vm: *Vm, val: Value, options: Value) Error!Date {
    if (val.isObjectLike()) {
        const known: ?Date = if (Slot.of(val)) |state| state.date else null;
        if (known == null) try fields_mod.readCalendar(vm, val);
        const given: Fields = if (known == null) try .read(vm, val, &all_fields) else .{};
        const overflow = try opts.overflow(vm, try opts.object(vm, options));
        return known orelse given.toYearMonth(vm, overflow);
    }
    const parsed = try fields_mod.parseTextWith(vm, val, iso_text.parseYearMonth);
    _ = try opts.overflow(vm, try opts.object(vm, options));
    plain.checkYearMonth(parsed.date) catch return outOfRange(vm);
    return firstDay(parsed.date);
}

fn firstDay(date: Date) Date {
    return .{ .year = date.year, .month = date.month, .day = 1 };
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
            const months: plain.DateDuration = .of(duration);
            if (months.weeks != 0 or months.days != 0 or duration.time() != 0) {
                return vm.throwJsError("RangeError", "Only years and months can be added to a month");
            }
            const start = plain.dateFromDays(civil.toDays(firstDay(date))) catch return outOfRange(vm);
            return create(vm, plain.addDate(start, months, overflow) catch return outOfRange(vm));
        }
    }.call;
}

fn with(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const fields: Fields = .ofDate(try need(vm, this));
    try fields_mod.needPartial(vm, arg(args, 0));
    const newer: Fields = try .read(vm, arg(args, 0), &all_fields);
    const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
    return create(vm, try fields.merge(newer).toYearMonth(vm, overflow));
}

fn difference(comptime direction: opts.Difference.Direction) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const date = try need(vm, this);
            const other = try fromValue(vm, arg(args, 0), .undefined);
            const settings: opts.Difference = try .init(vm, arg(args, 1), direction, .year_month, .month, .year);
            if (std.meta.eql(date, other)) return duration_class.create(vm, .{});
            const start = plain.dateFromDays(civil.toDays(firstDay(date))) catch return outOfRange(vm);
            const end = plain.dateFromDays(civil.toDays(firstDay(other))) catch return outOfRange(vm);
            var span: plain.Span = .{ .date = plain.untilDate(start, end, settings.largest) };
            if (settings.isRounding(.month) and plain.orderDates(start, end) != .eq) {
                const at: plain.DateTime = .{ .date = end };
                span = plain.round(span, .{ .at = .{ .date = start } }, at.nanoseconds(), settings.rounding()) catch return outOfRange(vm);
            }
            return duration_class.createSigned(vm, span.toDuration(.day), direction);
        }
    }.call;
}

fn equals(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const date = try need(vm, this);
    return .{ .bool_val = std.meta.eql(date, try fromValue(vm, arg(args, 0), .undefined)) };
}

fn toPlainDate(vm: *Vm, this: Value, args: []const Value) Error!Value {
    var fields: Fields = .ofDate(try need(vm, this));
    if (!arg(args, 0).isObjectLike()) return vm.throwJsError("TypeError", "toPlainDate() needs an object with a day");
    const given: Fields = try .read(vm, args[0], &.{.day});
    fields.numbers.set(.day, given.numbers.get(.day));
    return plain_date.create(vm, try fields.toDate(vm, .constrain));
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
    text.writePartial(&writer, date, .year_month, show) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

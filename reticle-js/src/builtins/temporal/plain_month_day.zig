//! Temporal.PlainMonthDay.

const std = @import("std");
const civil = @import("../../dates/civil.zig");
const common = @import("../common.zig");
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
    /// Its year is `iso_text.reference_year` unless a constructor was given another one.
    /// Only the text shows it.
    date: Date,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.PlainMonthDay");

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_plain_month_day_proto = proto;
    const ctor = try temporal.class(vm, "PlainMonthDay", 2, native(construct), proto);
    try install_fn.method(vm, try install_fn.statics(vm, ctor), "from", 1, native(from));

    try fields_mod.installGetters(vm, proto, need, &.{ .calendarId, .monthCode, .day });
    inline for (.{
        .{ "with", 1, with },     .{ "equals", 1, equals },         .{ "toString", 0, toString },
        .{ "toJSON", 0, toJson }, .{ "toLocaleString", 0, toJson }, .{ "toPlainDate", 1, toPlainDate },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
}

/// Make one of a date, whose year is only kept.
pub fn create(vm: *Vm, date: Date) Error!Value {
    return createFor(vm, .undefined, date);
}

fn createFor(vm: *Vm, new_target: Value, date: Date) Error!Value {
    const checked = plain.dateFromDays(civil.toDays(date)) catch return outOfRange(vm);
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_plain_month_day_proto), .{ .date = checked });
}

fn outOfRange(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "The month and day are out of range");
}

fn need(vm: *Vm, this: Value) Error!Date {
    return (try Slot.need(vm, this)).date;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.PlainMonthDay");
    const month = try fields_mod.toInteger(vm, arg(args, 0));
    const day = try fields_mod.toInteger(vm, arg(args, 1));
    try fields_mod.checkCalendar(vm, arg(args, 2));
    const year = if (arg(args, 3) == .undefined) iso_text.reference_year else try fields_mod.toInteger(vm, args[3]);
    return createFor(vm, new_target, fields_mod.regulate(year, month, day, .reject) catch return outOfRange(vm));
}

/// `ToTemporalMonthDay`
fn fromValue(vm: *Vm, val: Value, options: Value) Error!Date {
    if (val.isObjectLike()) {
        const known: ?Date = if (Slot.of(val)) |state| state.date else null;
        if (known == null) try fields_mod.readCalendar(vm, val);
        const given: Fields = if (known == null) try .read(vm, val, &fields_mod.date_fields) else .{};
        const overflow = try opts.overflow(vm, try opts.object(vm, options));
        return known orelse given.toMonthDay(vm, overflow);
    }
    const parsed = try fields_mod.parseTextWith(vm, val, iso_text.parseMonthDay);
    _ = try opts.overflow(vm, try opts.object(vm, options));
    return .{ .year = iso_text.reference_year, .month = parsed.date.month, .day = parsed.date.day };
}

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return create(vm, try fromValue(vm, arg(args, 0), arg(args, 1)));
}

fn with(vm: *Vm, this: Value, args: []const Value) Error!Value {
    var fields: Fields = .ofDate(try need(vm, this));
    fields.numbers.set(.year, null);
    try fields_mod.needPartial(vm, arg(args, 0));
    const newer: Fields = try .read(vm, arg(args, 0), &fields_mod.date_fields);
    const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
    return create(vm, try fields.merge(newer).toMonthDay(vm, overflow));
}

fn equals(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const date = try need(vm, this);
    return .{ .bool_val = std.meta.eql(date, try fromValue(vm, arg(args, 0), .undefined)) };
}

fn toPlainDate(vm: *Vm, this: Value, args: []const Value) Error!Value {
    var fields: Fields = .ofDate(try need(vm, this));
    if (!arg(args, 0).isObjectLike()) return vm.throwJsError("TypeError", "toPlainDate() needs an object with a year");
    const given: Fields = try .read(vm, args[0], &.{.year});
    fields.numbers.set(.year, given.numbers.get(.year));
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
    text.writePartial(&writer, date, .month_day, show) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

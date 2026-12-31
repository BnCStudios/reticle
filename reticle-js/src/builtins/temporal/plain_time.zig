//! Temporal.PlainTime.

const std = @import("std");
const common = @import("../common.zig");
const duration_class = @import("duration.zig");
const durations = @import("../../dates/duration.zig");
const fields_mod = @import("fields.zig");
const install_fn = @import("../install.zig");
const instances = @import("../../vm/instances.zig");
const internal = @import("../../value/internal.zig");
const iso_text = @import("../../dates/iso_text.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");
const plain_date_time = @import("plain_date_time.zig");
const temporal = @import("../temporal.zig");
const text = @import("text.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const Duration = durations.Duration;
const Error = vm_mod.Error;
const Fields = fields_mod.Fields;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const State = struct {
    /// Nanoseconds since midnight.
    time: i64,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.PlainTime");

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_plain_time_proto = proto;
    const ctor = try temporal.class(vm, "PlainTime", 0, native(construct), proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    try fields_mod.installTime(vm, proto, need);
    inline for (.{
        .{ "add", 1, add(1) },               .{ "subtract", 1, add(-1) },         .{ "with", 1, with },
        .{ "until", 1, difference(.until) }, .{ "since", 1, difference(.since) }, .{ "round", 1, round },
        .{ "equals", 1, equals },            .{ "toString", 0, toString },        .{ "toJSON", 0, toJson },
        .{ "toLocaleString", 0, toJson },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
}

/// Make one of nanoseconds since midnight, less than a day.
pub fn create(vm: *Vm, time: i64) Error!Value {
    return createFor(vm, .undefined, time);
}

fn createFor(vm: *Vm, new_target: Value, time: i64) Error!Value {
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_plain_time_proto), .{ .time = time });
}

fn need(vm: *Vm, this: Value) Error!i64 {
    return (try Slot.need(vm, this)).time;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.PlainTime");
    const numbers = try fields_mod.fromArguments(vm, args, false, true);
    return createFor(vm, new_target, try fields_mod.timeOf(vm, numbers));
}

/// `ToTemporalTime`
pub fn fromValue(vm: *Vm, val: Value, options: Value) Error!i64 {
    if (val.isObjectLike()) {
        const known: ?i64 = if (Slot.of(val)) |state|
            state.time
        else if (plain_date_time.Slot.of(val)) |state|
            state.date_time.time
        else if (zoned_date_time.Slot.of(val)) |state|
            state.local().time
        else
            null;
        const given: Fields = if (known == null) try .read(vm, val, &fields_mod.time_fields) else .{};
        const overflow = try opts.overflow(vm, try opts.object(vm, options));
        return known orelse given.toTime(vm, overflow);
    }
    if (val != .string) return vm.throwJsError("TypeError", "A time must be an object or a string");
    const given = val.string.bytes;
    try vm.chargeText(given.len);
    const parsed = iso_text.parseTime(given) orelse return vm.throwJsError("RangeError", "Invalid time text");
    _ = try opts.overflow(vm, try opts.object(vm, options));
    return parsed.nanoseconds();
}

/// `ToTimeRecordOrMidnight`
pub fn orMidnight(vm: *Vm, val: Value) Error!i64 {
    return if (val == .undefined) 0 else fromValue(vm, val, .undefined);
}

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return create(vm, try fromValue(vm, arg(args, 0), arg(args, 1)));
}

fn compare(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const one = try fromValue(vm, arg(args, 0), .undefined);
    return temporal.order(std.math.order(one, try fromValue(vm, arg(args, 1), .undefined)));
}

fn add(comptime sign: i2) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const time = try need(vm, this);
            const duration = try duration_class.fromValue(vm, arg(args, 0));
            return create(vm, @intCast(@mod(time + duration.time() * sign, plain.day)));
        }
    }.call;
}

fn with(vm: *Vm, this: Value, args: []const Value) Error!Value {
    var fields: Fields = .{};
    fields.setTime(try need(vm, this));
    try fields_mod.needPartial(vm, arg(args, 0));
    const newer: Fields = try .read(vm, arg(args, 0), &fields_mod.time_fields);
    const overflow = try opts.overflow(vm, try opts.object(vm, arg(args, 1)));
    return create(vm, try fields.merge(newer).toTime(vm, overflow));
}

fn difference(comptime direction: opts.Difference.Direction) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const time = try need(vm, this);
            const other = try fromValue(vm, arg(args, 0), .undefined);
            const settings: opts.Difference = try .init(vm, arg(args, 1), direction, .time, .nanosecond, .hour);
            const increment = @as(i128, settings.increment) * settings.smallest.nanoseconds();
            const rounded = units.round(other - time, increment, settings.mode);
            const signed = if (direction == .since) -rounded else rounded;
            return duration_class.create(vm, (Duration{}).withTime(signed, settings.largest));
        }
    }.call;
}

fn round(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const time = try need(vm, this);
    const short = try opts.Short.init(vm, arg(args, 0), "smallestUnit");
    const increment = try opts.roundingIncrement(vm, short.options);
    const mode = try opts.roundingMode(vm, short.options, .halfExpand);
    const smallest = try opts.plainUnit(vm, try short.unit(vm), "smallestUnit", .time) orelse
        return opts.invalid(vm, "smallestUnit");
    try opts.checkIncrement(vm, increment, smallest.perLarger().?, false);
    return create(vm, @mod(plain.roundTime(time, increment, smallest, mode), plain.day));
}

fn equals(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const time = try need(vm, this);
    return .{ .bool_val = time == try fromValue(vm, arg(args, 0), .undefined) };
}

fn toString(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const time = try need(vm, this);
    const options = try opts.object(vm, arg(args, 0));
    const digits = try opts.fractionalSecondDigits(vm, options);
    const mode = try opts.roundingMode(vm, options, .trunc);
    const smallest = try opts.plainUnit(vm, try opts.unit(vm, options, "smallestUnit"), "smallestUnit", .time);
    if (smallest == .hour) return opts.invalid(vm, "smallestUnit");
    const precision: opts.Precision = .init(smallest, digits);
    const rounded: i64 = @intCast(units.round(time, precision.increment, mode));
    return textOf(vm, @mod(rounded, plain.day), precision);
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return textOf(vm, try need(vm, this), .init(null, .auto));
}

fn textOf(vm: *Vm, time: i64, precision: opts.Precision) Error!Value {
    var buf: [text.max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    text.writeTime(&writer, time, precision) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

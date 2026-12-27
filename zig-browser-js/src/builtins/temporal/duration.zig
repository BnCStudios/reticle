//! Temporal.Duration.

const std = @import("std");
const common = @import("../common.zig");
const durations = @import("../../dates/duration.zig");
const install_fn = @import("../install.zig");
const instances = @import("../../vm/instances.zig");
const internal = @import("../../value/internal.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");
const relative_to = @import("relative_to.zig");
const temporal = @import("../temporal.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");

const Duration = durations.Duration;
const Error = vm_mod.Error;
const Unit = units.Unit;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const State = struct {
    duration: Duration,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.Duration");

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_duration_proto = proto;
    const ctor = try temporal.class(vm, "Duration", 0, native(construct), proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    inline for (comptime std.enums.values(Unit)) |unit| {
        try install_fn.getter(vm, proto, @tagName(unit) ++ "s", native(getter(unit)));
    }
    try install_fn.getter(vm, proto, "sign", native(sign));
    try install_fn.getter(vm, proto, "blank", native(blank));
    inline for (.{
        .{ "with", 1, with },             .{ "negated", 0, negated },   .{ "abs", 0, abs },
        .{ "add", 1, add },               .{ "subtract", 1, subtract }, .{ "round", 1, round },
        .{ "total", 1, total },           .{ "toString", 0, toString }, .{ "toJSON", 0, toJson },
        .{ "toLocaleString", 0, toJson },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
}

pub fn create(vm: *Vm, result: durations.Invalid!Duration) Error!Value {
    return createFor(vm, .undefined, result);
}

/// The result of `since` or `until`, given the time from this to the other.
pub fn createSigned(vm: *Vm, result: durations.Invalid!Duration, direction: opts.Difference.Direction) Error!Value {
    const duration = result catch |err| return create(vm, err);
    return create(vm, if (direction == .since) duration.negated() else duration);
}

fn createFor(vm: *Vm, new_target: Value, result: durations.Invalid!Duration) Error!Value {
    const duration = result catch return vm.throwJsError("RangeError", "Invalid duration");
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_duration_proto), .{ .duration = duration });
}

fn need(vm: *Vm, this: Value) Error!Duration {
    return (try Slot.need(vm, this)).duration;
}

/// `ToIntegerIfIntegral`
fn integral(vm: *Vm, val: Value) Error!f64 {
    const n = try vm.toNumber(val);
    if (!std.math.isFinite(n) or @trunc(n) != n) return vm.throwJsError("RangeError", "Duration fields must be integers");
    // The sum turns -0 into 0.
    return n + 0.0;
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.Duration");
    var duration: Duration = .{};
    for (&duration.fields.values, 0..) |*field, i| {
        const val = arg(args, i);
        if (val != .undefined) field.* = try integral(vm, val);
    }
    return createFor(vm, new_target, duration.check());
}

const alphabetic = [_]Unit{ .day, .hour, .microsecond, .millisecond, .minute, .month, .nanosecond, .second, .week, .year };

/// Replace the fields of `base` that `fields` has. It must have one.
fn merge(vm: *Vm, base: Duration, fields: Value) Error!Duration {
    var result = base;
    var found = false;
    inline for (alphabetic) |unit| {
        const val = try vm.getNamed(fields, @tagName(unit) ++ "s");
        if (val != .undefined) {
            found = true;
            result.fields.set(unit, try integral(vm, val));
        }
    }
    if (!found) return vm.throwJsError("TypeError", "The object has no field of a duration");
    return result.check() catch return vm.throwJsError("RangeError", "Invalid duration");
}

/// `ToTemporalDuration`
pub fn fromValue(vm: *Vm, val: Value) Error!Duration {
    if (Slot.of(val)) |state| return state.duration;
    if (val.isObjectLike()) return merge(vm, .{}, val);
    if (val != .string) return vm.throwJsError("TypeError", "A duration must be an object or a string");
    const text = val.string.bytes;
    try vm.chargeText(text.len);
    return durations.parse(text) orelse vm.throwJsError("RangeError", "Invalid duration text");
}

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return create(vm, try fromValue(vm, arg(args, 0)));
}

/// The nanoseconds of a duration without years, months and weeks.
fn exactTime(vm: *Vm, duration: Duration) Error!i128 {
    if (duration.largestUnit().isCalendar()) return needsRelativeTo(vm);
    return duration.timeWithDays() catch unreachable;
}

fn needsRelativeTo(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "Years, months and weeks need relativeTo");
}

fn compare(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const one = try fromValue(vm, arg(args, 0));
    const two = try fromValue(vm, arg(args, 1));
    const start = try relative_to.read(vm, try opts.object(vm, arg(args, 2)));
    if (std.meta.eql(one, two)) return .{ .number = 0 };
    if (start) |origin| if (one.largestUnit().isDate() or two.largestUnit().isDate()) {
        const length = relative_to.length(origin, one) catch return relative_to.outOfRange(vm);
        return temporal.order(std.math.order(length, relative_to.length(origin, two) catch return relative_to.outOfRange(vm)));
    };
    return temporal.order(std.math.order(try exactTime(vm, one), try exactTime(vm, two)));
}

fn getter(comptime unit: Unit) common.Method {
    return struct {
        fn get(vm: *Vm, this: Value, _: []const Value) Error!Value {
            return .{ .number = (try need(vm, this)).get(unit) };
        }
    }.get;
}

fn sign(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return .{ .number = @floatFromInt((try need(vm, this)).sign()) };
}

fn blank(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return .{ .bool_val = (try need(vm, this)).sign() == 0 };
}

fn with(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const base = try need(vm, this);
    const fields = arg(args, 0);
    if (!fields.isObjectLike()) return vm.throwJsError("TypeError", "with() needs an object");
    return create(vm, try merge(vm, base, fields));
}

fn negated(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return create(vm, (try need(vm, this)).negated());
}

fn abs(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const duration = try need(vm, this);
    return create(vm, if (duration.sign() < 0) duration.negated() else duration);
}

fn add(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const one = try need(vm, this);
    return sumOf(vm, one, try fromValue(vm, arg(args, 0)));
}

fn subtract(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const one = try need(vm, this);
    return sumOf(vm, one, (try fromValue(vm, arg(args, 0))).negated());
}

fn sumOf(vm: *Vm, one: Duration, two: Duration) Error!Value {
    const sum = try exactTime(vm, one) + try exactTime(vm, two);
    return create(vm, (Duration{}).withTime(sum, one.largestUnit().larger(two.largestUnit())));
}

fn round(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const duration = try need(vm, this);
    const short = try opts.Short.init(vm, arg(args, 0), "smallestUnit");
    const largest_option = try opts.unit(vm, short.options, "largestUnit");
    const start = try relative_to.read(vm, short.options);
    const increment = try opts.roundingIncrement(vm, short.options);
    const mode = try opts.roundingMode(vm, short.options, .halfExpand);
    const smallest_given = try opts.plainUnit(vm, try short.unit(vm), "smallestUnit", .date_time);

    const smallest = smallest_given orelse Unit.nanosecond;
    const existing = duration.largestUnit();
    const largest = if (largest_option == .unit) largest_option.unit else existing.larger(smallest);
    if (smallest_given == null and largest_option == .missing) {
        return vm.throwJsError("RangeError", "smallestUnit or largestUnit is required");
    }
    if (largest.larger(smallest) != largest) return vm.throwJsError("RangeError", "smallestUnit is larger than largestUnit");
    if (smallest.perLarger()) |whole| try opts.checkIncrement(vm, increment, whole, false);
    if (increment > 1 and smallest.isDate() and largest != smallest) return opts.invalid(vm, "roundingIncrement");
    if (start) |origin| {
        const how: plain.Rounding = .{ .largest = largest, .smallest = smallest, .increment = increment, .mode = mode };
        const span = roundFrom(origin, duration, how) catch return relative_to.outOfRange(vm);
        return create(vm, span.toDuration(largest));
    }
    if (existing.isCalendar() or largest.isCalendar()) return needsRelativeTo(vm);

    const rounded = units.round(try exactTime(vm, duration), @as(i128, increment) * smallest.nanoseconds(), mode);
    return create(vm, (Duration{}).withTime(rounded, largest));
}

fn roundFrom(start: plain.Origin, duration: Duration, how: plain.Rounding) plain.OutOfRange!plain.Span {
    const end: relative_to.End = try .init(start, duration);
    if (start.offset == null) {
        if (std.meta.eql(start.at, end.local)) return .{};
        _ = try start.at.check();
        _ = try end.local.check();
    }
    const span = plain.until(start.at, end.local, how.largest);
    if (how.smallest == .nanosecond and how.increment == 1) return span;
    return plain.round(span, start, end.instant, how);
}

fn total(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const duration = try need(vm, this);
    const short = try opts.Short.init(vm, arg(args, 0), "unit");
    const start = try relative_to.read(vm, short.options);
    const unit = try opts.plainUnit(vm, try short.unit(vm), "unit", .date_time) orelse return opts.invalid(vm, "unit");
    if (start) |origin| {
        const sum = totalFrom(origin, duration, unit) catch return relative_to.outOfRange(vm);
        return .{ .number = sum };
    }
    if (unit.isCalendar()) return needsRelativeTo(vm);
    return .{ .number = units.ratio(try exactTime(vm, duration), unit.nanoseconds()) };
}

fn totalFrom(start: plain.Origin, duration: Duration, unit: Unit) plain.OutOfRange!f64 {
    const end: relative_to.End = try .init(start, duration);
    if (start.offset == null) {
        if (std.meta.eql(start.at, end.local)) return 0;
        _ = try start.at.check();
        _ = try end.local.check();
    }
    return plain.total(plain.until(start.at, end.local, unit), start, end.instant, unit);
}

fn toString(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const duration = try need(vm, this);
    const options = try opts.object(vm, arg(args, 0));
    const digits = try opts.fractionalSecondDigits(vm, options);
    const mode = try opts.roundingMode(vm, options, .trunc);
    const smallest = try opts.plainUnit(vm, try opts.unit(vm, options, "smallestUnit"), "smallestUnit", .time);
    if (smallest == .hour or smallest == .minute) return opts.invalid(vm, "smallestUnit");

    const precision: opts.Precision = .init(smallest, digits);
    if (precision.increment == 1) return textOf(vm, duration, precision.digits);
    const time = units.round(duration.time(), precision.increment, mode);
    const rounded = duration.withTime(time, duration.largestUnit().larger(.second)) catch
        return vm.throwJsError("RangeError", "Invalid duration");
    return textOf(vm, rounded, precision.digits);
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return textOf(vm, try need(vm, this), .auto);
}

fn textOf(vm: *Vm, duration: Duration, digits: durations.Digits) Error!Value {
    var buf: [durations.max_text]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    durations.write(&writer, duration, digits) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

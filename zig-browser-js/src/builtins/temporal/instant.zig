//! Temporal.Instant. `toZonedDateTimeISO` and named time zones are not there yet.

const std = @import("std");
const bigint = @import("../../bigint.zig");
const bigint_builtins = @import("../bigint.zig");
const civil = @import("../../dates/civil.zig");
const common = @import("../common.zig");
const duration_class = @import("duration.zig");
const durations = @import("../../dates/duration.zig");
const install_fn = @import("../install.zig");
const instances = @import("../../vm/instances.zig");
const internal = @import("../../value/internal.zig");
const iso_text = @import("../../dates/iso_text.zig");
const opts = @import("options.zig");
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

/// Nanoseconds from 1970 to the last instant, and back to the first.
const max: i128 = 100_000_000 * 86_400_000_000_000;
const ns_per_ms = 1_000_000;

const State = struct {
    ns: i128,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.Instant");

pub fn install(vm: *Vm, namespace: *value.JsObject) Error!void {
    const proto = vm.temporal_instant_proto;
    const statics = try temporal.class(vm, namespace, "Instant", 1, native(construct), proto);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "fromEpochMilliseconds", 1, native(fromEpochMilliseconds));
    try install_fn.method(vm, statics, "fromEpochNanoseconds", 1, native(fromEpochNanoseconds));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    try install_fn.getter(vm, proto, "epochMilliseconds", native(epochMilliseconds));
    try install_fn.getter(vm, proto, "epochNanoseconds", native(epochNanoseconds));
    inline for (.{
        .{ "add", 1, add },                  .{ "subtract", 1, subtract }, .{ "until", 1, difference(.until) },
        .{ "since", 1, difference(.since) }, .{ "round", 1, round },       .{ "equals", 1, equals },
        .{ "toString", 0, toString },        .{ "toJSON", 0, toJson },     .{ "toLocaleString", 0, toJson },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
}

pub fn create(vm: *Vm, ns: i128) Error!Value {
    return createFor(vm, .undefined, ns);
}

fn createFor(vm: *Vm, new_target: Value, ns: i128) Error!Value {
    if (@abs(ns) > max) return vm.throwJsError("RangeError", "The instant is out of range");
    return Slot.create(vm, try instances.instanceProto(vm, new_target, .temporal_instant_proto), .{ .ns = ns });
}

fn need(vm: *Vm, this: Value) Error!i128 {
    return (try Slot.need(vm, this)).ns;
}

/// Saturates, as everything beyond 127 bits is out of range anyway.
fn fromBigInt(vm: *Vm, val: Value) Error!i128 {
    const big = try bigint_builtins.toBigInt(vm, val);
    if (big.limbs.len > 2) return std.math.maxInt(i128);
    var magnitude: u128 = 0;
    for (big.limbs, 0..) |limb, i| magnitude |= @as(u128, limb) << @intCast(64 * i);
    const ns = std.math.cast(i128, magnitude) orelse return std.math.maxInt(i128);
    return if (big.negative) -ns else ns;
}

fn toBigInt(vm: *Vm, ns: i128) Error!Value {
    const magnitude = @abs(ns);
    const limbs = [2]u64{ @truncate(magnitude), @intCast(magnitude >> 64) };
    try vm.heap.countObj();
    const big = bigint.makeFromSlice(vm.heap.alloc(), ns < 0, &limbs, vm.heap.limits.max_bigint_limbs) catch |err|
        return bigint_builtins.mapBigIntError(vm, err);
    return .{ .bigint = big };
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = try instances.needNewTarget(vm, "Temporal.Instant");
    return createFor(vm, new_target, try fromBigInt(vm, arg(args, 0)));
}

/// `ToTemporalInstant`
fn fromValue(vm: *Vm, val: Value) Error!i128 {
    if (Slot.of(val)) |state| return state.ns;
    const prim = try vm.toPrimitive(val, .string);
    if (prim != .string) return vm.throwJsError("TypeError", "An instant must be a Temporal.Instant or a string");
    const text = prim.string.bytes;
    try vm.chargeText(text.len);
    const ns = instantOf(text) orelse return vm.throwJsError("RangeError", "Invalid instant text");
    if (@abs(ns) > max) return vm.throwJsError("RangeError", "The instant is out of range");
    return ns;
}

fn instantOf(text: []const u8) ?i128 {
    const parsed = iso_text.parseDateTime(text) orelse return null;
    return parsed.nanoseconds() - switch (parsed.zone) {
        .none => return null,
        .utc => 0,
        .offset => |offset| offset.nanoseconds,
    };
}

fn from(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return create(vm, try fromValue(vm, arg(args, 0)));
}

fn fromEpochMilliseconds(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const ms = try vm.toNumber(arg(args, 0));
    if (!(@abs(ms) <= 8.64e15) or @trunc(ms) != ms) return vm.throwJsError("RangeError", "Invalid number of milliseconds");
    return fromMilliseconds(vm, ms);
}

/// The instant of a valid time value.
pub fn fromMilliseconds(vm: *Vm, ms: f64) Error!Value {
    return create(vm, @as(i128, @intFromFloat(ms)) * ns_per_ms);
}

fn fromEpochNanoseconds(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return create(vm, try fromBigInt(vm, arg(args, 0)));
}

fn compare(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const one = try fromValue(vm, arg(args, 0));
    return temporal.order(std.math.order(one, try fromValue(vm, arg(args, 1))));
}

fn epochMilliseconds(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return .{ .number = @floatFromInt(@divFloor(try need(vm, this), ns_per_ms)) };
}

fn epochNanoseconds(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return toBigInt(vm, try need(vm, this));
}

fn add(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const ns = try need(vm, this);
    return create(vm, ns + try timeOnly(vm, arg(args, 0)));
}

fn subtract(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const ns = try need(vm, this);
    return create(vm, ns - try timeOnly(vm, arg(args, 0)));
}

/// Nanoseconds of a duration that has no days or larger units.
fn timeOnly(vm: *Vm, val: Value) Error!i128 {
    const duration = try duration_class.fromValue(vm, val);
    if (duration.largestUnit().isDate()) {
        return vm.throwJsError("RangeError", "Only hours and smaller units can be added to an instant");
    }
    return duration.time();
}

fn difference(comptime direction: opts.Difference.Direction) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const ns = try need(vm, this);
            const other = try fromValue(vm, arg(args, 0));
            const settings: opts.Difference = try .init(vm, arg(args, 1), direction, .time, .nanosecond, .second);
            const increment = @as(i128, settings.increment) * settings.smallest.nanoseconds();
            // Always from this instant to the other; `since` turns the result around.
            const rounded = units.round(other - ns, increment, settings.mode);
            const signed = if (direction == .since) -rounded else rounded;
            return duration_class.create(vm, (Duration{}).withTime(signed, settings.largest));
        }
    }.call;
}

fn round(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const ns = try need(vm, this);
    const short = try opts.Short.init(vm, arg(args, 0), "smallestUnit");
    const increment = try opts.roundingIncrement(vm, short.options);
    const mode = try opts.roundingMode(vm, short.options, .halfExpand);
    const smallest = try opts.plainUnit(vm, try short.unit(vm), "smallestUnit", .time) orelse
        return opts.invalid(vm, "smallestUnit");
    const size = smallest.nanoseconds();
    try opts.checkIncrement(vm, increment, @divExact(Unit.day.nanoseconds(), size), true);
    return create(vm, units.roundAsIfPositive(ns, @as(i128, increment) * size, mode));
}

fn equals(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const ns = try need(vm, this);
    return .{ .bool_val = ns == try fromValue(vm, arg(args, 0)) };
}

/// The offset from UTC in minutes of the time zone that `val` names.
fn zoneOffset(vm: *Vm, val: Value) Error!i16 {
    if (val != .string) return vm.throwJsError("TypeError", "A time zone must be a string");
    const text = val.string.bytes;
    try vm.chargeText(text.len);
    if (offsetOf(text)) |minutes| return minutes;
    if (iso_text.parseDateTime(text)) |parsed| {
        if (parsed.zone_name) |name| {
            if (offsetOf(name)) |minutes| return minutes;
        } else switch (parsed.zone) {
            .none => {},
            .utc => return 0,
            .offset => |offset| if (!offset.has_seconds) {
                return @intCast(@divExact(offset.nanoseconds, Unit.minute.nanoseconds()));
            },
        }
    }
    return vm.throwJsError("RangeError", "Unknown time zone");
}

fn offsetOf(name: []const u8) ?i16 {
    if (std.ascii.eqlIgnoreCase(name, "UTC")) return 0;
    return iso_text.parseOffsetMinutes(name);
}

fn toString(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const ns = try need(vm, this);
    const options = try opts.object(vm, arg(args, 0));
    const digits = try opts.fractionalSecondDigits(vm, options);
    const mode = try opts.roundingMode(vm, options, .trunc);
    const smallest_option = try opts.unit(vm, options, "smallestUnit");
    const zone = try opts.get(vm, options, "timeZone");
    const smallest = try opts.plainUnit(vm, smallest_option, "smallestUnit", .time);
    if (smallest == .hour) return opts.invalid(vm, "smallestUnit");
    const offset = if (zone == .undefined) null else try zoneOffset(vm, zone);

    const precision: opts.Precision = .init(smallest, digits);
    const rounded = units.roundAsIfPositive(ns, precision.increment, mode);
    if (@abs(rounded) > max) return vm.throwJsError("RangeError", "The instant is out of range");
    return textOf(vm, rounded, offset, precision);
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return textOf(vm, try need(vm, this), null, .init(null, .auto));
}

fn textOf(vm: *Vm, ns: i128, offset: ?i16, precision: opts.Precision) Error!Value {
    var buf: [64]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    writeText(&writer, ns, offset, precision) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

fn writeText(writer: *std.Io.Writer, ns: i128, offset: ?i16, precision: opts.Precision) std.Io.Writer.Error!void {
    const local = ns + @as(i128, offset orelse 0) * Unit.minute.nanoseconds();
    const day = Unit.day.nanoseconds();
    const date = civil.fromDays(@intCast(@divFloor(local, day)));
    const time: u64 = @intCast(@mod(local, day));
    if (date.year >= 0 and date.year <= 9999) {
        try writer.print("{d:0>4}", .{@abs(date.year)});
    } else try writer.print("{c}{d:0>6}", .{ @as(u8, if (date.year < 0) '-' else '+'), @abs(date.year) });
    const minutes = time / 60_000_000_000;
    try writer.print("-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}", .{ date.month, date.day, minutes / 60, minutes % 60 });
    if (!precision.minutes_only) {
        try writer.print(":{d:0>2}", .{time / 1_000_000_000 % 60});
        try durations.writeFraction(writer, @intCast(time % 1_000_000_000), precision.digits);
    }
    const minutes_off = offset orelse return writer.writeByte('Z');
    const amount = @abs(minutes_off);
    try writer.print("{c}{d:0>2}:{d:0>2}", .{ @as(u8, if (minutes_off < 0) '-' else '+'), amount / 60, amount % 60 });
}

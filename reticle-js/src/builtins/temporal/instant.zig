//! Temporal.Instant.

const std = @import("std");
const bigint = @import("../../bigint.zig");
const bigint_builtins = @import("../bigint.zig");
const common = @import("../common.zig");
const duration_class = @import("duration.zig");
const durations = @import("../../dates/duration.zig");
const install_fn = @import("../install.zig");
const instances = @import("../../vm/instances.zig");
const internal = @import("../../value/internal.zig");
const iso_text = @import("../../dates/iso_text.zig");
const opts = @import("options.zig");
const plain = @import("../../dates/plain.zig");
const temporal = @import("../temporal.zig");
const text_mod = @import("text.zig");
const time_zone = @import("time_zone.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const Duration = durations.Duration;
const Error = vm_mod.Error;
const Unit = units.Unit;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

const max = plain.max_instant;
const ns_per_ms = 1_000_000;

const State = struct {
    ns: i128,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const Slot = internal.Slot(State, "Temporal.Instant");

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.realm.object_proto);
    vm.realm.temporal_instant_proto = proto;
    const ctor = try temporal.class(vm, "Instant", 1, native(construct), proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "from", 1, native(from));
    try install_fn.method(vm, statics, "fromEpochMilliseconds", 1, native(fromEpochMilliseconds));
    try install_fn.method(vm, statics, "fromEpochNanoseconds", 1, native(fromEpochNanoseconds));
    try install_fn.method(vm, statics, "compare", 2, native(compare));

    try install_fn.getter(vm, proto, "epochMilliseconds", native(epochMilliseconds));
    try install_fn.getter(vm, proto, "epochNanoseconds", native(epochNanoseconds));
    inline for (.{
        .{ "add", 1, add },                               .{ "subtract", 1, subtract }, .{ "until", 1, difference(.until) },
        .{ "since", 1, difference(.since) },              .{ "round", 1, round },       .{ "equals", 1, equals },
        .{ "toString", 0, toString },                     .{ "toJSON", 0, toJson },     .{ "toLocaleString", 0, toJson },
        .{ "toZonedDateTimeISO", 1, toZonedDateTimeIso },
    }) |entry| try install_fn.method(vm, proto, entry[0], entry[1], native(entry[2]));
    return .{ .native_fn = ctor };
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
pub fn fromBigInt(vm: *Vm, val: Value) Error!i128 {
    const big = try bigint_builtins.toBigInt(vm, val);
    if (big.limbs.len > 2) return std.math.maxInt(i128);
    var magnitude: u128 = 0;
    for (big.limbs, 0..) |limb, i| magnitude |= @as(u128, limb) << @intCast(64 * i);
    const ns = std.math.cast(i128, magnitude) orelse return std.math.maxInt(i128);
    return if (big.negative) -ns else ns;
}

pub fn toBigInt(vm: *Vm, ns: i128) Error!Value {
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
    if (zoned_date_time.Slot.of(val)) |state| return state.ns;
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
    return milliseconds(try need(vm, this));
}

pub fn milliseconds(ns: i128) Value {
    return .{ .number = @floatFromInt(@divFloor(ns, ns_per_ms)) };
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
            return differenceOf(vm, ns, other, settings, direction);
        }
    }.call;
}

/// The duration between two instants, in units of time.
pub fn differenceOf(vm: *Vm, ns: i128, other: i128, settings: opts.Difference, direction: opts.Difference.Direction) Error!Value {
    const increment = @as(i128, settings.increment) * settings.smallest.nanoseconds();
    // Always from the first to the other; `since` turns the result around.
    const rounded = units.round(other - ns, increment, settings.mode);
    return duration_class.createSigned(vm, (Duration{}).withTime(rounded, settings.largest), direction);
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

fn toZonedDateTimeIso(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const ns = try need(vm, this);
    return zoned_date_time.create(vm, ns, try time_zone.fromValue(vm, arg(args, 0)));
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
    const offset = if (zone == .undefined) null else (try time_zone.fromValue(vm, zone)).offset;

    const precision: opts.Precision = .init(smallest, digits);
    const rounded = units.roundAsIfPositive(ns, precision.increment, mode);
    if (@abs(rounded) > max) return vm.throwJsError("RangeError", "The instant is out of range");
    return textOf(vm, rounded, offset, precision);
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return textOf(vm, try need(vm, this), null, .init(null, .auto));
}

fn textOf(vm: *Vm, ns: i128, offset: ?i16, precision: opts.Precision) Error!Value {
    var buf: [text_mod.max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    writeText(&writer, ns, offset, precision) catch unreachable;
    return .{ .string = try vm.heap.newString(writer.buffered()) };
}

fn writeText(writer: *std.Io.Writer, ns: i128, offset: ?i16, precision: opts.Precision) std.Io.Writer.Error!void {
    const local = ns + @as(i128, offset orelse 0) * Unit.minute.nanoseconds();
    try text_mod.writeDateTime(writer, .fromNanoseconds(local), precision);
    try time_zone.writeOffset(writer, offset orelse return writer.writeByte('Z'));
}

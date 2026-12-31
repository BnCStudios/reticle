//! Temporal.Now. The clock of the engine counts milliseconds.

const std = @import("std");
const common = @import("../common.zig");
const install_fn = @import("../install.zig");
const instant_class = @import("instant.zig");
const plain = @import("../../dates/plain.zig");
const plain_date = @import("plain_date.zig");
const plain_date_time = @import("plain_date_time.zig");
const plain_time = @import("plain_time.zig");
const time_zone = @import("time_zone.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");
const zoned_date_time = @import("zoned_date_time.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const native = common.native;

pub fn make(vm: *Vm) Error!Value {
    const namespace = try vm.heap.newObject(vm.realm.object_proto);
    try install_fn.toStringTag(vm, namespace, "Temporal.Now");
    inline for (.{
        .{ "timeZoneId", timeZoneId },             .{ "instant", instant },
        .{ "plainDateTimeISO", plainDateTimeIso }, .{ "zonedDateTimeISO", zonedDateTimeIso },
        .{ "plainDateISO", plainDateIso },         .{ "plainTimeISO", plainTimeIso },
    }) |entry| try install_fn.method(vm, namespace, entry[0], 0, native(entry[1]));
    return .{ .object = namespace };
}

/// Nanoseconds since 1970, as `Date.now()` has them.
fn now(vm: *Vm) i128 {
    const ns = @as(i128, vm.nowMs()) * units.Unit.millisecond.nanoseconds();
    return std.math.clamp(ns, -plain.max_instant, plain.max_instant);
}

fn zoneOf(vm: *Vm, args: []const Value) Error!time_zone.Zone {
    const given = common.arg(args, 0);
    return if (given == .undefined) time_zone.ofSystem(vm) else time_zone.fromValue(vm, given);
}

fn localNow(vm: *Vm, args: []const Value) Error!plain.DateTime {
    return (try zoneOf(vm, args)).local(now(vm));
}

fn timeZoneId(vm: *Vm, _: Value, _: []const Value) Error!Value {
    return zoned_date_time.zoneText(vm, time_zone.ofSystem(vm));
}

fn instant(vm: *Vm, _: Value, _: []const Value) Error!Value {
    return instant_class.create(vm, now(vm));
}

fn plainDateTimeIso(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return plain_date_time.create(vm, try localNow(vm, args));
}

fn zonedDateTimeIso(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const zone = try zoneOf(vm, args);
    return zoned_date_time.create(vm, now(vm), zone);
}

fn plainDateIso(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return plain_date.create(vm, (try localNow(vm, args)).date);
}

fn plainTimeIso(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return plain_time.create(vm, (try localNow(vm, args)).time);
}

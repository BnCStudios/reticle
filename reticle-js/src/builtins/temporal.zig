//! The Temporal namespace, with what its classes share.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const lazy = @import("lazy.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub fn make(vm: *Vm) Error!Value {
    const namespace = try vm.heap.newObject(vm.realm.object_proto);
    try install_fn.toStringTag(vm, namespace, "Temporal");
    try lazy.property(vm, namespace, "Duration", .temporal_duration);
    try lazy.property(vm, namespace, "Instant", .temporal_instant);
    try lazy.property(vm, namespace, "Now", .temporal_now);
    try lazy.property(vm, namespace, "PlainDate", .temporal_plain_date);
    try lazy.property(vm, namespace, "PlainDateTime", .temporal_plain_date_time);
    try lazy.property(vm, namespace, "PlainMonthDay", .temporal_plain_month_day);
    try lazy.property(vm, namespace, "PlainTime", .temporal_plain_time);
    try lazy.property(vm, namespace, "PlainYearMonth", .temporal_plain_year_month);
    try lazy.property(vm, namespace, "ZonedDateTime", .temporal_zoned_date_time);
    return .{ .object = namespace };
}

/// Make the class `name` of the namespace.
pub fn class(vm: *Vm, comptime name: []const u8, length: u8, func: value.NativeFnPtr, proto: *value.JsObject) Error!*value.JsNativeFn {
    const ctor = try install_fn.hiddenConstructor(vm, name, length, func, null, proto);
    try install_fn.toStringTag(vm, proto, "Temporal." ++ name);
    try install_fn.method(vm, proto, "valueOf", 0, common.native(noValueOf));
    return ctor;
}

/// Comparing with `<` or adding with `+` would otherwise compare or join text.
fn noValueOf(vm: *Vm, _: Value, _: []const Value) Error!Value {
    return vm.throwJsError("TypeError", "Temporal objects have no primitive value; use compare() or equals()");
}

pub fn order(result: std.math.Order) Value {
    return .{ .number = switch (result) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    } };
}

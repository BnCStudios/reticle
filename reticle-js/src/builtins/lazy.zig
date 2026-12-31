//! Built-ins that are made when they are first needed.
//!
//! Most pages use few of them, and every page starts an engine. Instead of the
//! value, its place holds an `Id`: a property of the global object from `global`, or
//! of another object from `property`. What reads the place makes the value and puts it there,
//! so script cannot tell the two apart. A write or a delete just ends it.
//! `Id` says how to make a built-in lazy.
//!
//! `Vm.find`, `Vm.findOwn`, `Vm.findOwnNear` and `Vm.getGlobal` never return an unmade
//! value. The searches of `JsObject` that take no `Vm` cannot make one and must not be
//! used for a place that can be lazy.

const std = @import("std");
const array_buffers = @import("array_buffers.zig");
const atomics = @import("atomics.zig");
const date = @import("date.zig");
const disposable_stacks = @import("disposable_stacks.zig");
const duration = @import("temporal/duration.zig");
const instant = @import("temporal/instant.zig");
const now = @import("temporal/now.zig");
const plain_date = @import("temporal/plain_date.zig");
const plain_date_time = @import("temporal/plain_date_time.zig");
const plain_month_day = @import("temporal/plain_month_day.zig");
const plain_time = @import("temporal/plain_time.zig");
const plain_year_month = @import("temporal/plain_year_month.zig");
const temporal = @import("temporal.zig");
const Realm = @import("../realm.zig").Realm;
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const weak_references = @import("weak_references.zig");
const zoned_date_time = @import("temporal/zoned_date_time.zig");

const Error = vm_mod.Error;
const JsObject = value.JsObject;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// To make a built-in lazy:
///
/// 1. Give it an `Id`, and an `Entry` in `entry`. Its `make` returns the value. It
///    runs no script, adds no globals and is run again if it runs out of memory.
/// 2. Give the fields of `Realm` for its prototypes the type `?*JsObject = null`, list
///    them in `protos`, and let `make` set them. Native code reads them with
///    `proto`; `instances.instanceProto` does so by itself.
/// 3. Call `global` or `property` where it was made before.
pub const Id = enum(u8) {
    async_disposable_stack,
    atomics,
    date,
    disposable_stack,
    finalization_registry,
    shared_array_buffer,
    temporal,
    temporal_duration,
    temporal_instant,
    temporal_now,
    temporal_plain_date,
    temporal_plain_date_time,
    temporal_plain_month_day,
    temporal_plain_time,
    temporal_plain_year_month,
    temporal_zoned_date_time,
    weak_ref,
    /// Made by the embedder, from the name of its place: `realm.Host.make`.
    host,
    /// An accessor of the embedder: `realm.Host.make_accessor`. Until then its place has
    /// `undefined` for both functions, so that it is an accessor to whoever only asks that.
    host_accessor,
};

const Field = std.meta.FieldEnum(Realm);

const Entry = struct {
    make: *const fn (*Vm) Error!Value,
    /// The fields of `Realm` that `make` sets.
    protos: []const Field = &.{},
};

fn entry(id: Id) Entry {
    return switch (id) {
        .async_disposable_stack => .{ .make = disposable_stacks.makeAsync, .protos = &.{.async_disposable_stack_proto} },
        .atomics => .{ .make = atomics.make },
        .date => .{ .make = date.make, .protos = &.{.date_proto} },
        .disposable_stack => .{ .make = disposable_stacks.make, .protos = &.{.disposable_stack_proto} },
        .finalization_registry => .{ .make = weak_references.makeRegistry, .protos = &.{.finalization_registry_proto} },
        .shared_array_buffer => .{ .make = array_buffers.makeShared, .protos = &.{.shared_array_buffer_proto} },
        .temporal => .{ .make = temporal.make },
        .temporal_duration => .{ .make = duration.make, .protos = &.{.temporal_duration_proto} },
        .temporal_instant => .{ .make = instant.make, .protos = &.{.temporal_instant_proto} },
        .temporal_now => .{ .make = now.make },
        .temporal_plain_date => .{ .make = plain_date.make, .protos = &.{.temporal_plain_date_proto} },
        .temporal_plain_date_time => .{ .make = plain_date_time.make, .protos = &.{.temporal_plain_date_time_proto} },
        .temporal_plain_month_day => .{ .make = plain_month_day.make, .protos = &.{.temporal_plain_month_day_proto} },
        .temporal_plain_time => .{ .make = plain_time.make, .protos = &.{.temporal_plain_time_proto} },
        .temporal_plain_year_month => .{ .make = plain_year_month.make, .protos = &.{.temporal_plain_year_month_proto} },
        .temporal_zoned_date_time => .{ .make = zoned_date_time.make, .protos = &.{.temporal_zoned_date_time_proto} },
        .weak_ref => .{ .make = weak_references.makeWeakRef, .protos = &.{.weak_ref_proto} },
        .host, .host_accessor => .{ .make = notHere },
    };
}

fn notHere(_: *Vm) Error!Value {
    unreachable;
}

fn getNamed(vm: *Vm, name: []const u8, id: Id) Error!Value {
    if (id != .host) return try get(vm, id);
    const host = vm.realm.host.?;
    return try host.make.?(host.ctx, name);
}

/// The values that were made, by `Id`.
pub const Made = std.EnumArray(Id, ?Value);

/// The built-in itself, whatever script did to its place.
pub fn get(vm: *Vm, id: Id) Error!Value {
    if (vm.realm.lazy_made.get(id)) |made| return made;
    switch (id) {
        inline else => |known| {
            const how = comptime entry(known);
            errdefer inline for (how.protos) |field| {
                @field(vm.realm, @tagName(field)) = null;
            };
            const made = try how.make(vm);
            vm.realm.lazy_made.set(known, made);
            return made;
        },
    }
}

/// The prototype in the field `field` of the realm.
pub fn proto(vm: *Vm, comptime field: Field) Error!*JsObject {
    if (@field(vm.realm, @tagName(field))) |made| return made;
    const id = comptime for (std.enums.values(Id)) |id| {
        if (std.mem.findScalar(Field, entry(id).protos, field) != null) break id;
    } else @compileError("no lazy built-in sets " ++ @tagName(field));
    _ = try get(vm, id);
    return @field(vm.realm, @tagName(field)).?;
}

/// Define a global that is deletable, writable and not made yet.
pub fn global(vm: *Vm, name: []const u8, id: Id) Error!void {
    try property(vm, vm.realm.global_object, name, id);
}

/// Define a property as `JsObject.defineHidden` does, but not made yet.
pub fn property(vm: *Vm, obj: *JsObject, key: []const u8, id: Id) Error!void {
    try obj.defineHidden(vm.heap.alloc(), key, .undefined);
    obj.setLazy(key, id);
}

/// Make the value of the property `key`, which `obj` has or inherits.
pub noinline fn fillProperty(vm: *Vm, obj: *const JsObject, key: []const u8, id: Id) Error!value.Property {
    const holder = obj.holderOf(key);
    const before = vm.enter(vm.realmAt(holder.realm));
    defer _ = vm.enter(before);
    if (id == .host_accessor) {
        const host = vm.realm.host.?;
        const getter, const setter = try host.make_accessor.?(host.ctx, holder, key);
        return obj.fillLazy(vm.heap.alloc(), key, .undefined, getter, setter);
    }
    return obj.fillLazy(vm.heap.alloc(), key, try getNamed(vm, key, id), null, null);
}

const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const guard = @import("../guard.zig");
const host_fn_mod = @import("host_fn.zig");
const strings_mod = @import("strings.zig");
const window_mod = @import("window.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

const Areas = js_mod.internal.Slot(struct { area: storage_mod.StorageArea }, "Storage");

pub fn isArea(val: Value) bool {
    return Areas.of(val) != null;
}

pub fn dispatchStorageEvent(self: *Bridge, ev: *const storage_mod.StorageEvent) !void {
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const ev_obj = try window_mod.beginEvent(self);
    if (ev.key) |k| {
        try ev_obj.set(ha, "key", .{ .string = try vm.heap.newString(k) });
    } else {
        try ev_obj.set(ha, "key", .null_val);
    }
    if (ev.old_value) |ov| {
        try ev_obj.set(ha, "oldValue", .{ .string = try vm.heap.newString(ov) });
    } else {
        try ev_obj.set(ha, "oldValue", .null_val);
    }
    if (ev.new_value) |nv| {
        try ev_obj.set(ha, "newValue", .{ .string = try vm.heap.newString(nv) });
    } else {
        try ev_obj.set(ha, "newValue", .null_val);
    }
    if (ev.url) |u| {
        try ev_obj.set(ha, "url", .{ .string = try vm.heap.newString(u) });
    } else {
        try ev_obj.set(ha, "url", .{ .string = try vm.heap.newString("") });
    }
    const area_obj = if (ev.area == .local) self.local_storage_obj else self.session_storage_obj;
    try ev_obj.set(ha, "storageArea", if (area_obj) |ao| .{ .object = ao } else .null_val);
    try window_mod.dispatchObject(self, "storage", ev_obj);
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    if (self.isWithoutData()) return refuse(self);
    const storage_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, storage_proto, "getItem", self, jsStorageGetItem);
    try addHostMethod(vm, storage_proto, "setItem", self, jsStorageSetItem);
    try addHostMethod(vm, storage_proto, "removeItem", self, jsStorageRemoveItem);
    try addHostMethod(vm, storage_proto, "clear", self, jsStorageClear);
    try addHostMethod(vm, storage_proto, "key", self, jsStorageKey);
    try addHostAccessor(vm, storage_proto, "length", self, jsStorageLength, null);

    const local_obj = (try Areas.create(vm, storage_proto, .{ .area = .local })).object;
    self.local_storage_obj = local_obj;
    try vm.realm.global_object.set(vm.heap.alloc(), "localStorage", .{ .object = local_obj });

    const session_obj = (try Areas.create(vm, storage_proto, .{ .area = .session })).object;
    self.session_storage_obj = session_obj;
    try vm.realm.global_object.set(vm.heap.alloc(), "sessionStorage", .{ .object = session_obj });
}

fn refuse(self: *Bridge) !void {
    const vm = &self.js.inner;
    inline for (.{ "localStorage", "sessionStorage" }) |name| {
        try addHostAccessor(vm, vm.realm.global_object, name, self, struct {
            fn get(vm_p: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
                return vmFromOpaque(vm_p).throwJsError("SecurityError", "Failed to read the '" ++ name ++ "' property from 'Window': The document has no origin that could have storage.");
            }
        }.get, null);
    }
}

fn areaOf(vm: *js_mod.vm.Vm, this_val: Value) !storage_mod.StorageArea {
    return (try guard.receiver(vm, Areas, this_val)).area;
}

fn jsStorageLength(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    const n = bridge.storage_manager.length(area, bridge.storageOrigin()) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    return .{ .number = @floatFromInt(n) };
}

fn jsStorageGetItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len == 0) return .null_val;
    const key_str = try vm.valueToString(args[0]);
    const val = try bridge.storage_manager.getItem(area, bridge.storageOrigin(), key_str.bytes);
    if (val) |v| {
        return .{ .string = try strings_mod.newCharged(vm, v) };
    }
    return .null_val;
}

fn jsStorageSetItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len < 2) return .undefined;
    const key_str = try vm.valueToString(args[0]);
    const val_str = try vm.valueToString(args[1]);
    try bridge.storage_manager.setItemInContext(area, bridge.storageOrigin(), key_str.bytes, val_str.bytes, bridge.context_id, bridge.current_url.*);
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        if (area == .local) "localStorage.setItem" else "sessionStorage.setItem",
        key_str.bytes,
    );
    return .undefined;
}

fn jsStorageRemoveItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len == 0) return .undefined;
    const key_str = try vm.valueToString(args[0]);
    try bridge.storage_manager.removeItemInContext(area, bridge.storageOrigin(), key_str.bytes, bridge.context_id, bridge.current_url.*);
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        if (area == .local) "localStorage.removeItem" else "sessionStorage.removeItem",
        key_str.bytes,
    );
    return .undefined;
}

fn jsStorageClear(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    try bridge.storage_manager.clearInContext(area, bridge.storageOrigin(), bridge.context_id, bridge.current_url.*);
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        if (area == .local) "localStorage.clear" else "sessionStorage.clear",
        bridge.current_url.*,
    );
    return .undefined;
}

fn jsStorageKey(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len == 0) return .null_val;
    const idx_f = args[0].toNumber();
    if (!std.math.isFinite(idx_f) or idx_f < 0 or idx_f >= @as(f64, @floatFromInt(std.math.maxInt(u32)))) {
        return .null_val;
    }
    const idx: usize = @intFromFloat(idx_f);
    if (try bridge.storage_manager.key(area, bridge.storageOrigin(), idx)) |k| {
        return .{ .string = try strings_mod.newCharged(vm, k) };
    }
    return .null_val;
}

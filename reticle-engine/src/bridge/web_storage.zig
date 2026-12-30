const storage_mod = @import("storage");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const guard = @import("../guard.zig");
const host_fn_mod = @import("host_fn.zig");
const owners = @import("owners.zig");
const strings_mod = @import("strings.zig");
const window_mod = @import("window.zig");

const Error = js_mod.Error;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const internal = js_mod.internal;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

const Area = struct {
    pub const names: internal.Names = .{ .get = getNamed, .list = listNames, .change = .{ .set = setNamed, .delete = deleteNamed } };

    area: storage_mod.StorageArea,
};

const Areas = internal.Slot(Area, "Storage");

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
    const area_obj = switch (ev.area) {
        .local => self.local_storage_obj,
        .session => self.session_storage_obj,
    };
    try ev_obj.set(ha, "storageArea", if (area_obj) |ao| .{ .object = ao } else .null_val);
    try window_mod.dispatchObject(self, "storage", ev_obj);
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const storage_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, storage_proto, "getItem", self, jsStorageGetItem);
    try addHostMethod(vm, storage_proto, "setItem", self, jsStorageSetItem);
    try addHostMethod(vm, storage_proto, "removeItem", self, jsStorageRemoveItem);
    try addHostMethod(vm, storage_proto, "clear", self, jsStorageClear);
    try addHostMethod(vm, storage_proto, "key", self, jsStorageKey);
    try addHostAccessor(vm, storage_proto, "length", self, jsStorageLength, null);

    try js_mod.install.toStringTag(vm, storage_proto, "Storage");
    _ = try js_mod.install.constructorCtx(vm, "Storage", 0, host_fn_mod.guarded(illegalConstructor), self, storage_proto);
    if (self.isWithoutData() or self.isRefusedGuest()) return refuse(self);

    const local_obj = (try Areas.create(vm, storage_proto, .{ .area = .local })).object;
    self.local_storage_obj = local_obj;
    try vm.realm.global_object.set(vm.heap.alloc(), "localStorage", .{ .object = local_obj });

    const session_obj = (try Areas.create(vm, storage_proto, .{ .area = .session })).object;
    self.session_storage_obj = session_obj;
    try vm.realm.global_object.set(vm.heap.alloc(), "sessionStorage", .{ .object = session_obj });
}

fn illegalConstructor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal constructor");
}

fn refuse(self: *Bridge) !void {
    const vm = &self.js.inner;
    inline for (.{ "localStorage", "sessionStorage" }) |name| {
        try addHostAccessor(vm, vm.realm.global_object, name, self, struct {
            fn get(vm_p: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
                return vmFromOpaque(vm_p).throwJsError("SecurityError", "Failed to read the '" ++ name ++ "' property from 'Window': Access is denied for this document.");
            }
        }.get, null);
    }
}

/// `localStorage` is one for all pages of a browser context, `sessionStorage` one for each page.
fn managerOf(bridge: *Bridge, area: storage_mod.StorageArea) *storage_mod.StorageManager {
    const areas: storage_mod.StorageManager.StorageAreaResolver = .{ .page = &bridge.profile.storage, .context = bridge.storage_manager };
    return areas.resolve(area);
}

fn areaOf(vm: *Vm, this_val: Value) !storage_mod.StorageArea {
    return (try guard.receiver(vm, Areas, this_val)).area;
}

fn jsStorageLength(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    const n = managerOf(bridge, area).length(area, bridge.storageOrigin()) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    return .{ .number = @floatFromInt(n) };
}

fn jsStorageGetItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len < 1) return vm.throwJsError("TypeError", "Not enough arguments to Storage.getItem");
    const key_str = try vm.valueToString(args[0]);
    const val = try managerOf(bridge, area).getItem(area, bridge.storageOrigin(), key_str.bytes);
    if (val) |v| {
        return .{ .string = try strings_mod.newCharged(vm, v) };
    }
    return .null_val;
}

fn jsStorageSetItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "Not enough arguments to Storage.setItem");
    const key_str = try vm.valueToString(args[0]);
    const val_str = try vm.valueToString(args[1]);
    try store(bridge, area, key_str.bytes, val_str.bytes);
    return .undefined;
}

fn store(bridge: *Bridge, area: storage_mod.StorageArea, key: []const u8, text: []const u8) !void {
    try managerOf(bridge, area).setItemInContext(area, bridge.storageOrigin(), key, text, bridge.context_id, bridge.current_url.*);
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        switch (area) {
            .local => "localStorage.setItem",
            .session => "sessionStorage.setItem",
        },
        key,
    );
}

fn jsStorageRemoveItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len < 1) return vm.throwJsError("TypeError", "Not enough arguments to Storage.removeItem");
    try remove(bridge, area, (try vm.valueToString(args[0])).bytes);
    return .undefined;
}

fn remove(bridge: *Bridge, area: storage_mod.StorageArea, key: []const u8) !void {
    try managerOf(bridge, area).removeItemInContext(area, bridge.storageOrigin(), key, bridge.context_id, bridge.current_url.*);
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        switch (area) {
            .local => "localStorage.removeItem",
            .session => "sessionStorage.removeItem",
        },
        key,
    );
}

fn jsStorageClear(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    try managerOf(bridge, area).clearInContext(area, bridge.storageOrigin(), bridge.context_id, bridge.current_url.*);
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        switch (area) {
            .local => "localStorage.clear",
            .session => "sessionStorage.clear",
        },
        bridge.current_url.*,
    );
    return .undefined;
}

fn jsStorageKey(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = try areaOf(vm, this_val);
    if (args.len < 1) return vm.throwJsError("TypeError", "Not enough arguments to Storage.key");
    const idx: u32 = @bitCast((Value{ .number = try vm.toNumber(args[0]) }).toInt32());
    if (try managerOf(bridge, area).key(area, bridge.storageOrigin(), idx)) |k| {
        return .{ .string = try strings_mod.newCharged(vm, k) };
    }
    return .null_val;
}

fn areaOfObject(obj: *const JsObject) storage_mod.StorageArea {
    return Areas.of(.{ .object = @constCast(obj) }).?.area;
}

/// The items as properties. What every storage has, such as `getItem`, comes first.
fn getNamed(vm: *Vm, obj: *const JsObject, key: []const u8) Error!?js_mod.value.Property {
    if (obj.proto) |proto| if (try vm.find(proto, key) != null) return null;
    const bridge = owners.bridgeOf(vm, obj);
    const area = areaOfObject(obj);
    const text = managerOf(bridge, area).getItem(area, bridge.storageOrigin(), key) catch |err| return vm.mapNativeError(err);
    return .{ .key = key, .val = .{ .string = try strings_mod.newCharged(vm, text orelse return null) } };
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) Error!void {
    const bridge = owners.bridgeOf(vm, obj);
    const area = areaOfObject(obj);
    var i: usize = 0;
    while (managerOf(bridge, area).key(area, bridge.storageOrigin(), i) catch |err| return vm.mapNativeError(err)) |key| : (i += 1) {
        try out.items.append(vm.heap.alloc(), .{ .string = try strings_mod.newCharged(vm, key) });
    }
}

fn setNamed(vm: *Vm, obj: *JsObject, key: []const u8, val: Value) Error!void {
    const text = (try vm.valueToString(val)).bytes;
    if (obj.proto) |proto| if (try vm.find(proto, key) != null) return;
    store(owners.bridgeOf(vm, obj), areaOfObject(obj), key, text) catch |err| return vm.mapNativeError(err);
}

fn deleteNamed(vm: *Vm, obj: *JsObject, key: []const u8) Error!void {
    remove(owners.bridgeOf(vm, obj), areaOfObject(obj), key) catch |err| return vm.mapNativeError(err);
}

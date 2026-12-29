const js_mod = @import("js");
const host_mod = @import("host.zig");
const idb_transaction_mod = @import("idb_transaction.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;

pub fn makeIdbRequestObj(vm: *Vm) !*JsObject {
    const ha = vm.heap.alloc();
    const req = try vm.heap.newObject(vm.realm.object_proto);
    try req.set(ha, "readyState", .{ .string = try vm.heap.newString("pending") });
    try req.set(ha, "result", .undefined);
    try req.set(ha, "error", .null_val);
    try req.set(ha, "onsuccess", .null_val);
    try req.set(ha, "onerror", .null_val);
    return req;
}

/// Calls the handler that `target` has in its property `handler`.
pub fn fire(vm: *Vm, target: *JsObject, handler: []const u8, event_type: []const u8) !void {
    if (!hasHandler(target, handler)) return;
    const event = (try Events.create(vm, vm.realm.object_proto, .{})).object;
    try describe(vm, event, target, event_type);
    try call(vm, target, handler, event);
}

fn hasHandler(target: *const JsObject, handler: []const u8) bool {
    const callback = target.getOwn(handler) orelse return false;
    return callback == .function or callback == .native_fn;
}

fn describe(vm: *Vm, event: *JsObject, target: *JsObject, event_type: []const u8) !void {
    const ha = vm.heap.alloc();
    try event.set(ha, "type", .{ .string = try vm.heap.newString(event_type) });
    try event.set(ha, "target", .{ .object = target });
}

fn call(vm: *Vm, target: *JsObject, handler: []const u8, event: *JsObject) !void {
    try event.set(vm.heap.alloc(), "currentTarget", .{ .object = target });
    _ = try vm.callValue(target.getOwn(handler).?, .{ .object = target }, &.{.{ .object = event }});
}

const Events = js_mod.Slot(struct { prevented: bool = false, stopped: bool = false }, "Event");

/// Sends the error event of `request` to it, its transaction and the database of that. Returns
/// whether script called `preventDefault`, which keeps the transaction from being aborted.
pub fn fireError(vm: *Vm, host: *StorageBindingsHost, request: *JsObject, transaction: ?*JsObject) !bool {
    var path: [3]?*JsObject = .{ request, transaction, null };
    if (transaction) |object| if (idb_transaction_mod.Transactions.of(.{ .object = object })) |state| {
        path[2] = state.database;
    };
    const event = (try Events.create(vm, vm.realm.object_proto, .{})).object;
    const state = Events.of(.{ .object = event }).?;
    const ha = vm.heap.alloc();
    try describe(vm, event, request, "error");
    try event.set(ha, "bubbles", .{ .bool_val = true });
    try event.set(ha, "cancelable", .{ .bool_val = true });
    try event.set(ha, "defaultPrevented", .{ .bool_val = false });
    try host_mod.addHostMethod(vm, event, "preventDefault", host, preventDefault);
    try host_mod.addHostMethod(vm, event, "stopPropagation", host, stopPropagation);
    for (path) |step| {
        const target = step orelse continue;
        if (hasHandler(target, "onerror")) try call(vm, target, "onerror", event);
        if (state.stopped) break;
    }
    return state.prevented;
}

fn preventDefault(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = host_mod.vmFromOpaque(vm_p);
    (try Events.need(vm, this_val)).prevented = true;
    try this_val.object.set(vm.heap.alloc(), "defaultPrevented", .{ .bool_val = true });
    return .undefined;
}

fn stopPropagation(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    (try Events.need(host_mod.vmFromOpaque(vm_p), this_val)).stopped = true;
    return .undefined;
}

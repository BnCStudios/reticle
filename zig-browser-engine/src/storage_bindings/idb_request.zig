const js_mod = @import("js");
const host_mod = @import("host.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn makeIdbRequestObj(vm: *Vm) !*JsObject {
    const ha = vm.heap.alloc();
    const req = try vm.heap.newObject(vm.object_proto);
    try req.set(ha, "readyState", .{ .string = try vm.heap.newString("pending") });
    try req.set(ha, "result", .undefined);
    try req.set(ha, "error", .null_val);
    try req.set(ha, "onsuccess", .null_val);
    try req.set(ha, "onerror", .null_val);
    return req;
}

pub fn scheduleIdbRequestFire(vm: *Vm, host: *StorageBindingsHost, req: *JsObject, is_error: bool) !void {
    const ha = vm.heap.alloc();
    // Set readyState done and schedule microtask to invoke onsuccess/onerror.
    try req.set(ha, "readyState", .{ .string = try vm.heap.newString("done") });
    const p = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("__zbe_idb_req_cb", if (is_error) jsIdbRunReqError else jsIdbRunReqSuccess, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = runner },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .object = req },
    });
}

pub fn jsIdbRunReqSuccess(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len > 0 and args[0] == .object) try fire(vmFromOpaque(vm_p), args[0].object, "onsuccess", "success");
    return .undefined;
}

pub fn jsIdbRunReqError(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len > 0 and args[0] == .object) try fire(vmFromOpaque(vm_p), args[0].object, "onerror", "error");
    return .undefined;
}

/// Calls the handler that `target` has in its property `handler`.
pub fn fire(vm: *Vm, target: *JsObject, handler: []const u8, event_type: []const u8) !void {
    const callback = target.getOwn(handler) orelse return;
    if (callback != .function and callback != .native_fn) return;
    const ha = vm.heap.alloc();
    const event = try vm.heap.newObject(vm.object_proto);
    try event.set(ha, "type", .{ .string = try vm.heap.newString(event_type) });
    try event.set(ha, "target", .{ .object = target });
    _ = try vm.callValue(callback, .{ .object = target }, &.{.{ .object = event }});
}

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
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0 or args[0] != .object) return .undefined;
    const req = args[0].object;
    if (req.getOwn("onsuccess")) |cb| {
        if (cb == .function or cb == .native_fn) {
            const ha = vm.heap.alloc();
            const evt = try vm.heap.newObject(vm.object_proto);
            try evt.set(ha, "type", .{ .string = try vm.heap.newString("success") });
            try evt.set(ha, "target", .{ .object = req });
            _ = try vm.callValue(cb, .{ .object = req }, &.{.{ .object = evt }});
        }
    }
    return .undefined;
}

pub fn jsIdbRunReqError(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0 or args[0] != .object) return .undefined;
    const req = args[0].object;
    if (req.getOwn("onerror")) |cb| {
        if (cb == .function or cb == .native_fn) {
            const ha = vm.heap.alloc();
            const evt = try vm.heap.newObject(vm.object_proto);
            try evt.set(ha, "type", .{ .string = try vm.heap.newString("error") });
            try evt.set(ha, "target", .{ .object = req });
            _ = try vm.callValue(cb, .{ .object = req }, &.{.{ .object = evt }});
        }
    }
    return .undefined;
}

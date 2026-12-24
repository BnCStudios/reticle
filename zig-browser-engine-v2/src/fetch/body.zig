const js_v2 = @import("js_v2");
const abort_mod = @import("abort.zig");
const host_mod = @import("host.zig");

const Value = js_v2.Value;
const makeDomException = abort_mod.makeDomException;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn jsBodyText(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const p = try vm.heap.newPromise();
    if (this_val != .object) {
        try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Invalid body receiver"));
        return .{ .promise = p };
    }
    if (this_val.object.getOwn("bodyUsed")) |bu| {
        if (bu.isTruthy()) {
            try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Body has already been consumed"));
            return .{ .promise = p };
        }
    }
    try this_val.object.set(vm.heap.alloc(), "bodyUsed", .{ .bool_val = true });
    const body_val = this_val.object.getOwn("__zbe_body") orelse Value{ .string = try vm.heap.newString("") };
    const body_s = try vm.valueToString(body_val);
    try vm.resolvePromise(p, .{ .string = body_s });
    return .{ .promise = p };
}

pub fn jsBodyJson(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const p = try vm.heap.newPromise();
    if (this_val != .object) {
        try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Invalid body receiver"));
        return .{ .promise = p };
    }
    if (this_val.object.getOwn("bodyUsed")) |bu| {
        if (bu.isTruthy()) {
            try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Body has already been consumed"));
            return .{ .promise = p };
        }
    }
    try this_val.object.set(vm.heap.alloc(), "bodyUsed", .{ .bool_val = true });
    const body_val = this_val.object.getOwn("__zbe_body") orelse Value{ .string = try vm.heap.newString("") };
    const body_s = try vm.valueToString(body_val);

    // Invoke built-in JSON.parse(body)
    if (vm.global_env.get("JSON")) |json_val| {
        if (json_val == .object) {
            if (json_val.object.get("parse")) |parse_fn| {
                const parsed = vm.callValue(parse_fn, json_val, &.{.{ .string = body_s }}) catch |err| switch (err) {
                    else => return err,
                    error.JsException => {
                        const rej = vm.thrown orelse try makeDomException(vm, "SyntaxError", "Invalid JSON");
                        vm.thrown = null;
                        try vm.settlePromise(p, false, rej);
                        return .{ .promise = p };
                    },
                };
                try vm.resolvePromise(p, parsed);
                return .{ .promise = p };
            }
        }
    }
    try vm.settlePromise(p, false, try makeDomException(vm, "SyntaxError", "JSON.parse unavailable"));
    return .{ .promise = p };
}

pub fn jsBodyArrayBuffer(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const p = try vm.heap.newPromise();
    if (this_val != .object) {
        try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Invalid body receiver"));
        return .{ .promise = p };
    }
    if (this_val.object.getOwn("bodyUsed")) |bu| {
        if (bu.isTruthy()) {
            try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Body has already been consumed"));
            return .{ .promise = p };
        }
    }
    try this_val.object.set(ha, "bodyUsed", .{ .bool_val = true });
    const body_val = this_val.object.getOwn("__zbe_body") orelse Value{ .string = try vm.heap.newString("") };
    const body_s = try vm.valueToString(body_val);

    // Build ArrayBuffer-like object with byteLength and bytes array (Uint8-compatible).
    const ab = try vm.heap.newObject(vm.object_proto);
    const bytes_arr = try vm.heap.newArray();
    for (body_s.bytes) |b| {
        try bytes_arr.items.append(ha, .{ .number = @floatFromInt(b) });
    }
    try ab.set(ha, "byteLength", .{ .number = @floatFromInt(body_s.bytes.len) });
    try ab.set(ha, "bytes", .{ .array = bytes_arr });
    try vm.resolvePromise(p, .{ .object = ab });
    return .{ .promise = p };
}

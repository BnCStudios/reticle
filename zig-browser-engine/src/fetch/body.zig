//! The bytes of a body, which `__zbe_body` holds as a string, or as an ArrayBuffer when
//! they are not text.

const std = @import("std");
const js_mod = @import("js");
const abort_mod = @import("abort.zig");
const host_mod = @import("host.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const makeDomException = abort_mod.makeDomException;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn makeBody(vm: *Vm, bytes: []const u8) !Value {
    if (std.unicode.utf8ValidateSlice(bytes)) return .{ .string = try vm.heap.newString(bytes) };
    const buffer = try vm.heap.newArrayBuffer(bytes.len);
    @memcpy(buffer.bytes, bytes);
    return .{ .array_buffer = buffer };
}

/// The body that a request takes from `val`, which script can go on changing.
pub fn extractBody(vm: *Vm, val: Value) !Value {
    if (val != .array_buffer) return .{ .string = try vm.toUsvString(val) };
    const bytes = val.array_buffer.bytes;
    try vm.chargeBytes(bytes.len);
    const copy = try vm.heap.newArrayBuffer(bytes.len);
    @memcpy(copy.bytes, bytes);
    return .{ .array_buffer = copy };
}

pub fn bodyBytes(vm: *Vm, body: ?Value) ![]const u8 {
    const val = body orelse return "";
    return if (val == .array_buffer) val.array_buffer.bytes else (try vm.toUsvString(val)).bytes;
}

pub fn bodyText(vm: *Vm, body: ?Value) !Value {
    const val = body orelse return .{ .string = try vm.heap.newString("") };
    return .{ .string = if (val == .array_buffer) try vm.decodeUtf8(val.array_buffer.bytes) else try vm.toUsvString(val) };
}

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
    try vm.resolvePromise(p, try bodyText(vm, this_val.object.getOwn("__zbe_body")));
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
    const text = try bodyText(vm, this_val.object.getOwn("__zbe_body"));

    // Invoke built-in JSON.parse(body)
    if (vm.global_env.get("JSON")) |json_val| {
        if (json_val == .object) {
            if (json_val.object.get("parse")) |parse_fn| {
                const parsed = vm.callValue(parse_fn, json_val, &.{text}) catch |err| switch (err) {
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
    const body = try bodyBytes(vm, this_val.object.getOwn("__zbe_body"));

    // Build ArrayBuffer-like object with byteLength and bytes array (Uint8-compatible).
    const ab = try vm.heap.newObject(vm.object_proto);
    const bytes_arr = try vm.heap.newArray();
    for (body) |b| {
        try bytes_arr.items.append(ha, .{ .number = @floatFromInt(b) });
    }
    try ab.set(ha, "byteLength", .{ .number = @floatFromInt(body.len) });
    try ab.set(ha, "bytes", .{ .array = bytes_arr });
    try vm.resolvePromise(p, .{ .object = ab });
    return .{ .promise = p };
}

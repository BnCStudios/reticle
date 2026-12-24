const std = @import("std");
const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// What an operation on a proxy works with, read once: the script it runs can
/// revoke the proxy.
const ProxyOperation = struct { target: Value, handler: Value, trap: ?Value };

pub fn proxyOperation(self: *Vm, pr: *value.JsProxy, trap_name: []const u8) Error!ProxyOperation {
    const handler = pr.handler orelse {
        return self.throwJsError("TypeError", "Cannot perform operation on a proxy that has been revoked");
    };
    const target = pr.target;
    const trap = try self.getNamed(handler, trap_name);
    if (trap.isNullish()) return .{ .target = target, .handler = handler, .trap = null };
    if (!trap.isCallable()) {
        return self.throwJsError("TypeError", "Proxy trap is not a function");
    }
    return .{ .target = target, .handler = handler, .trap = trap };
}

fn enterProxy(self: *Vm) Error!void {
    if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
    self.call_depth += 1;
}

/// The property key `val` stands for. Converting it can run script.
fn propertyKey(self: *Vm, val: Value) Error!Value {
    // A number becomes a string when a trap gets it.
    return if (val == .symbol or val == .number) val else .{ .string = try self.valueToString(val) };
}

fn trapKey(self: *Vm, key: Value) Error!Value {
    return if (key == .symbol) key else .{ .string = try self.valueToString(key) };
}

pub fn proxyGet(self: *Vm, pr: *value.JsProxy, key_val: Value, receiver: Value) Error!Value {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try propertyKey(self, key_val);
    const op = try self.proxyOperation(pr, "get");
    const trap = op.trap orelse return try self.getPropertyWithReceiver(op.target, key, receiver);
    return try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key), receiver });
}

pub fn proxySet(self: *Vm, pr: *value.JsProxy, key_val: Value, val: Value, receiver: Value) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try propertyKey(self, key_val);
    const op = try self.proxyOperation(pr, "set");
    const trap = op.trap orelse return try self.setPropertyChecked(op.target, key, val, receiver);
    return (try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key), val, receiver })).isTruthy();
}

pub fn proxyHas(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try propertyKey(self, key_val);
    const op = try self.proxyOperation(pr, "has");
    const trap = op.trap orelse return try self.hasProperty(op.target, key);
    return (try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key) })).isTruthy();
}

pub fn proxySetProto(self: *Vm, pr: *value.JsProxy, proto: ?*value.JsObject) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "setPrototypeOf");
    const trap = op.trap orelse return try objects.setProto(self, op.target, proto);
    return (try self.callValue(trap, op.handler, &.{ op.target, if (proto) |p| p.asValue() else .null_val })).isTruthy();
}

pub fn proxyDeleteProperty(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try propertyKey(self, key_val);
    const op = try self.proxyOperation(pr, "deleteProperty");
    const trap = op.trap orelse return try self.deleteProperty(op.target, key);
    return (try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key) })).isTruthy();
}

pub fn proxyOwnKeys(self: *Vm, pr: *value.JsProxy) Error!*value.JsArray {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "ownKeys");
    const trap = op.trap orelse return try self.ownKeys(op.target);
    const res = try self.callValue(trap, op.handler, &.{op.target});
    if (!res.isObjectLike()) {
        return self.throwJsError("TypeError", "Proxy ownKeys trap must return an object");
    }
    const out = try self.heap.newArray();
    const len = if (res == .array) res.array.items.items.len else len: {
        const length = try self.getNamed(res, "length");
        if (length == .string) try self.chargeText(length.string.bytes.len);
        const n = length.toNumber();
        break :len if (std.math.isNan(n) or n <= 0) 0 else @as(usize, @intFromFloat(@min(@trunc(n), 10_000.0)));
    };
    for (0..len) |i| {
        const k = if (res == .array) try self.elementAt(res.array, i) else try self.getProperty(res, .{ .number = @floatFromInt(i) });
        if (k != .string and k != .symbol) {
            return self.throwJsError("TypeError", "Proxy ownKeys trap must return strings or symbols");
        }
        try out.items.append(self.heap.alloc(), k);
    }
    return out;
}

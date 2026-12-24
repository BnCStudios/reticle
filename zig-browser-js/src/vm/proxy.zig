//! The essential internal methods of proxies, with the invariants that ECMA-262
//! has a trap keep.

const std = @import("std");
const descriptors = @import("descriptors.zig");
const function_prototype = @import("../builtins/function_prototype.zig");
const integrity = @import("integrity.zig");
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

/// The property key `val` stands for, as a trap gets it.
fn trapKey(self: *Vm, val: Value) Error!Value {
    const key = try self.propertyKey(val);
    return if (key == .number) .{ .string = try self.valueToString(key) } else key;
}

fn broken(self: *Vm, comptime trap: []const u8, comptime what: []const u8) Error {
    return self.throwJsError("TypeError", "'" ++ trap ++ "' on proxy: " ++ what);
}

fn isReadOnlyData(p: value.Property) bool {
    return !p.configurable and !p.isAccessor() and !p.writable;
}

fn hasNo(accessor: ?Value) bool {
    return accessor == null or accessor.? == .undefined;
}

pub fn proxyGet(self: *Vm, pr: *value.JsProxy, key_val: Value, receiver: Value) Error!Value {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try self.propertyKey(key_val);
    const op = try self.proxyOperation(pr, "get");
    const trap = op.trap orelse return try self.getPropertyWithReceiver(op.target, key, receiver);
    const res = try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key), receiver });
    if (try objects.getOwnProperty(self, op.target, key)) |p| {
        if (isReadOnlyData(p) and !res.sameValue(p.val)) return broken(self, "get", "value differs from that of a read-only property");
        if (!p.configurable and p.isAccessor() and hasNo(p.getter) and res != .undefined) {
            return broken(self, "get", "an accessor without a getter must be undefined");
        }
    }
    return res;
}

pub fn proxySet(self: *Vm, pr: *value.JsProxy, key_val: Value, val: Value, receiver: Value) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try self.propertyKey(key_val);
    const op = try self.proxyOperation(pr, "set");
    const trap = op.trap orelse return try self.setPropertyChecked(op.target, key, val, receiver);
    if (!(try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key), val, receiver })).isTruthy()) return false;
    if (try objects.getOwnProperty(self, op.target, key)) |p| {
        if (isReadOnlyData(p) and !val.sameValue(p.val)) return broken(self, "set", "value differs from that of a read-only property");
        if (!p.configurable and p.isAccessor() and hasNo(p.setter)) return broken(self, "set", "the property has no setter");
    }
    return true;
}

pub fn proxyHas(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try self.propertyKey(key_val);
    const op = try self.proxyOperation(pr, "has");
    const trap = op.trap orelse return try self.hasProperty(op.target, key);
    if ((try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key) })).isTruthy()) return true;
    if (try objects.getOwnProperty(self, op.target, key)) |p| {
        if (!p.configurable) return broken(self, "has", "a property that cannot be deleted was hidden");
        if (!try integrity.isExtensible(self, op.target)) return broken(self, "has", "a property of a target that is not extensible was hidden");
    }
    return false;
}

pub fn proxyDeleteProperty(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const key = try self.propertyKey(key_val);
    const op = try self.proxyOperation(pr, "deleteProperty");
    const trap = op.trap orelse return try self.deleteProperty(op.target, key);
    if (!(try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key) })).isTruthy()) return false;
    if (try objects.getOwnProperty(self, op.target, key)) |p| {
        if (!p.configurable) return broken(self, "deleteProperty", "the property cannot be deleted");
        if (!try integrity.isExtensible(self, op.target)) return broken(self, "deleteProperty", "the target is not extensible");
    }
    return true;
}

pub fn getOwn(self: *Vm, pr: *value.JsProxy, key: Value) Error!?value.Property {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "getOwnPropertyDescriptor");
    const trap = op.trap orelse return try objects.getOwnProperty(self, op.target, key);
    const res = try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key) });
    if (!res.isObjectLike() and res != .undefined) return broken(self, "getOwnPropertyDescriptor", "result is neither an object nor undefined");
    const current = try objects.getOwnProperty(self, op.target, key);
    if (res == .undefined) {
        const p = current orelse return null;
        if (!p.configurable) return broken(self, "getOwnPropertyDescriptor", "a property that cannot be deleted was hidden");
        if (!try integrity.isExtensible(self, op.target)) return broken(self, "getOwnPropertyDescriptor", "a property of a target that is not extensible was hidden");
        return null;
    }
    const extensible = try integrity.isExtensible(self, op.target);
    const found = descriptors.complete(try descriptors.fromObject(self, res));
    if (!descriptors.isCompatible(extensible, descriptors.ofProperty(found), current)) {
        return broken(self, "getOwnPropertyDescriptor", "result does not fit the property of the target");
    }
    if (!found.configurable) {
        const p = current orelse return broken(self, "getOwnPropertyDescriptor", "the target has no such property");
        if (p.configurable) return broken(self, "getOwnPropertyDescriptor", "the property of the target can be deleted");
        if (!found.isAccessor() and !found.writable and p.writable) return broken(self, "getOwnPropertyDescriptor", "the property of the target is writable");
    }
    return found;
}

pub fn defineOwn(self: *Vm, pr: *value.JsProxy, key: Value, desc: value.PropDescriptorInput) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "defineProperty");
    const trap = op.trap orelse return try objects.defineOwnProperty(self, op.target, key, desc);
    const desc_obj = try descriptors.toObject(self, desc);
    if (!(try self.callValue(trap, op.handler, &.{ op.target, try trapKey(self, key), desc_obj })).isTruthy()) return false;
    const current = try objects.getOwnProperty(self, op.target, key);
    const extensible = try integrity.isExtensible(self, op.target);
    const fixed = desc.has_configurable and !desc.configurable;
    const p = current orelse {
        if (!extensible) return broken(self, "defineProperty", "the target is not extensible");
        if (fixed) return broken(self, "defineProperty", "the target has no such property");
        return true;
    };
    if (!descriptors.isCompatible(extensible, desc, p)) return broken(self, "defineProperty", "descriptor does not fit the property of the target");
    if (fixed and p.configurable) return broken(self, "defineProperty", "the property of the target can be deleted");
    if (!p.configurable and !p.isAccessor() and p.writable and desc.has_writable and !desc.writable) {
        return broken(self, "defineProperty", "the property of the target is writable");
    }
    return true;
}

pub fn getProto(self: *Vm, pr: *value.JsProxy) Error!?*value.JsObject {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "getPrototypeOf");
    const trap = op.trap orelse return try objects.getProto(self, op.target);
    const res = try self.callValue(trap, op.handler, &.{op.target});
    const proto = try objects.ensureProps(self, res);
    if (proto == null and res != .null_val) return broken(self, "getPrototypeOf", "result is neither an object nor null");
    if (try integrity.isExtensible(self, op.target)) return proto;
    if (try objects.getProto(self, op.target) != proto) return broken(self, "getPrototypeOf", "result differs from the prototype of a target that is not extensible");
    return proto;
}

pub fn proxySetProto(self: *Vm, pr: *value.JsProxy, proto: ?*value.JsObject) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "setPrototypeOf");
    const trap = op.trap orelse return try objects.setProto(self, op.target, proto);
    if (!(try self.callValue(trap, op.handler, &.{ op.target, if (proto) |p| p.asValue() else .null_val })).isTruthy()) return false;
    if (try integrity.isExtensible(self, op.target)) return true;
    if (try objects.getProto(self, op.target) != proto) return broken(self, "setPrototypeOf", "the target is not extensible");
    return true;
}

pub fn isExtensible(self: *Vm, pr: *value.JsProxy) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "isExtensible");
    const trap = op.trap orelse return try integrity.isExtensible(self, op.target);
    const res = (try self.callValue(trap, op.handler, &.{op.target})).isTruthy();
    if (res != try integrity.isExtensible(self, op.target)) return broken(self, "isExtensible", "result differs from the target");
    return res;
}

pub fn preventExtensions(self: *Vm, pr: *value.JsProxy) Error!bool {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "preventExtensions");
    const trap = op.trap orelse return try integrity.preventExtensions(self, op.target);
    const res = (try self.callValue(trap, op.handler, &.{op.target})).isTruthy();
    if (res and try integrity.isExtensible(self, op.target)) return broken(self, "preventExtensions", "the target is extensible");
    return res;
}

/// Property keys, each with whether it is still wanted.
const KeySet = struct {
    vm: *Vm,
    strings: std.StringHashMapUnmanaged(bool) = .empty,
    symbols: std.AutoHashMapUnmanaged(u64, bool) = .empty,

    fn deinit(self: *KeySet) void {
        self.strings.deinit(self.vm.backing);
        self.symbols.deinit(self.vm.backing);
    }

    /// Returns false when `key` is there already.
    fn add(self: *KeySet, key: Value) Error!bool {
        if (key == .symbol) return try new(try self.symbols.getOrPut(self.vm.backing, key.symbol.id));
        try self.vm.chargeText(key.string.bytes.len);
        return try new(try self.strings.getOrPut(self.vm.backing, key.string.bytes));
    }

    fn new(entry: anytype) Error!bool {
        entry.value_ptr.* = true;
        return !entry.found_existing;
    }

    /// Returns false when `key` is not there.
    fn take(self: *KeySet, key: Value) bool {
        const wanted = (if (key == .symbol) self.symbols.getPtr(key.symbol.id) else self.strings.getPtr(key.string.bytes)) orelse return false;
        defer wanted.* = false;
        return wanted.*;
    }
};

pub fn proxyOwnKeys(self: *Vm, pr: *value.JsProxy) Error!*value.JsArray {
    try enterProxy(self);
    defer self.call_depth -= 1;
    const op = try self.proxyOperation(pr, "ownKeys");
    const trap = op.trap orelse return try self.ownKeys(op.target);
    const res = try self.callValue(trap, op.handler, &.{op.target});
    if (!res.isObjectLike()) return broken(self, "ownKeys", "result is not an object");
    const out = try function_prototype.keysFromArrayLike(self, res);
    var keys = KeySet{ .vm = self };
    defer keys.deinit();
    try self.chargeElements(8 * out.items.items.len);
    for (out.items.items) |key| {
        if (!try keys.add(key)) return broken(self, "ownKeys", "result has a key twice");
    }
    const extensible = try integrity.isExtensible(self, op.target);
    const target_keys = try self.ownKeys(op.target);
    // Every key that cannot be deleted must be there, and when the target is not
    // extensible, exactly its keys. A target that is a proxy sees each question.
    var lacks_one = false;
    for (target_keys.items.items) |key| {
        const p = try objects.getOwnProperty(self, op.target, key);
        const needed = !extensible or (p != null and !p.?.configurable);
        if (needed and !keys.take(key)) lacks_one = true;
    }
    if (lacks_one) return broken(self, "ownKeys", "result lacks a key of the target");
    if (!extensible and target_keys.items.items.len != out.items.items.len) return broken(self, "ownKeys", "result has a key that the target lacks");
    return out;
}

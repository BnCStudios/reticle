//! `Object.prototype.__proto__` and the old methods for accessors.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const proto = vm.realm.object_proto;
    try install_fn.method(vm, proto, "__defineGetter__", 2, native(define(.getter)));
    try install_fn.method(vm, proto, "__defineSetter__", 2, native(define(.setter)));
    try install_fn.method(vm, proto, "__lookupGetter__", 1, native(lookup(.getter)));
    try install_fn.method(vm, proto, "__lookupSetter__", 1, native(lookup(.setter)));
    _ = try proto.defineProperty(vm.heap.alloc(), "__proto__", .{
        .has_get = true,
        .getter = .{ .native_fn = try vm.heap.newBuiltin("get __proto__", native(getProto), null, 0) },
        .has_set = true,
        .setter = .{ .native_fn = try vm.heap.newBuiltin("set __proto__", native(setProto), null, 1) },
        .has_configurable = true,
        .configurable = true,
    });
}

const Half = enum { getter, setter };

fn define(comptime half: Half) common.Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            const obj = try vm.toObject(this_val);
            const func = arg(args, 1);
            if (!func.isCallable()) return vm.throwJsError("TypeError", "Accessor is not a function");
            var desc: value.PropDescriptorInput = .{ .has_enumerable = true, .enumerable = true, .has_configurable = true, .configurable = true };
            if (half == .getter) {
                desc.has_get = true;
                desc.getter = func;
            } else {
                desc.has_set = true;
                desc.setter = func;
            }
            if (!try objects.defineOwnProperty(vm, obj, arg(args, 0), desc)) return vm.throwJsError("TypeError", "Cannot redefine property");
            return .undefined;
        }
    }.call;
}

fn lookup(comptime half: Half) common.Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
            var obj = try vm.toObject(this_val);
            const key = try vm.propertyKey(arg(args, 0));
            while (true) {
                try vm.chargeBigInt(1);
                if (try objects.getOwnProperty(vm, obj, key)) |p| {
                    return (if (half == .getter) p.getter else p.setter) orelse .undefined;
                }
                obj = (try objects.getProto(vm, obj) orelse return .undefined).asValue();
            }
        }
    }.call;
}

fn getProto(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    const proto = try objects.getProto(vm, try vm.toObject(this_val));
    return if (proto) |p| p.asValue() else .null_val;
}

fn setProto(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    if (this_val.isNullish()) return vm.throwJsError("TypeError", "Object.prototype.__proto__ called on null or undefined");
    const proto = arg(args, 0);
    if (proto != .null_val and !proto.isObjectLike() or !this_val.isObjectLike()) return .undefined;
    if (!try objects.setProto(vm, this_val, try objects.ensureProps(vm, proto))) {
        return vm.throwJsError("TypeError", "Cannot set the prototype of this object");
    }
    return .undefined;
}

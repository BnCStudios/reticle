//! Property descriptors as script writes and reads them.

const std = @import("std");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Property = value.Property;
const PropDescriptorInput = value.PropDescriptorInput;
const Value = value.Value;
const Vm = vm_mod.Vm;

fn field(vm: *Vm, obj: Value, name: []const u8) Error!?Value {
    const key = Value{ .string = try vm.heap.newString(name) };
    return if (try vm.hasProperty(obj, key)) try vm.getProperty(obj, key) else null;
}

/// ECMA-262 `ToPropertyDescriptor`.
pub fn fromObject(vm: *Vm, obj: Value) Error!PropDescriptorInput {
    if (!obj.isObjectLike()) return vm.throwJsError("TypeError", "Property description must be an object");
    var desc: PropDescriptorInput = .{};
    if (try field(vm, obj, "enumerable")) |v| {
        desc.has_enumerable = true;
        desc.enumerable = v.isTruthy();
    }
    if (try field(vm, obj, "configurable")) |v| {
        desc.has_configurable = true;
        desc.configurable = v.isTruthy();
    }
    if (try field(vm, obj, "value")) |v| {
        desc.has_value = true;
        desc.val = v;
    }
    if (try field(vm, obj, "writable")) |v| {
        desc.has_writable = true;
        desc.writable = v.isTruthy();
    }
    if (try field(vm, obj, "get")) |v| {
        desc.has_get = true;
        desc.getter = try accessor(vm, v);
    }
    if (try field(vm, obj, "set")) |v| {
        desc.has_set = true;
        desc.setter = try accessor(vm, v);
    }
    if (desc.isAccessor() and desc.isData()) {
        return vm.throwJsError("TypeError", "Invalid property descriptor. Cannot both specify accessors and a value or writable attribute");
    }
    return desc;
}

fn accessor(vm: *Vm, val: Value) Error!?Value {
    if (val == .undefined) return null;
    if (!val.isCallable()) return vm.throwJsError("TypeError", "Getter or setter must be a function");
    return val;
}

/// ECMA-262 `FromPropertyDescriptor`. Only the fields that `desc` has are defined.
pub fn toObject(vm: *Vm, desc: PropDescriptorInput) Error!Value {
    const obj = try vm.heap.newObject(vm.realm.object_proto);
    const alloc = vm.heap.alloc();
    if (desc.has_value) try obj.append(alloc, .{ .key = "value", .val = desc.val });
    if (desc.has_writable) try obj.append(alloc, .{ .key = "writable", .val = .{ .bool_val = desc.writable } });
    if (desc.has_get) try obj.append(alloc, .{ .key = "get", .val = desc.getter orelse .undefined });
    if (desc.has_set) try obj.append(alloc, .{ .key = "set", .val = desc.setter orelse .undefined });
    if (desc.has_enumerable) try obj.append(alloc, .{ .key = "enumerable", .val = .{ .bool_val = desc.enumerable } });
    if (desc.has_configurable) try obj.append(alloc, .{ .key = "configurable", .val = .{ .bool_val = desc.configurable } });
    return .{ .object = obj };
}

/// All fields of a property.
pub fn ofProperty(p: Property) PropDescriptorInput {
    var desc: PropDescriptorInput = .{
        .has_enumerable = true,
        .enumerable = p.enumerable,
        .has_configurable = true,
        .configurable = p.configurable,
    };
    if (p.isAccessor()) {
        desc.has_get = true;
        desc.getter = p.getter;
        desc.has_set = true;
        desc.setter = p.setter;
    } else {
        desc.has_value = true;
        desc.val = p.val;
        desc.has_writable = true;
        desc.writable = p.writable;
    }
    return desc;
}

/// The property that defining `desc` on an object without it makes.
pub fn complete(desc: PropDescriptorInput) Property {
    return value.mergeElement(null, "", desc).?;
}

/// ECMA-262 `IsCompatiblePropertyDescriptor`.
pub fn isCompatible(extensible: bool, desc: PropDescriptorInput, current: ?Property) bool {
    return if (current) |p| value.mergeElement(p, "", desc) != null else extensible;
}

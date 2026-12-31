//! Module namespace objects. Each export is kept as an accessor that reads the
//! variable, which is all that reading, searching and deleting need. Where script
//! sees the property itself, it is one with a value.

const std = @import("std");
const internal = @import("../value/internal.zig");
const references = @import("references.zig");
const resolving = @import("resolving.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const Module = @import("../modules.zig").Module;

const Error = vm_mod.Error;
const JsObject = value.JsObject;
const Property = value.Property;
const Value = value.Value;
const Vm = vm_mod.Vm;

const Namespace = struct {
    module: *Module,
};

const Slot = internal.Slot(Namespace, "Module");

pub inline fn is(val: Value) bool {
    return val == .object and val.object.rare != null and Slot.of(val) != null;
}

/// `GetModuleNamespace`.
pub fn namespaceOf(vm: *Vm, module: *Module) Error!*JsObject {
    if (module.namespace) |ns| return ns;
    const alloc = vm.heap.alloc();
    const names = try resolving.exportedNames(vm, module);
    defer vm.backing.free(names);
    const ns = (try Slot.create(vm, vm.realm.object_proto, .{ .module = module })).object;
    ns.proto = null;
    for (names) |name| {
        const getter = switch (try resolving.resolve(vm, module, name)) {
            .none, .ambiguous => continue,
            .namespace => |other| try vm.heap.newClosure("", readNamespace, other, 0),
            .variable => |v| getter: {
                const reference = try alloc.create(references.Reference);
                reference.* = .{ .module = v.module, .name = v.name };
                break :getter try vm.heap.newClosure("", readVariable, reference, 0);
            },
        };
        try ns.append(alloc, try .from(alloc, .{ .key = try alloc.dupe(u8, name), .getter = .{ .native_fn = getter }, .configurable = false }));
    }
    const tag: Value = .{ .string = try vm.heap.newString("Module") };
    _ = try ns.defineSymbolProperty(alloc, vm.sym_to_string_tag, .constant(tag));
    ns.extensible = false;
    module.namespace = ns;
    return ns;
}

fn readVariable(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_ptr));
    const reference: *references.Reference = @ptrCast(@alignCast(ctx.?));
    try reference.locate(vm);
    const binding = reference.binding() orelse return vm.throwUninit();
    return if (binding.is_uninit) vm.throwUninit() else binding.val;
}

fn readNamespace(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return .{ .object = try namespaceOf(@ptrCast(@alignCast(vm_ptr)), @ptrCast(@alignCast(ctx.?))) };
}

/// The export `own` as script sees it.
pub fn dataProperty(vm: *Vm, own: Property) Error!Property {
    var p = own;
    p.val = try vm.callValue(p.getter.?, .undefined, &.{});
    p.getter = null;
    return p;
}

/// `[[DefineOwnProperty]]` of a string key: only what changes nothing succeeds.
pub fn define(vm: *Vm, val: Value, key: []const u8, desc: value.PropDescriptorInput) Error!bool {
    const own = try dataProperty(vm, try vm.findOwn(val.object, key) orelse return false);
    if (desc.has_configurable and desc.configurable) return false;
    if (desc.has_enumerable and !desc.enumerable) return false;
    if (desc.isAccessor()) return false;
    if (desc.has_writable and !desc.writable) return false;
    if (!desc.has_value) return true;
    // Both zeros are different here.
    if (desc.val == .number and own.val == .number and desc.val.number == 0 and own.val.number == 0) {
        return std.math.signbit(desc.val.number) == std.math.signbit(own.val.number);
    }
    try vm.chargeBytes(Vm.comparedBytes(desc.val));
    return desc.val.sameValueZero(own.val);
}

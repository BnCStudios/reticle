//! `eval`, and the constructors that make functions from text.

const common = @import("common.zig");
const eval = @import("../vm/eval.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

pub fn install(vm: *Vm) vm_mod.Error!void {
    const eval_fn = try vm.heap.newBuiltin("eval", eval.indirect, null, 1);
    try vm.setGlobal("eval", .{ .native_fn = eval_fn });
    vm.realm.eval_fn = eval_fn;

    const function_ctor = try install_fn.constructor(vm, "Function", 1, constructor(false, false, .function_proto), vm.realm.function_proto);
    const Kind = struct { []const u8, value.NativeFnPtr, *value.JsObject, ?*value.JsObject };
    const kinds = [_]Kind{
        .{ "AsyncFunction", constructor(true, false, .async_function_proto), vm.realm.async_function_proto, null },
        .{ "GeneratorFunction", constructor(false, true, .generator_function_proto), vm.realm.generator_function_proto, vm.realm.generator_proto },
        .{ "AsyncGeneratorFunction", constructor(true, true, .async_generator_function_proto), vm.realm.async_generator_function_proto, vm.realm.async_generator_proto },
    };
    for (kinds) |kind| {
        const name, const func, const proto, const instance_proto = kind;
        const alloc = vm.heap.alloc();
        const ctor = try install_fn.hiddenConstructor(vm, name, 1, func, null, proto);
        ctor.props.?.proto = try install_fn.statics(vm, function_ctor);
        _ = try proto.defineProperty(alloc, "constructor", .readOnly(.{ .native_fn = ctor }));
        try install_fn.toStringTag(vm, proto, name);
        if (instance_proto) |instance| {
            // What the functions of this kind return inherits from this.
            _ = try proto.defineProperty(alloc, "prototype", .readOnly(.{ .object = instance }));
            _ = try instance.defineProperty(alloc, "constructor", .readOnly(.{ .object = proto }));
            try install_fn.toStringTag(vm, instance, name[0 .. name.len - "Function".len]);
        }
    }
}

fn constructor(comptime is_async: bool, comptime is_generator: bool, comptime proto: instances.Intrinsic) value.NativeFnPtr {
    return &struct {
        fn call(vm: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            return try eval.makeFunction(common.vmFromOpaque(vm), is_async, is_generator, proto, args);
        }
    }.call;
}

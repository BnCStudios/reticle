const common = @import("common.zig");
const install_fn = @import("install.zig");
const native_async = @import("../vm/native_async.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    try installGenerators(vm);
    try installAsyncGenerators(vm);
}

fn installGenerators(vm: *Vm) vm_mod.Error!void {
    // Generator.prototype
    try install_fn.method(vm, vm.realm.generator_proto, "next", 1, generatorNext);
    try install_fn.method(vm, vm.realm.generator_proto, "return", 1, generatorReturn);
    try install_fn.method(vm, vm.realm.generator_proto, "throw", 1, generatorThrow);
    try install_fn.toStringTag(vm, vm.realm.generator_proto, "Generator");
    vm.realm.generator_proto.proto = vm.realm.iterator_proto;
}

fn generatorNext(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .generator) return vm.throwJsError("TypeError", "Generator.prototype.next called on non-Generator");
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.stepGenerator(this_val.generator, .next, arg);
}

fn generatorReturn(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .generator) return vm.throwJsError("TypeError", "Generator.prototype.return called on non-Generator");
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.stepGenerator(this_val.generator, .return_val, arg);
}

fn generatorThrow(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .generator) return vm.throwJsError("TypeError", "Generator.prototype.throw called on non-Generator");
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.stepGenerator(this_val.generator, .throw_err, arg);
}

fn installAsyncGenerators(vm: *Vm) vm_mod.Error!void {
    // AsyncGenerator.prototype
    try install_fn.method(vm, vm.realm.async_generator_proto, "next", 1, asyncGenMethod(.next));
    try install_fn.method(vm, vm.realm.async_generator_proto, "return", 1, asyncGenMethod(.return_val));
    try install_fn.method(vm, vm.realm.async_generator_proto, "throw", 1, asyncGenMethod(.throw_err));
    try install_fn.toStringTag(vm, vm.realm.async_generator_proto, "AsyncGenerator");
    // %AsyncIteratorPrototype%
    const iterator_proto = try vm.heap.newObject(vm.realm.object_proto);
    try install_fn.symbolMethod(vm, iterator_proto, vm.sym_async_iterator, "[Symbol.asyncIterator]", common.returnThis);
    try install_fn.symbolMethod(vm, iterator_proto, vm.sym_async_dispose, "[Symbol.asyncDispose]", common.native(asyncDispose));
    vm.realm.async_generator_proto.proto = iterator_proto;
}

fn asyncDispose(vm: *Vm, this_val: Value, _: []const Value) vm_mod.Error!Value {
    return try native_async.start(vm, Disposing{ .iterator = this_val });
}

/// Closes an async iterator.
const Disposing = struct {
    iterator: Value,

    pub fn step(self: *Disposing, vm: *Vm, input: native_async.Input) vm_mod.Error!native_async.Output {
        switch (input) {
            .start => {
                const method = try vm.getNamed(self.iterator, "return");
                if (method.isNullish()) return .{ .returns = .undefined };
                return .{ .awaits = try vm.callValue(method, self.iterator, &.{.undefined}) };
            },
            .value => return .{ .returns = .undefined },
            .thrown => |thrown| {
                vm.thrown = thrown;
                return error.JsException;
            },
        }
    }
};

fn asyncGenMethod(comptime kind: value.AsyncGenRequestKind) value.NativeFnPtr {
    return struct {
        fn call(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_ptr);
            if (this_val != .async_generator) {
                const p = try vm.heap.newPromise();
                try vm.settlePromise(p, false, .{ .err = try vm.heap.newError("TypeError", "this is not an AsyncGenerator") });
                return .{ .promise = p };
            }
            return try vm.enqueueAsyncGenRequest(this_val.async_generator, kind, if (args.len > 0) args[0] else .undefined);
        }
    }.call;
}

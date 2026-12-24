const common = @import("common.zig");
const install_fn = @import("install.zig");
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
    try install_fn.method(vm, vm.generator_proto, "next", 1, generatorNext);
    try install_fn.method(vm, vm.generator_proto, "return", 1, generatorReturn);
    try install_fn.method(vm, vm.generator_proto, "throw", 1, generatorThrow);
    try install_fn.symbolMethod(vm, vm.generator_proto, vm.sym_iterator, "[Symbol.iterator]", generatorReturnThis);
}

fn generatorReturnThis(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return this_val;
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
    try install_fn.method(vm, vm.async_generator_proto, "next", 1, asyncGenNext);
    try install_fn.method(vm, vm.async_generator_proto, "return", 1, asyncGenReturn);
    try install_fn.method(vm, vm.async_generator_proto, "throw", 1, asyncGenThrow);
    try install_fn.symbolMethod(vm, vm.async_generator_proto, vm.sym_async_iterator, "[Symbol.asyncIterator]", asyncGenSelfIterator);
}

fn asyncGenNext(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .async_generator) {
        return vm.throwJsError("TypeError", "AsyncGenerator.prototype.next called on incompatible receiver");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.enqueueAsyncGenRequest(this_val.async_generator, .next, arg);
}

fn asyncGenReturn(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .async_generator) {
        return vm.throwJsError("TypeError", "AsyncGenerator.prototype.return called on incompatible receiver");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.enqueueAsyncGenRequest(this_val.async_generator, .return_val, arg);
}

fn asyncGenThrow(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .async_generator) {
        return vm.throwJsError("TypeError", "AsyncGenerator.prototype.throw called on incompatible receiver");
    }
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.enqueueAsyncGenRequest(this_val.async_generator, .throw_err, arg);
}

fn asyncGenSelfIterator(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return this_val;
}

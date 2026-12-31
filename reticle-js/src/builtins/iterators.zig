const arrays = @import("arrays.zig");
const budget = @import("../vm/budget.zig");
const collection_iterators = @import("collection_iterators.zig");
const common = @import("common.zig");
const function_prototype = @import("function_prototype.zig");
const install_fn = @import("install.zig");
const typed_arrays = @import("typed_arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Default [Symbol.iterator] methods on built-in iterables
    const iter_nf = try vm.heap.newBuiltin("[Symbol.iterator]", defaultSymbolIterator, null, 0);
    _ = try vm.realm.url_search_params_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));

    const proto = vm.realm.array_iterator_proto;
    try install_fn.method(vm, proto, "next", 0, arrayIterNext);
    try install_fn.toStringTag(vm, proto, "Array Iterator");
    vm.realm.iterator_proto = proto.proto.?;
    try install_fn.symbolMethod(vm, vm.realm.iterator_proto, vm.sym_iterator, "[Symbol.iterator]", common.returnThis);
    try install_fn.symbolMethod(vm, vm.realm.iterator_proto, vm.sym_dispose, "[Symbol.dispose]", common.native(dispose));
}

fn dispose(vm: *Vm, this_val: Value, _: []const Value) vm_mod.Error!Value {
    const method = try vm.getNamed(this_val, "return");
    if (!method.isNullish()) _ = try vm.callValue(method, this_val, &.{});
    return .undefined;
}

fn defaultSymbolIterator(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val == .object) return try vm.makeArrayIterator(try function_prototype.listFromArrayLike(vm, this_val));
    const arr = try vm.collectIterable(this_val);
    return try vm.makeArrayIterator(arr);
}

fn arrayIterNext(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
    const st = arrayState(this_val) orelse return vm.throwJsError("TypeError", "Receiver is not an Array Iterator");
    const found = try stepArray(vm, st);
    return try vm.makeIterResult(found orelse .undefined, found == null);
}

fn arrayState(iter: Value) ?*value.ArrayIterState {
    return if (iter == .object) iter.object.arrayIter() else null;
}

/// Whether `iter` is an iterator over an array, Map or Set and `next_fn` its own
/// `next`, so that native code can use `step`.
pub fn isNative(iter: Value, next_fn: Value) bool {
    if (next_fn != .native_fn) return false;
    if (arrayState(iter) != null) return next_fn.native_fn.func == &arrayIterNext;
    return collection_iterators.isNative(iter, next_fn);
}

/// The next value of an iterator that `isNative`, or null at its end: what its `next`
/// gives, without an object for each result.
pub fn step(vm: *Vm, iter: Value) vm_mod.Error!?Value {
    if (arrayState(iter)) |st| return try stepArray(vm, st);
    return try collection_iterators.step(vm, iter);
}

pub const isUnseen = collection_iterators.isUnseen;
pub const canSeeReturn = collection_iterators.canSeeReturn;

/// To be called when no one can use `iter` any more.
pub fn release(vm: *Vm, iter: Value) void {
    collection_iterators.release(vm, iter);
}

fn stepArray(vm: *Vm, st: *value.ArrayIterState) vm_mod.Error!?Value {
    try vm.chargeElements(budget.native_call_cost);
    const len = switch (st.source) {
        .array => |a| a.items.items.len,
        .typed_array => |ta| if (st.done) 0 else (try typed_arrays.validate(vm, .{ .typed_array = ta })).len(),
        else => if (st.done) 0 else try arrays.lengthOf(vm, st.source),
    };
    if (st.done or st.index >= len) {
        st.done = true;
        return null;
    }
    const key = Value{ .number = @floatFromInt(st.index) };
    st.index += 1;
    const elem: Value = if (st.what == .keys) .undefined else switch (st.source) {
        .array => |a| try vm.elementAt(a, st.index - 1),
        else => try vm.getProperty(st.source, key),
    };
    return switch (st.what) {
        .keys => key,
        .values => elem,
        .entries => try vm.makePair(key, elem),
    };
}

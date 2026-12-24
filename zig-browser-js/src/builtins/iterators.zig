const arrays = @import("arrays.zig");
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
    _ = try vm.string_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));
    _ = try vm.map_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));
    _ = try vm.set_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));
    _ = try vm.url_search_params_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));

    const proto = vm.array_iterator_proto;
    try install_fn.method(vm, proto, "next", 0, arrayIterNext);
    try install_fn.toStringTag(vm, proto, "Array Iterator");
    try install_fn.symbolMethod(vm, proto.proto.?, vm.sym_iterator, "[Symbol.iterator]", common.returnThis);
}

fn defaultSymbolIterator(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val == .object) return try vm.makeArrayIterator(try function_prototype.listFromArrayLike(vm, this_val));
    const arr = try vm.collectIterable(this_val);
    return try vm.makeArrayIterator(arr);
}

fn arrayIterNext(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
    const st = (if (this_val == .object) this_val.object.arrayIter() else null) orelse
        return vm.throwJsError("TypeError", "Receiver is not an Array Iterator");
    const len = switch (st.source) {
        .array => |a| a.items.items.len,
        .typed_array => |ta| if (st.done) 0 else (try typed_arrays.validate(vm, .{ .typed_array = ta })).len(),
        else => if (st.done) 0 else try arrays.lengthOf(vm, st.source),
    };
    if (st.done or st.index >= len) {
        st.done = true;
        return try vm.makeIterResult(.undefined, true);
    }
    const key = Value{ .number = @floatFromInt(st.index) };
    st.index += 1;
    const elem: Value = if (st.what == .keys) .undefined else switch (st.source) {
        .array => |a| try vm.elementAt(a, st.index - 1),
        else => try vm.getProperty(st.source, key),
    };
    return try vm.makeIterResult(switch (st.what) {
        .keys => key,
        .values => elem,
        .entries => try vm.makePair(key, elem),
    }, false);
}

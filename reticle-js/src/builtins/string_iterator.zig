//! String Iterator objects, which go from character to character.

const common = @import("common.zig");
const install_fn = @import("install.zig");
const internal = @import("../value/internal.zig");
const string = @import("string.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

const Iterator = internal.Slot(struct {
    text: Value,
    /// The next byte.
    at: usize = 0,

    pub fn trace(self: *@This(), visitor: *internal.Visitor) void {
        visitor.visit(self.text);
    }
}, "String Iterator");

pub fn install(vm: *Vm) Error!void {
    try install_fn.symbolMethod(vm, vm.realm.string_proto, vm.sym_iterator, "[Symbol.iterator]", common.native(iterator));
    const proto = vm.realm.string_iterator_proto;
    try install_fn.method(vm, proto, "next", 0, common.native(next));
    try install_fn.toStringTag(vm, proto, "String Iterator");
}

fn iterator(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try Iterator.create(vm, vm.realm.string_iterator_proto, .{ .text = .{ .string = try string.thisString(vm, this) } });
}

fn next(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const state = try Iterator.need(vm, this);
    const rest = state.text.string.bytes[state.at..];
    if (rest.len == 0) return try vm.makeIterResult(.undefined, true);
    const char = rest[0..value.string.charLen(rest)];
    state.at += char.len;
    return try vm.makeIterResult(.{ .string = try vm.heap.newString(char) }, false);
}

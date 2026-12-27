const std = @import("std");
const common = @import("common.zig");
const function_prototype = @import("function_prototype.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Symbol.prototype & Symbol constructor
    try install_fn.method(vm, vm.realm.symbol_proto, "toString", 0, common.native(symbolToString));
    try install_fn.method(vm, vm.realm.symbol_proto, "valueOf", 0, common.native(symbolValueOf));
    try install_fn.getter(vm, vm.realm.symbol_proto, "description", common.native(symbolDescription));
    try install_fn.toStringTag(vm, vm.realm.symbol_proto, "Symbol");
    const to_primitive = try vm.heap.newBuiltin("[Symbol.toPrimitive]", common.native(symbolValueOf), null, 1);
    _ = try vm.realm.symbol_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_to_primitive, .readOnly(.{ .native_fn = to_primitive }));
    const symbol_ctor = try install_fn.constructor(vm, "Symbol", 0, symbolCtor, vm.realm.symbol_proto);
    try install_fn.method(vm, symbol_ctor.props.?, "for", 1, symbolFor);
    try install_fn.method(vm, symbol_ctor.props.?, "keyFor", 1, symbolKeyFor);
    try install_fn.constant(vm, symbol_ctor.props.?, "iterator", .{ .symbol = vm.sym_iterator });
    try install_fn.constant(vm, symbol_ctor.props.?, "asyncIterator", .{ .symbol = vm.sym_async_iterator });
    for ([_][]const u8{ "asyncDispose", "dispose" }) |name| {
        const description = try std.mem.concat(vm.heap.alloc(), u8, &.{ "Symbol.", name });
        try install_fn.constant(vm, symbol_ctor.props.?, name, .{ .symbol = try vm.heap.newSymbol(description) });
    }
    try install_fn.constant(vm, symbol_ctor.props.?, "toStringTag", .{ .symbol = vm.sym_to_string_tag });
    try install_fn.constant(vm, symbol_ctor.props.?, "toPrimitive", .{ .symbol = vm.sym_to_primitive });
    try install_fn.constant(vm, symbol_ctor.props.?, "hasInstance", .{ .symbol = vm.sym_has_instance });
    const has_instance = try vm.heap.newBuiltin("[Symbol.hasInstance]", function_prototype.hasInstance, null, 1);
    _ = try vm.realm.function_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_has_instance, .constant(.{ .native_fn = has_instance }));
    try install_fn.constant(vm, symbol_ctor.props.?, "species", .{ .symbol = vm.sym_species });
    try install_fn.constant(vm, symbol_ctor.props.?, "isConcatSpreadable", .{ .symbol = vm.sym_is_concat_spreadable });
    try install_fn.constant(vm, symbol_ctor.props.?, "match", .{ .symbol = vm.sym_match });
    try install_fn.constant(vm, symbol_ctor.props.?, "matchAll", .{ .symbol = vm.sym_match_all });
    try install_fn.constant(vm, symbol_ctor.props.?, "replace", .{ .symbol = vm.sym_replace });
    try install_fn.constant(vm, symbol_ctor.props.?, "search", .{ .symbol = vm.sym_search });
    try install_fn.constant(vm, symbol_ctor.props.?, "split", .{ .symbol = vm.sym_split });
    try install_fn.constant(vm, symbol_ctor.props.?, "unscopables", .{ .symbol = vm.sym_unscopables });
}

fn symbolCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (instances.takeNewTarget(vm) != .undefined) return vm.throwJsError("TypeError", "Symbol is not a constructor");
    const desc: ?[]const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        null;
    return .{ .symbol = try vm.heap.newSymbol(desc) };
}

fn symbolFor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const key_val = if (args.len > 0) args[0] else .undefined;
    const key = (try vm.valueToString(key_val)).bytes;
    try vm.chargeSearch(vm.symbol_registry.items.len, key.len);
    for (vm.symbol_registry.items) |entry| {
        if (std.mem.eql(u8, entry.key, key)) {
            return .{ .symbol = entry.sym };
        }
    }
    const sym = try vm.heap.newSymbol(key);
    const key_copy = try vm.heap.alloc().dupe(u8, key);
    try vm.symbol_registry.append(vm.backing, .{ .key = key_copy, .sym = sym });
    return .{ .symbol = sym };
}

fn symbolKeyFor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] != .symbol) {
        return vm.throwJsError("TypeError", "Symbol.keyFor requires a symbol");
    }
    const target = args[0].symbol;
    try vm.chargeSearch(vm.symbol_registry.items.len, 0);
    for (vm.symbol_registry.items) |entry| {
        if (entry.sym.id == target.id) {
            return .{ .string = try vm.heap.newString(entry.key) };
        }
    }
    return .undefined;
}

fn thisSymbol(vm: *Vm, this: Value) vm_mod.Error!Value {
    if (this == .symbol) return this;
    if (this == .object) if (this.object.primitive()) |p| if (p == .symbol) return p;
    return vm.throwJsError("TypeError", "Receiver is not a Symbol");
}

fn symbolToString(vm: *Vm, this: Value, _: []const Value) vm_mod.Error!Value {
    const formatted = try (try thisSymbol(vm, this)).symbol.formatAlloc(vm.backing);
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

/// `valueOf` and `@@toPrimitive`.
fn symbolValueOf(vm: *Vm, this: Value, _: []const Value) vm_mod.Error!Value {
    return try thisSymbol(vm, this);
}

fn symbolDescription(vm: *Vm, this: Value, _: []const Value) vm_mod.Error!Value {
    const text = (try thisSymbol(vm, this)).symbol.description orelse return .undefined;
    return .{ .string = try vm.heap.newString(text) };
}

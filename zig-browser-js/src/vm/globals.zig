//! The global object, and the variables of scripts that are its properties:
//! those of `var`, functions, built-ins and what is assigned without a
//! declaration. `let`, `const` and classes are in `Vm.global_env`, which has to
//! be searched first.

const std = @import("std");
const budget_mod = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const lazy = @import("../builtins/lazy.zig");
const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Property = value.Property;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// A search among fewer properties costs no more than an instruction does.
const free_properties = 512;

/// Where names were found last. An entry only says where to look first.
pub const Hints = struct {
    const bits = 10;

    places: [1 << bits]u32 = @splat(0),
    /// How many properties were looked at without a hint, for tests.
    searched: usize = 0,

    /// Depends on the text alone, so that all uses of a name share a place.
    fn of(self: *Hints, name: []const u8) *u32 {
        const n = name.len;
        const text: u64 = if (n >= 4)
            @as(u64, std.mem.readInt(u32, name[0..4], .little)) << 32 | std.mem.readInt(u32, name[n - 4 ..][0..4], .little)
        else if (n > 0)
            @as(u64, name[0]) << 16 | @as(u64, name[n / 2]) << 8 | name[n - 1]
        else
            0;
        return &self.places[((text ^ n) *% 0x9E3779B97F4A7C15) >> (64 - bits)];
    }
};

/// Fill the empty global scope.
pub fn install(vm: *Vm) Error!void {
    const global = Value{ .object = vm.realm.global_object };
    try vm.realm.global_env.define(vm.heap.alloc(), bytecode.this_name, global, true);
    try vm.setGlobal("globalThis", global);
}

/// The index of `name`, or the number of properties.
fn search(items: []const Property, name: []const u8) usize {
    if (name.len == 0) return for (items, 0..) |*p, i| {
        if (p.key.len == 0) break i;
    } else items.len;
    const last = name[name.len - 1];
    for (items, 0..) |*p, i| {
        // Nearly every other name differs in one of these.
        if (p.key.len != name.len or p.key[name.len - 1] != last) continue;
        if (std.mem.eql(u8, p.key, name)) return i;
    }
    return items.len;
}

/// The own property `name` of the global object, which can be one that was not
/// made yet (`builtins/lazy.zig`). Valid until properties are added or removed.
pub fn findOwn(vm: *Vm, name: []const u8) Error!?*Property {
    const items = vm.realm.global_object.props.items;
    const hint = vm.realm.global_hints.of(name);
    var place: usize = hint.*;
    if (place >= items.len or !std.mem.eql(u8, items[place].key, name)) {
        place = search(items, name);
        vm.realm.global_hints.searched +|= place;
    }
    // The same whether the hint was right or not.
    if (items.len > free_properties or name.len > budget_mod.key_piece) try vm.chargeSearch(@min(place + 1, items.len), name.len);
    if (place == items.len) return null;
    hint.* = @intCast(place);
    return &items[place];
}

/// The value of the variable `name`, or null if there is none.
pub noinline fn get(vm: *Vm, name: []const u8) Error!?Value {
    const items = vm.realm.global_object.props.items;
    const place = vm.realm.global_hints.of(name).*;
    if (place < items.len and items.len <= free_properties and name.len <= budget_mod.key_piece) {
        const p = &items[place];
        if (p.getter == null and p.lazy == null and std.mem.eql(u8, p.key, name)) return p.val;
    }
    return try getSlowly(vm, name);
}

fn getSlowly(vm: *Vm, name: []const u8) Error!?Value {
    if (try findOwn(vm, name)) |p| {
        const made = if (p.lazy) |id| try lazy.fillProperty(vm, vm.realm.global_object, name, id) else p.*;
        return if (made.getter) |getter| try vm.callValue(getter, .{ .object = vm.realm.global_object }, &.{}) else made.val;
    }
    const proto = vm.realm.global_object.proto orelse return null;
    const p = try vm.find(proto, name) orelse return null;
    return if (p.getter) |getter| try vm.callValue(getter, .{ .object = vm.realm.global_object }, &.{}) else p.val;
}

/// Assign to the variable `name`, which code that is not strict creates.
pub noinline fn set(vm: *Vm, name: []const u8, val: Value, is_strict: bool) Error!void {
    const own = try findOwn(vm, name);
    if (own) |p| if (p.writable and !p.isAccessor()) {
        p.val = val;
        p.lazy = null;
        return;
    };
    if (own == null and is_strict) {
        const proto = vm.realm.global_object.proto;
        if (proto == null or try vm.find(proto.?, name) == null) return vm.throwNamedError("ReferenceError", "{s} is not defined", name);
    }
    const global = Value{ .object = vm.realm.global_object };
    const is_set = try vm.setPropertyChecked(global, .{ .string = try vm.heap.newString(name) }, val, global);
    if (!is_set and is_strict) return vm.throwJsError("TypeError", "Cannot assign to a read-only property");
}

pub noinline fn delete(vm: *Vm, name: []const u8) Error!bool {
    return try objects.deleteOwn(vm, .{ .object = vm.realm.global_object }, name);
}

fn isExtensible(vm: *const Vm) bool {
    const global = vm.realm.global_object;
    return global.extensible and !global.sealed and !global.frozen;
}

fn append(vm: *Vm, name: []const u8, val: Value, is_deletable: bool) Error!void {
    const alloc = vm.heap.alloc();
    // The name has to outlive the code.
    try vm.realm.global_object.append(alloc, .{ .key = try alloc.dupe(u8, name), .val = val, .configurable = is_deletable });
}

/// ECMA-262 `CanDeclareGlobalVar` and `CanDeclareGlobalFunction`: throws if `var`
/// or a function cannot declare `name`.
pub fn checkDeclarable(vm: *Vm, name: []const u8, is_function: bool) Error!void {
    const p = try findOwn(vm, name) orelse {
        return if (!isExtensible(vm)) throwNotExtensible(vm);
    };
    if (!is_function or p.configurable or (p.writable and p.enumerable and !p.isAccessor())) return;
    return vm.throwJsError("TypeError", "The global property cannot be replaced by a function");
}

fn throwNotExtensible(vm: *Vm) Error {
    return vm.throwJsError("TypeError", "The global object cannot get this variable");
}

pub fn declareVar(vm: *Vm, name: []const u8, is_deletable: bool) Error!void {
    if (try findOwn(vm, name) == null and isExtensible(vm)) try append(vm, name, .undefined, is_deletable);
}

/// ECMA-262 `CreateGlobalFunctionBinding`
pub noinline fn defineFunction(vm: *Vm, name: []const u8, func: Value, is_deletable: bool) Error!void {
    const p = try findOwn(vm, name) orelse return try append(vm, name, func, is_deletable);
    putFunction(p, func, is_deletable);
}

fn putFunction(p: *Property, func: Value, is_deletable: bool) void {
    if (p.configurable) {
        p.* = .{ .key = p.key, .val = func, .configurable = is_deletable };
    } else {
        p.val = func;
        p.lazy = null;
    }
}

/// ECMA-262 `GlobalDeclarationInstantiation`: `funcs` are the functions that
/// `functions` names, and `vars` has these names too. Either everything is declared
/// or, with an error, nothing. Unlike in the standard, new properties are in the
/// order of the source, as in Chrome.
pub noinline fn declareScript(
    vm: *Vm,
    lexical: []const []const u8,
    functions: []const []const u8,
    funcs: []const Value,
    vars: []const []const u8,
) Error!void {
    const env = vm.realm.global_env;
    try vm.chargeSearch((lexical.len +| vars.len) *| (env.bindings.items.len +| 1), 0);
    for (lexical) |name| {
        // One that `eval` or an assignment made can be deleted, and does not matter.
        const p = try findOwn(vm, name);
        if (vm.realm.global_env.findOwn(name) != null or (p != null and !p.?.configurable)) return throwDeclared(vm);
    }
    for (vars) |name| if (vm.realm.global_env.findOwn(name) != null) return throwDeclared(vm);
    for (functions) |name| try checkDeclarable(vm, name, true);

    const props = &vm.realm.global_object.props;
    const alloc = vm.heap.alloc();
    // These have to outlive the code.
    var added: std.ArrayListUnmanaged([]const u8) = .empty;
    defer added.deinit(vm.backing);
    // Where the properties are or will be. A search for every function would take
    // the square of their number.
    var places: std.StringHashMapUnmanaged(usize) = .empty;
    defer places.deinit(vm.backing);
    for (vars) |name| {
        const p = try findOwn(vm, name);
        if (p == null and !isExtensible(vm)) return throwNotExtensible(vm);
        if (functions.len > 0) try places.put(vm.backing, name, if (p) |own| own - props.items.ptr else props.items.len + added.items.len);
        if (p == null) try added.append(vm.backing, try alloc.dupe(u8, name));
    }
    try props.ensureUnusedCapacity(alloc, added.items.len);
    try env.bindings.ensureUnusedCapacity(alloc, lexical.len);

    // Nothing can fail from here on.
    for (lexical) |name| {
        env.bindings.appendAssumeCapacity(.{ .name = name, .val = .undefined, .is_uninit = true, .is_lexical = true });
        vm.noteScope(env, name);
    }
    for (added.items) |name| props.appendAssumeCapacity(.{ .key = name, .val = .undefined, .configurable = false });
    for (functions, funcs) |name, func| putFunction(&props.items[places.get(name).?], func, false);
}

pub fn throwDeclared(vm: *Vm) Error {
    return vm.throwJsError("SyntaxError", "A variable of this name has already been declared");
}

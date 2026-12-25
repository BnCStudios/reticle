//! Iterators over Map and Set, and what else their prototypes have besides the
//! methods of `collections.zig`: `size` and the tags.

const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const internal = @import("../value/internal.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Method = common.Method;
const Value = value.Value;
const Vm = vm_mod.Vm;
const native = common.native;
const number = common.number;

const What = value.ArrayIterState.What;

const State = struct {
    source: Value,
    what: What,
    /// Null at the end.
    cursor: ?value.Cursor,

    fn removals(self: *State) *value.Removals {
        return switch (self.source) {
            inline .map, .set => |collection| &collection.removals,
            else => unreachable,
        };
    }

    pub fn collected(self: *State, vm: *Vm) void {
        if (self.cursor) |*cursor| self.removals().renew(&vm.heap, cursor);
    }
};

const MapIterator = internal.Slot(State, "Map Iterator");
const SetIterator = internal.Slot(State, "Set Iterator");

pub fn install(vm: *Vm) Error!void {
    vm.map_iterator_proto = try vm.heap.newObject(vm.iterator_proto);
    vm.set_iterator_proto = try vm.heap.newObject(vm.iterator_proto);
    try install_fn.method(vm, vm.map_iterator_proto, "next", 0, native(next(MapIterator)));
    try install_fn.method(vm, vm.set_iterator_proto, "next", 0, native(next(SetIterator)));
    try install_fn.toStringTag(vm, vm.map_iterator_proto, "Map Iterator");
    try install_fn.toStringTag(vm, vm.set_iterator_proto, "Set Iterator");

    try install_fn.method(vm, vm.map_proto, "entries", 0, native(iterator(.map, .entries)));
    try install_fn.method(vm, vm.map_proto, "keys", 0, native(iterator(.map, .keys)));
    try install_fn.method(vm, vm.map_proto, "values", 0, native(iterator(.map, .values)));
    try install_fn.method(vm, vm.set_proto, "entries", 0, native(iterator(.set, .entries)));
    try install_fn.method(vm, vm.set_proto, "values", 0, native(iterator(.set, .values)));
    // These are the same functions under other names.
    const alloc = vm.heap.alloc();
    const set_values = vm.set_proto.get("values").?;
    try vm.set_proto.defineHidden(alloc, "keys", set_values);
    _ = try vm.set_proto.defineSymbolProperty(alloc, vm.sym_iterator, .hidden(set_values));
    _ = try vm.map_proto.defineSymbolProperty(alloc, vm.sym_iterator, .hidden(vm.map_proto.get("entries").?));

    try install_fn.getter(vm, vm.map_proto, "size", native(mapSize));
    try install_fn.getter(vm, vm.set_proto, "size", native(setSize));
    try install_fn.toStringTag(vm, vm.map_proto, "Map");
    try install_fn.toStringTag(vm, vm.set_proto, "Set");
}

fn mapSize(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    return number(this_val.map.entries.items.len);
}

fn setSize(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    return number(this_val.set.items.items.len);
}

fn iterator(comptime source: enum { map, set }, comptime what: What) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            switch (source) {
                .map => {
                    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
                    const made = try MapIterator.create(vm, vm.map_iterator_proto, .{ .source = this_val, .what = what, .cursor = null });
                    MapIterator.of(made).?.cursor = this_val.map.removals.open(&vm.heap, .iterator);
                    return made;
                },
                .set => {
                    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
                    const made = try SetIterator.create(vm, vm.set_iterator_proto, .{ .source = this_val, .what = what, .cursor = null });
                    SetIterator.of(made).?.cursor = this_val.set.removals.open(&vm.heap, .iterator);
                    return made;
                },
            }
        }
    }.call;
}

fn next(comptime Iterator: type) Method {
    return struct {
        fn call(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
            const found = try advance(vm, try Iterator.need(vm, this_val));
            return try vm.makeIterResult(found orelse .undefined, found == null);
        }
    }.call;
}

fn advance(vm: *Vm, state: *State) Error!?Value {
    const cursor = if (state.cursor) |*c| c else return null;
    try vm.chargeElements(budget.native_call_cost +| state.removals().behind(cursor));
    const found: ?value.MapEntry = found: switch (state.source) {
        .map => |m| {
            const i = m.removals.next(cursor, m.entries.items.len) orelse break :found null;
            break :found m.entries.items[i];
        },
        .set => |s| {
            const i = s.removals.next(cursor, s.items.items.len) orelse break :found null;
            break :found .{ .key = s.items.items[i], .val = s.items.items[i] };
        },
        else => unreachable,
    };
    const entry = found orelse {
        finish(vm, state);
        return null;
    };
    return switch (state.what) {
        .keys => entry.key,
        .values => entry.val,
        .entries => try vm.makePair(entry.key, entry.val),
    };
}

fn finish(vm: *Vm, state: *State) void {
    if (state.cursor != null) state.removals().close(&vm.heap, .iterator);
    state.cursor = null;
}

fn stateOf(iter: Value) ?*State {
    return MapIterator.of(iter) orelse SetIterator.of(iter);
}

/// Whether `iter` is an iterator of this file and `next_fn` its own `next`, so that
/// native code can use `step`.
pub fn isNative(iter: Value, next_fn: Value) bool {
    if (next_fn != .native_fn) return false;
    const func = next_fn.native_fn.func;
    if (MapIterator.of(iter) != null) return func == native(next(MapIterator));
    return SetIterator.of(iter) != null and func == native(next(SetIterator));
}

/// Whether `iter`, which `method` just returned, is one that `isNative` and that no
/// script has seen: a collection made it, and it gets its `next` without a getter.
pub fn isUnseen(vm: *Vm, method: Value, iter: Value) Error!bool {
    if (method != .native_fn) return false;
    const makes_iterators = inline for (.{
        iterator(.set, .values), iterator(.map, .entries), iterator(.set, .entries), iterator(.map, .keys), iterator(.map, .values),
    }) |known| {
        if (method.native_fn.func == native(known)) break true;
    } else false;
    if (!makes_iterators) return false;
    const next_method = try vm.findOwn(iter.object.proto.?, "next") orelse return false;
    return !next_method.isAccessor() and isNative(iter, next_method.val);
}

/// Whether script gets to see `iter`, which it has not seen so far, when it is asked
/// for its `return`.
pub fn canSeeReturn(vm: *Vm, iter: Value) Error!bool {
    var holder: ?*value.JsObject = iter.object;
    while (holder) |obj| : (holder = obj.proto) {
        try vm.chargeElements(1);
        // A proxy, or another value with properties of its own.
        if (obj.owner() != null) return true;
        if (try vm.findOwn(obj, "return") != null) return true;
    }
    return false;
}

/// The next value of an iterator that `isNative`, or null at its end.
pub fn step(vm: *Vm, iter: Value) Error!?Value {
    return try advance(vm, stateOf(iter).?);
}

/// To be called when no one can use `iter` any more, so that its collection need not
/// remember removals for it.
pub fn release(vm: *Vm, iter: Value) void {
    if (stateOf(iter)) |state| finish(vm, state);
}

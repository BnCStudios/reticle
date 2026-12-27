//! State that a built-in keeps in its objects, such as the time of a Date. With it
//! a built-in needs no kind of `Value` of its own.

const std = @import("std");
const object = @import("object.zig");
const trace_mod = @import("../heap/trace.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const JsObject = object.JsObject;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Internal = struct {
    kind: *const Kind,
    data: *anyopaque,
};

pub const Kind = struct {
    /// What messages call such an object, for example `Date`.
    name: []const u8,
    /// Shows `visitor` the state and with it everything that it leads to.
    trace: *const fn (data: *anyopaque, visitor: *Visitor) void,
    /// Called after a collection, while no script runs.
    collected: ?*const fn (data: *anyopaque, vm: *Vm) void = null,
    names: ?*const Names = null,
};

/// Properties of an object that are found when script asks for them, such as the elements of
/// a list that follows a document. Script cannot write to them, unless there is a `set`. An
/// index never becomes an ordinary property of such an object. Neither `get` nor `list` runs
/// script.
pub const Names = struct {
    get: *const fn (vm: *Vm, obj: *const JsObject, key: []const u8) vm_mod.Error!?value.Property,
    /// Appends their keys as strings, indices first.
    list: *const fn (vm: *Vm, obj: *const JsObject, out: *value.JsArray) vm_mod.Error!void,
    change: ?Change = null,

    /// For an object of which every property with a string for its key is one of these. As Web IDL
    /// has it, such an object always takes new ones.
    pub const Change = struct {
        /// Can run script, to convert the value.
        set: *const fn (vm: *Vm, obj: *JsObject, key: []const u8, val: Value) vm_mod.Error!void,
        /// Called for a key that `get` finds.
        delete: *const fn (vm: *Vm, obj: *JsObject, key: []const u8) vm_mod.Error!void,
    };
};

pub inline fn namesOf(obj: *const JsObject) ?*const Names {
    const rare = obj.rare orelse return null;
    return (rare.internal orelse return null).kind.names;
}

/// How script changes the `Names` of `val`, if it can.
pub inline fn changeOf(val: Value) ?*const Names.Change {
    if (val != .object) return null;
    const names = namesOf(val.object) orelse return null;
    return if (names.change) |*change| change else null;
}

pub const Visitor = trace_mod.Tracer;

/// A value in the state of a built-in that does not keep the value alive. It is
/// null once the value is gone. A built-in that lets script get at the value must
/// call `Vm.keepDuringJob` with it.
pub const Weak = struct {
    target: ?Value,
};

/// Objects called `name` that each hold a `T`. Values, lists, strings and other
/// memory of the heap that a `T` holds are found by their types. `T` can have
/// - `trace(*T, *Visitor) void`, to visit what is not to be seen from its type;
/// - `collected(*T, *Vm) void`, called after a collection in which a `Weak` can
///   have become null. It must not run script;
/// - `names: Names`, properties that the state leads to.
pub fn Slot(comptime T: type, comptime name: []const u8) type {
    return struct {
        const kind: Kind = .{ .name = name, .trace = trace, .collected = if (@hasDecl(T, "collected")) collected else null, .names = if (@hasDecl(T, "names")) &T.names else null };

        fn trace(data: *anyopaque, visitor: *Visitor) void {
            const state: *T = @ptrCast(@alignCast(data));
            visitor.visit(state);
            if (@hasDecl(T, "trace")) T.trace(state, visitor);
        }

        fn collected(data: *anyopaque, vm: *Vm) void {
            T.collected(@ptrCast(@alignCast(data)), vm);
        }

        pub fn create(vm: *Vm, proto: *JsObject, state: T) vm_mod.Error!Value {
            const obj = try vm.heap.newObject(proto);
            _ = try attach(vm, obj, state);
            return .{ .object = obj };
        }

        /// Gives an object that has no such state yet its own.
        pub fn attach(vm: *Vm, obj: *JsObject, state: T) vm_mod.Error!*T {
            const data = try vm.heap.alloc().create(T);
            data.* = state;
            (try obj.ensureRare(vm.heap.alloc())).internal = .{ .kind = &kind, .data = data };
            return data;
        }

        /// The state of `val`, or null when it is not such an object.
        pub fn of(val: Value) ?*T {
            if (val != .object) return null;
            const internal = (val.object.rare orelse return null).internal orelse return null;
            return if (internal.kind == &kind) @ptrCast(@alignCast(internal.data)) else null;
        }

        /// The state of `this` in a method, or a TypeError.
        pub fn need(vm: *Vm, this: Value) vm_mod.Error!*T {
            return of(this) orelse return vm.throwJsError("TypeError", "this is not a " ++ name);
        }
    };
}

test "a slot recognizes only its own objects" {
    var vm = try Vm.init(std.testing.allocator, .{});
    defer vm.deinit();
    const State = struct {
        held: Value,
    };
    const One = Slot(State, "One");
    const Two = Slot(State, "Two");
    const one = try One.create(&vm, vm.realm.object_proto, .{ .held = .{ .number = 4 } });
    try std.testing.expectEqual(4, One.of(one).?.held.number);
    try std.testing.expectEqual(null, Two.of(one));
    try std.testing.expectEqual(null, One.of(.{ .object = vm.realm.object_proto }));
    try std.testing.expectEqual(null, One.of(.undefined));
    try std.testing.expectError(error.JsException, Two.need(&vm, one));
}

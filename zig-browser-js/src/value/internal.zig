//! State that a built-in keeps in its objects, such as the time of a Date. With it
//! a built-in needs no kind of `Value` of its own.

const std = @import("std");
const object = @import("object.zig");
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
    /// Shows `visitor` every value that the state holds.
    trace: *const fn (data: *anyopaque, visitor: *Visitor) void,
};

pub const Visitor = struct {
    visitFn: *const fn (visitor: *Visitor, held: Value) void,

    pub fn visit(self: *Visitor, held: Value) void {
        self.visitFn(self, held);
    }
};

/// Objects called `name` that each hold a `T`. `T` has a function
/// `trace(*T, *Visitor) void` that visits every value in it.
pub fn Slot(comptime T: type, comptime name: []const u8) type {
    return struct {
        const kind: Kind = .{ .name = name, .trace = trace };

        fn trace(data: *anyopaque, visitor: *Visitor) void {
            T.trace(@ptrCast(@alignCast(data)), visitor);
        }

        pub fn create(vm: *Vm, proto: *JsObject, state: T) vm_mod.Error!Value {
            const obj = try vm.heap.newObject(proto);
            const data = try vm.heap.alloc().create(T);
            data.* = state;
            (try obj.ensureRare(vm.heap.alloc())).internal = .{ .kind = &kind, .data = data };
            return .{ .object = obj };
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
        pub fn trace(self: *@This(), visitor: *Visitor) void {
            visitor.visit(self.held);
        }
    };
    const One = Slot(State, "One");
    const Two = Slot(State, "Two");
    const one = try One.create(&vm, vm.object_proto, .{ .held = .{ .number = 4 } });
    try std.testing.expectEqual(4, One.of(one).?.held.number);
    try std.testing.expectEqual(null, Two.of(one));
    try std.testing.expectEqual(null, One.of(.{ .object = vm.object_proto }));
    try std.testing.expectEqual(null, One.of(.undefined));
    try std.testing.expectError(error.JsException, Two.need(&vm, one));

    const Sum = struct {
        visitor: Visitor = .{ .visitFn = add },
        total: f64 = 0,
        fn add(visitor: *Visitor, held: Value) void {
            const self: *@This() = @fieldParentPtr("visitor", visitor);
            self.total += held.number;
        }
    };
    var sum: Sum = .{};
    const internal = one.object.rare.?.internal.?;
    internal.kind.trace(internal.data, &sum.visitor);
    try std.testing.expectEqual(4, sum.total);
}

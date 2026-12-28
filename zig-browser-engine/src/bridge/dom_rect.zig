//! `DOMRectReadOnly`, `DOMRect` and `DOMRectList`.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const members_mod = @import("members.zig");
const node_lists = @import("node_lists.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members_mod.accessor;
const getter = members_mod.getter;
const method = members_mod.method;

pub const Rect = struct {
    x: f64 = 0,
    y: f64 = 0,
    width: f64 = 0,
    height: f64 = 0,
};

const List = struct {
    pub const names: js_mod.internal.Names = .{ .get = getListed, .list = listNames };

    rects: []const Value,
};

const Rects = js_mod.internal.Slot(Rect, "DOMRect");
const Lists = js_mod.internal.Slot(List, "DOMRectList");

pub fn isRect(val: Value) bool {
    return Rects.of(val) != null;
}

pub fn isList(val: Value) bool {
    return Lists.of(val) != null;
}

pub fn new(bridge: *Bridge, rect: Rect) !Value {
    return try Rects.create(&bridge.js.inner, try bridge.interfacePrototype(.DOMRect), rect);
}

pub fn newReadOnly(bridge: *Bridge, rect: Rect) !Value {
    return try Rects.create(&bridge.js.inner, try bridge.interfacePrototype(.DOMRectReadOnly), rect);
}

pub fn newList(bridge: *Bridge, rects: []const Rect) !Value {
    const vm = &bridge.js.inner;
    const proto = try bridge.interfacePrototype(.DOMRectList);
    // The list keeps what it has while the rest is made.
    const made = try vm.heap.alloc().alloc(Value, rects.len);
    @memset(made, .undefined);
    const list = try Lists.create(vm, proto, .{ .rects = made });
    const held: struct { Value } = .{list};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    for (made, rects) |*object, rect| object.* = try new(bridge, rect);
    return list;
}

pub const read_only: []const members_mod.Member = &.{
    getter("x", Side(.x).get),
    getter("y", Side(.y).get),
    getter("width", Side(.width).get),
    getter("height", Side(.height).get),
    getter("top", Side(.top).get),
    getter("right", Side(.right).get),
    getter("bottom", Side(.bottom).get),
    getter("left", Side(.left).get),
    method("toJSON", 0, toJson),
};

pub const rect_members: []const members_mod.Member = &.{
    accessor("x", Side(.x).get, Side(.x).set),
    accessor("y", Side(.y).get, Side(.y).set),
    accessor("width", Side(.width).get, Side(.width).set),
    accessor("height", Side(.height).get, Side(.height).set),
};

pub fn statics(comptime mutable: bool) []const members_mod.Member {
    return comptime &.{.{ .name = "fromRect", .call = fromRect(mutable), .is_static = true }};
}

pub const list_members: []const members_mod.Member = &.{
    getter("length", length),
    method("item", 1, item),
};

const Name = enum { x, y, width, height, top, right, bottom, left };

/// The smaller or larger of two numbers, or NaN if one of them is NaN.
fn first(a: f64, b: f64) f64 {
    return if (std.math.isNan(a) or std.math.isNan(b)) std.math.nan(f64) else @min(a, b);
}

fn last(a: f64, b: f64) f64 {
    return if (std.math.isNan(a) or std.math.isNan(b)) std.math.nan(f64) else @max(a, b);
}

fn read(rect: *const Rect, name: Name) f64 {
    return switch (name) {
        .x => rect.x,
        .y => rect.y,
        .width => rect.width,
        .height => rect.height,
        .top => first(rect.y, rect.y + rect.height),
        .right => last(rect.x, rect.x + rect.width),
        .bottom => last(rect.y, rect.y + rect.height),
        .left => first(rect.x, rect.x + rect.width),
    };
}

fn Side(comptime name: Name) type {
    return struct {
        fn get(it: *Call) !Value {
            return .{ .number = read(Rects.of(it.this).?, name) };
        }

        fn set(it: *Call) !Value {
            const to = try it.vm.toNumber(it.arg(0));
            @field(Rects.of(it.this).?, @tagName(name)) = to;
            return .undefined;
        }
    };
}

fn toJson(it: *Call) !Value {
    const vm = it.vm;
    const object = try vm.heap.newObject(vm.realm.object_proto);
    const rect = Rects.of(it.this).?;
    inline for (comptime std.enums.values(Name)) |name| {
        try object.set(vm.heap.alloc(), @tagName(name), .{ .number = read(rect, name) });
    }
    return .{ .object = object };
}

/// `new DOMRect(x, y, width, height)`.
pub fn construct(vm: *Vm, proto: *JsObject, args: []const Value) !Value {
    var numbers: [4]f64 = @splat(0);
    for (&numbers, 0..) |*n, i| {
        if (i < args.len and args[i] != .undefined) n.* = try vm.toNumber(args[i]);
    }
    return try Rects.create(vm, proto, .{ .x = numbers[0], .y = numbers[1], .width = numbers[2], .height = numbers[3] });
}

/// `DOMRect.fromRect()`, which reads the members of its argument by name.
fn fromRect(comptime mutable: bool) members_mod.Fn {
    return struct {
        fn call(it: *Call) !Value {
            const vm = it.vm;
            var rect: Rect = .{};
            switch (it.arg(0)) {
                .undefined, .null_val => {},
                .number, .bool_val, .string => return it.fail("TypeError", "The provided value is not of type 'DOMRectInit'.", .{}),
                else => |init| inline for (.{ "height", "width", "x", "y" }) |name| {
                    const given = try vm.getNamed(init, name);
                    if (given != .undefined) @field(rect, name) = try vm.toNumber(given);
                },
            }
            const proto = try it.bridge.interfacePrototype(if (mutable) .DOMRect else .DOMRectReadOnly);
            return try Rects.create(vm, proto, rect);
        }
    }.call;
}

fn length(it: *Call) !Value {
    return members_mod.number(Lists.of(it.this).?.rects.len);
}

fn item(it: *Call) !Value {
    const i = try it.index(0);
    const rects = Lists.of(it.this).?.rects;
    return if (i < rects.len) rects[i] else .null_val;
}

fn getListed(_: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    const rects = Lists.of(.{ .object = @constCast(obj) }).?.rects;
    const i = js_mod.objects.arrayIndex(key) orelse return null;
    return if (i < rects.len) node_lists.listed(key, rects[i], true) else null;
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    const rects = Lists.of(.{ .object = @constCast(obj) }).?.rects;
    try vm.chargeElements(16 * rects.len);
    try node_lists.listIndices(vm, out, rects.len);
}

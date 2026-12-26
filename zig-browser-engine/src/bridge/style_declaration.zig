//! `CSSStyleDeclaration`: the style of an element that script can change, and the computed one that
//! it can only read.

const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const computed_style = @import("../computed_style.zig");
const dom_exception = @import("dom_exception.zig");
const host_fn_mod = @import("host_fn.zig");
const inline_style = @import("inline_style.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const style_api = @import("style_api.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members.accessor;
const block = css_mod.block;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;
const number = members.number;

/// Of elements that have a style.
pub const element: []const members.Member = &.{accessor("style", style, setStyle)};

pub const declaration: []const members.Member = &.{
    accessor("cssText", cssText, setCssText),
    getter("length", length),
    getter("parentRule", parentRule),
    accessor("cssFloat", cssFloat, setCssFloat),
    method("getPropertyPriority", 1, getPropertyPriority),
    method("getPropertyValue", 1, getPropertyValue),
    method("item", 1, item),
    method("removeProperty", 1, removeProperty),
    method("setProperty", 2, setProperty),
};

const Declaration = struct {
    pub const names: internal.Names = .{ .get = getListed, .list = listNames };

    /// The object of the element, not only its number, so that it stays.
    element: *JsObject,
    of: union(enum) { computed, own: inline_style.State },
};

const Declarations = internal.Slot(Declaration, "CSSStyleDeclaration");

pub fn create(bridge: *Bridge, of: *JsObject, kind: enum { computed, own }) !*JsObject {
    return (try Declarations.create(&bridge.js.inner, try bridge.interfacePrototype(.CSSStyleDeclaration), .{
        .element = of,
        .of = if (kind == .computed) .computed else .{ .own = .{} },
    })).object;
}

pub fn isStyle(val: Value) bool {
    return Declarations.of(val) != null;
}

fn styleOf(it: *Call) !*JsObject {
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.style == null) state.style = try create(it.bridge, it.object(), .own);
    return state.style.?;
}

fn style(it: *Call) !Value {
    return .{ .object = try styleOf(it) };
}

fn setStyle(it: *Call) !Value {
    const text = try it.text(0);
    const own = Declarations.of(.{ .object = try styleOf(it) }).?;
    try inline_style.setText(it, &own.of.own, it.id, text);
    return .undefined;
}

fn nodeOf(self: *const Declaration) NodeId {
    return host_fn_mod.extractNodeId(.{ .object = self.element }).?;
}

fn receiver(it: *Call) !*Declaration {
    return Declarations.of(it.this) orelse it.illegal();
}

/// The style to change, or the error that `what` of a computed one is read-only.
fn changeable(it: *Call, comptime what: []const u8, args: anytype) !*Declaration {
    const self = try receiver(it);
    if (self.of == .own) return self;
    return it.fail("NoModificationAllowedError", "These styles are computed, and therefore " ++ what ++ "read-only.", args);
}

/// How many longhands and custom properties it has. An element out of the document has no
/// computed style.
fn count(bridge: *Bridge, self: *Declaration) !usize {
    switch (self.of) {
        .computed => return if (bridge.dom.isConnected(nodeOf(self))) css_mod.properties.longhands.len else 0,
        .own => |*state| return (try inline_style.read(bridge, state, nodeOf(self))).len,
    }
}

fn nameAt(bridge: *Bridge, self: *Declaration, i: usize) !?[]const u8 {
    if (i >= try count(bridge, self)) return null;
    return switch (self.of) {
        .computed => css_mod.properties.longhands[i],
        .own => |*state| state.items[i].name,
    };
}

/// What putting the value of a shorthand together costs, in elements of a budget.
const shorthand_cost = 256;

fn isShorthand(name: []const u8) bool {
    return if (css_mod.properties.find(name)) |property| property.longhands.len > 0 else false;
}

fn valueOf(it: *Call, self: *Declaration, name: []const u8) !Value {
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const id = nodeOf(self);
    switch (self.of) {
        .computed => {
            if (!it.dom().isConnected(id)) return it.shared("");
            const text = style_api.resolvedValue(a, it.bridge, id, name) catch |err| return it.bridge.refused(err, try it.shared(""));
            return it.string(text);
        },
        .own => |*state| {
            const items = try inline_style.read(it.bridge, state, id);
            try it.vm.chargeElements(items.len +| name.len +| if (isShorthand(name)) shorthand_cost +| 8 *| items.len else 0);
            const text = try block.get(a, items, name);
            try it.vm.chargeBytes(text.len);
            return it.string(text);
        },
    }
}

fn cssText(it: *Call) !Value {
    const self = try receiver(it);
    if (self.of == .computed) return it.shared("");
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const items = try inline_style.read(it.bridge, &self.of.own, nodeOf(self));
    try it.vm.chargeElements(inline_style.itemsCost(items));
    const text = try block.serialize(arena.allocator(), items);
    return it.string(text);
}

fn setCssText(it: *Call) !Value {
    const text = try it.text(0);
    const self = try changeable(it, "", .{});
    try inline_style.setText(it, &self.of.own, nodeOf(self), text);
    return .undefined;
}

fn length(it: *Call) !Value {
    return number(try count(it.bridge, try receiver(it)));
}

/// None of these belongs to a rule.
fn parentRule(it: *Call) !Value {
    _ = try receiver(it);
    return .null_val;
}

fn cssFloat(it: *Call) !Value {
    return valueOf(it, try receiver(it), "float");
}

fn setCssFloat(it: *Call) !Value {
    const text = try it.textOrEmpty(0);
    const self = try changeable(it, "the 'float' property is ", .{});
    try inline_style.set(it, &self.of.own, nodeOf(self), "float", text, false);
    return .undefined;
}

fn getPropertyValue(it: *Call) !Value {
    const name = try it.text(0);
    return valueOf(it, try receiver(it), name);
}

fn getPropertyPriority(it: *Call) !Value {
    const name = try it.text(0);
    const self = try receiver(it);
    if (self.of == .computed) return it.shared("");
    const items = try inline_style.read(it.bridge, &self.of.own, nodeOf(self));
    try it.vm.chargeElements(name.len +| items.len *| @as(usize, if (isShorthand(name)) 8 else 1));
    return it.shared(if (block.isImportant(items, name)) "important" else "");
}

fn item(it: *Call) !Value {
    const i = try it.index(0);
    return it.string(try nameAt(it.bridge, try receiver(it), i) orelse "");
}

fn setProperty(it: *Call) !Value {
    const name = try it.text(0);
    const text = try it.textOrEmpty(1);
    const priority = if (it.arg(2) == .undefined) "" else try it.textOrEmpty(2);
    const self = try changeable(it, "the '{s}' property is ", .{name});
    const important = std.ascii.eqlIgnoreCase(priority, "important");
    if (priority.len > 0 and !important) return .undefined;
    try inline_style.set(it, &self.of.own, nodeOf(self), name, text, important);
    return .undefined;
}

fn removeProperty(it: *Call) !Value {
    const name = try it.text(0);
    const self = try changeable(it, "the '{s}' property is ", .{name});
    // As in Chrome, only a single property says what it was.
    const old = if (isShorthand(name)) try it.shared("") else try valueOf(it, self, name);
    try inline_style.remove(it, &self.of.own, nodeOf(self), name);
    return old;
}

fn getListed(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    const i = js_mod.objects.arrayIndex(key) orelse return null;
    const self = Declarations.of(.{ .object = @constCast(obj) }).?;
    const name = nameAt(node_lists.bridgeOf(vm), self, i) catch |err| return vm.mapNativeError(err);
    return node_lists.listed(key, .{ .string = try vm.heap.newString(name orelse return null) }, true);
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    const self = Declarations.of(.{ .object = @constCast(obj) }).?;
    const len = count(node_lists.bridgeOf(vm), self) catch |err| return vm.mapNativeError(err);
    try vm.chargeElements(48 *| len);
    try node_lists.listIndices(vm, out, len);
}

/// What the accessors of one property need, which all have the same code.
pub const Named = struct {
    bridge: *Bridge,
    property: []const u8,
};

/// Gives the prototype an accessor for each property: `background-color`, `backgroundColor`, and
/// for `-webkit-` names also `webkitTransform` and `WebkitTransform`.
pub fn addProperties(self: *Bridge, proto: *JsObject) !void {
    const vm = &self.js.inner;
    const names = &css_mod.properties.names;
    if (self.style_properties.len == 0) {
        const made = try self.allocator.alloc(Named, names.len);
        for (made, names) |*named, name| named.* = .{ .bridge = self, .property = name };
        self.style_properties = made;
    }
    const alloc = vm.heap.alloc();
    try proto.props.ensureUnusedCapacity(alloc, 3 * names.len);
    for (self.style_properties) |*named| {
        const context: *Named = @constCast(named);
        const accessors: js_mod.value.PropDescriptorInput = .{
            .has_get = true,
            .getter = .{ .native_fn = try vm.heap.newBuiltin(named.property, PropertyFn(.get).call, context, 0) },
            .has_set = true,
            .setter = .{ .native_fn = try vm.heap.newBuiltin(named.property, PropertyFn(.set).call, context, 1) },
            .has_enumerable = true,
            .enumerable = true,
            .has_configurable = true,
            .configurable = true,
        };
        _ = try proto.defineProperty(alloc, named.property, accessors);
        if (std.mem.indexOfScalar(u8, named.property, '-') == null) continue;
        var buf: [64]u8 = undefined;
        const camel = computed_style.kebabToCamel(&buf, named.property);
        _ = try proto.defineProperty(alloc, camel, accessors);
        if (named.property[0] != '-') continue;
        buf[0] = std.ascii.toLower(buf[0]);
        _ = try proto.defineProperty(alloc, camel, accessors);
    }
}

fn PropertyFn(comptime kind: enum { get, set }) type {
    return struct {
        const place: members.Place = .{ .interface = .CSSStyleDeclaration, .name = "property", .kind = if (kind == .get) .get else .set };

        fn call(vm: *anyopaque, ctx: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
            const named: *const Named = @ptrCast(@alignCast(ctx.?));
            const bridge = named.bridge;
            var it: Call = .{ .vm = @ptrCast(@alignCast(vm)), .bridge = bridge, .this = this, .args = args, .place = &place };
            const generation = bridge.dom.generation;
            return members.finish(bridge, generation, if (kind == .get) get(&it, named.property) else set(&it, named.property));
        }

        fn get(it: *Call, name: []const u8) !Value {
            return valueOf(it, try receiver(it), name);
        }

        fn set(it: *Call, name: []const u8) !Value {
            const text = try it.textOrEmpty(0);
            const self = try receiver(it);
            switch (self.of) {
                .own => |*state| try inline_style.set(it, state, nodeOf(self), name, text, false),
                .computed => {
                    const message = try std.fmt.allocPrint(it.bridge.allocator, "Failed to set a named property '{s}' on 'CSSStyleDeclaration': These styles are computed, and therefore the '{s}' property is read-only.", .{ name, name });
                    defer it.bridge.allocator.free(message);
                    return dom_exception.throw(it.bridge, "NoModificationAllowedError", message);
                },
            }
            return .undefined;
        }
    };
}

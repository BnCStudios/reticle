//! `classList`, a `DOMTokenList` over the `class` attribute.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const owners = @import("owners.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members.accessor;
const boolean = members.boolean;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;
const number = members.number;

const spaces = " \t\n\r\x0c";

/// Of elements.
pub const element: []const members.Member = &.{accessor("classList", classList, setClassList)};

pub const token_list: []const members.Member = &.{
    getter("length", length),
    accessor("value", value, setValue),
    method("add", 0, add),
    method("contains", 1, contains),
    method("item", 1, item),
    method("remove", 0, remove),
    method("replace", 2, replace),
    method("supports", 1, supports),
    method("toggle", 1, toggle),
    method("toString", 0, value),
};

const TokenList = struct {
    pub const names: internal.Names = .{ .get = getListed, .list = listNames };

    element: *JsObject,
};

const Lists = internal.Slot(TokenList, "DOMTokenList");

/// The classes of an element, each once. They lie in the attribute, which must not change meanwhile.
const Tokens = struct {
    all: std.ArrayList([]const u8) = .empty,

    fn read(bridge: *Bridge, id: NodeId) !Tokens {
        var self: Tokens = .{};
        errdefer self.deinit(bridge);
        const text = bridge.dom.getAttribute(id, "class") orelse "";
        const vm = &bridge.js.inner;
        try vm.chargeText(text.len);
        var it = std.mem.tokenizeAny(u8, text, spaces);
        while (it.next()) |token| {
            try vm.chargeSearch(self.all.items.len, token.len);
            if (self.find(token) == null) try self.all.append(bridge.allocator, token);
        }
        return self;
    }

    fn deinit(self: *Tokens, bridge: *Bridge) void {
        self.all.deinit(bridge.allocator);
    }

    fn find(self: *const Tokens, token: []const u8) ?usize {
        for (self.all.items, 0..) |own, i| if (std.mem.eql(u8, own, token)) return i;
        return null;
    }

    fn write(self: *const Tokens, it: *Call, id: NodeId) !void {
        const now = it.dom().getAttribute(id, "class");
        if (now == null and self.all.items.len == 0) return;
        const joined = try std.mem.join(it.bridge.allocator, " ", self.all.items);
        defer it.bridge.allocator.free(joined);
        if (now) |same| if (std.mem.eql(u8, same, joined)) return;
        try store(it, id, joined);
    }
};

fn store(it: *Call, id: NodeId, text: []const u8) !void {
    try it.vm.chargeBytes(text.len);
    try it.dom().setAttribute(id, "class", text);
}

fn classList(it: *Call) !Value {
    const state = try node_state.stateOf(it.bridge, it.object());
    if (state.class_list == null) {
        state.class_list = (try Lists.create(it.vm, try it.bridge.interfacePrototype(.DOMTokenList), .{ .element = it.object() })).object;
    }
    return .{ .object = state.class_list.? };
}

fn setClassList(it: *Call) !Value {
    const text = try it.text(0);
    try store(it, it.id, text);
    return .undefined;
}

pub fn nodeOf(val: Value) ?NodeId {
    return host_fn_mod.extractNodeId(.{ .object = (Lists.of(val) orelse return null).element });
}

pub fn isList(val: Value) bool {
    return Lists.of(val) != null;
}

fn elementOf(it: *Call) !NodeId {
    const list = Lists.of(it.this) orelse return it.illegal();
    return host_fn_mod.extractNodeId(.{ .object = list.element }).?;
}

fn checkToken(it: *Call, token: []const u8) !void {
    if (token.len == 0) return it.fail("SyntaxError", "The token provided must not be empty.", .{});
    if (std.mem.indexOfAny(u8, token, spaces) != null) {
        return it.fail("InvalidCharacterError", "The token provided ('{s}') contains HTML space characters, which are not valid in tokens.", .{token});
    }
}

/// The arguments as tokens. The caller frees the list.
fn given(it: *Call) ![]const []const u8 {
    try it.vm.chargeElements(4 * it.args.len);
    const tokens = try it.bridge.allocator.alloc([]const u8, it.args.len);
    errdefer it.bridge.allocator.free(tokens);
    for (tokens, 0..) |*token, i| token.* = try it.text(i);
    for (tokens) |token| try checkToken(it, token);
    return tokens;
}

fn add(it: *Call) !Value {
    const new = try given(it);
    defer it.bridge.allocator.free(new);
    const id = try elementOf(it);
    var tokens = try Tokens.read(it.bridge, id);
    defer tokens.deinit(it.bridge);
    for (new) |token| {
        try it.vm.chargeSearch(tokens.all.items.len, token.len);
        if (tokens.find(token) == null) try tokens.all.append(it.bridge.allocator, token);
    }
    try tokens.write(it, id);
    return .undefined;
}

fn remove(it: *Call) !Value {
    const old = try given(it);
    defer it.bridge.allocator.free(old);
    const id = try elementOf(it);
    var tokens = try Tokens.read(it.bridge, id);
    defer tokens.deinit(it.bridge);
    for (old) |token| {
        try it.vm.chargeSearch(tokens.all.items.len, token.len);
        if (tokens.find(token)) |i| _ = tokens.all.orderedRemove(i);
    }
    try tokens.write(it, id);
    return .undefined;
}

fn toggle(it: *Call) !Value {
    const token = try it.text(0);
    const force: ?bool = if (it.args.len > 1 and it.args[1] != .undefined) it.args[1].isTruthy() else null;
    try checkToken(it, token);
    const id = try elementOf(it);
    var tokens = try Tokens.read(it.bridge, id);
    defer tokens.deinit(it.bridge);
    const place = tokens.find(token);
    const wanted = force orelse (place == null);
    if (wanted == (place != null)) return boolean(wanted);
    if (place) |i| _ = tokens.all.orderedRemove(i) else try tokens.all.append(it.bridge.allocator, token);
    try tokens.write(it, id);
    return boolean(wanted);
}

fn replace(it: *Call) !Value {
    const old = try it.text(0);
    const new = try it.text(1);
    for ([_][]const u8{ old, new }) |token| if (token.len == 0) try checkToken(it, token);
    for ([_][]const u8{ old, new }) |token| try checkToken(it, token);
    const id = try elementOf(it);
    var tokens = try Tokens.read(it.bridge, id);
    defer tokens.deinit(it.bridge);
    const place = tokens.find(old) orelse return boolean(false);
    if (tokens.find(new)) |other| {
        // The first of both places is the one that stays.
        tokens.all.items[@min(place, other)] = new;
        if (place != other) _ = tokens.all.orderedRemove(@max(place, other));
    } else tokens.all.items[place] = new;
    try tokens.write(it, id);
    return boolean(true);
}

fn contains(it: *Call) !Value {
    const token = try it.text(0);
    const id = try elementOf(it);
    return boolean(it.dom().classListContains(id, token));
}

fn supports(it: *Call) !Value {
    if (Lists.of(it.this) == null) return it.illegal();
    return it.fail("TypeError", "DOMTokenList has no supported tokens.", .{});
}

fn length(it: *Call) !Value {
    var tokens = try Tokens.read(it.bridge, try elementOf(it));
    defer tokens.deinit(it.bridge);
    return number(tokens.all.items.len);
}

fn item(it: *Call) !Value {
    const i = try it.index(0);
    var tokens = try Tokens.read(it.bridge, try elementOf(it));
    defer tokens.deinit(it.bridge);
    return if (i < tokens.all.items.len) try it.string(tokens.all.items[i]) else .null_val;
}

fn value(it: *Call) !Value {
    return try it.string(it.dom().getAttribute(try elementOf(it), "class") orelse "");
}

fn setValue(it: *Call) !Value {
    const text = try it.text(0);
    try store(it, try elementOf(it), text);
    return .undefined;
}

fn tokensOf(vm: *Vm, obj: *const JsObject) !Tokens {
    const bridge = owners.bridgeOf(vm, obj);
    const list = Lists.of(.{ .object = @constCast(obj) }).?;
    return Tokens.read(bridge, host_fn_mod.extractNodeId(.{ .object = list.element }).?) catch |err| return vm.mapNativeError(err);
}

fn getListed(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    const i = js_mod.objects.arrayIndex(key) orelse return null;
    var tokens = try tokensOf(vm, obj);
    defer tokens.deinit(owners.bridgeOf(vm, obj));
    if (i >= tokens.all.items.len) return null;
    return node_lists.listed(key, .{ .string = try vm.heap.newString(tokens.all.items[i]) }, true);
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    var tokens = try tokensOf(vm, obj);
    defer tokens.deinit(owners.bridgeOf(vm, obj));
    try node_lists.listIndices(vm, out, tokens.all.items.len);
}

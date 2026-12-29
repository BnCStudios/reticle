//! `DOMTokenList`: the `class`, `rel` or `sandbox` attribute as a list of words.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const node_state = @import("node_state.zig");
const owners = @import("owners.zig");
const sandbox_mod = @import("sandbox.zig");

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
pub const element: []const members.Member = &.{accessor("classList", Shown(.class).get, Shown(.class).set)};

/// Of links.
pub const with_rel: []const members.Member = &.{accessor("relList", Shown(.rel).get, Shown(.rel).set)};

/// Of `iframe`.
pub const with_sandbox: []const members.Member = &.{accessor("sandbox", Shown(.sandbox).get, Shown(.sandbox).set)};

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
    attribute: Attribute,
};

const Attribute = enum { class, rel, sandbox };

/// An attribute of an element.
const Place = struct {
    id: NodeId,
    attribute: Attribute,

    fn of(list: *const TokenList) Place {
        return .{ .id = host_fn_mod.extractNodeId(.{ .object = list.element }).?, .attribute = list.attribute };
    }

    fn ofThis(it: *Call) !Place {
        return of(Lists.of(it.this) orelse return it.illegal());
    }

    fn text(self: Place, bridge: *Bridge) ?[]const u8 {
        return bridge.dom.getAttribute(self.id, @tagName(self.attribute));
    }

    fn store(self: Place, it: *Call, new: []const u8) !void {
        try it.vm.chargeBytes(new.len);
        try it.dom().setAttribute(self.id, @tagName(self.attribute), new);
    }
};

const Lists = internal.Slot(TokenList, "DOMTokenList");

/// The words of an attribute, each once. They lie in it, so it must not change meanwhile.
const Tokens = struct {
    all: std.ArrayList([]const u8) = .empty,

    fn read(bridge: *Bridge, place: Place) !Tokens {
        var self: Tokens = .{};
        errdefer self.deinit(bridge);
        const text = place.text(bridge) orelse "";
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

    fn write(self: *const Tokens, it: *Call, place: Place) !void {
        const now = place.text(it.bridge);
        if (now == null and self.all.items.len == 0) return;
        const joined = try std.mem.join(it.bridge.allocator, " ", self.all.items);
        defer it.bridge.allocator.free(joined);
        // Only an observer can tell that it was set again.
        if (now) |same| if (std.mem.eql(u8, same, joined) and it.dom().nodes.observers.items.len == 0) return;
        try place.store(it, joined);
    }
};

fn Shown(comptime attribute: Attribute) type {
    return struct {
        fn get(it: *Call) anyerror!Value {
            const lists = &(try node_state.stateOf(it.bridge, it.object())).token_lists;
            const kept = &lists[@intFromBool(attribute != .class)];
            if (kept.* == null) {
                kept.* = (try Lists.create(it.vm, try it.bridge.interfacePrototype(.DOMTokenList), .{ .element = it.object(), .attribute = attribute })).object;
            }
            return .{ .object = kept.*.? };
        }

        fn set(it: *Call) anyerror!Value {
            const text = try it.text(0);
            try (Place{ .id = it.id, .attribute = attribute }).store(it, text);
            return .undefined;
        }
    };
}

pub fn nodeOf(val: Value) ?NodeId {
    return host_fn_mod.extractNodeId(.{ .object = (Lists.of(val) orelse return null).element });
}

pub fn isList(val: Value) bool {
    return Lists.of(val) != null;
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
    const place = try Place.ofThis(it);
    var tokens = try Tokens.read(it.bridge, place);
    defer tokens.deinit(it.bridge);
    for (new) |token| {
        try it.vm.chargeSearch(tokens.all.items.len, token.len);
        if (tokens.find(token) == null) try tokens.all.append(it.bridge.allocator, token);
    }
    try tokens.write(it, place);
    return .undefined;
}

fn remove(it: *Call) !Value {
    const old = try given(it);
    defer it.bridge.allocator.free(old);
    const place = try Place.ofThis(it);
    var tokens = try Tokens.read(it.bridge, place);
    defer tokens.deinit(it.bridge);
    for (old) |token| {
        try it.vm.chargeSearch(tokens.all.items.len, token.len);
        if (tokens.find(token)) |i| _ = tokens.all.orderedRemove(i);
    }
    try tokens.write(it, place);
    return .undefined;
}

fn toggle(it: *Call) !Value {
    const token = try it.text(0);
    const force: ?bool = if (it.args.len > 1 and it.args[1] != .undefined) it.args[1].isTruthy() else null;
    try checkToken(it, token);
    const place = try Place.ofThis(it);
    var tokens = try Tokens.read(it.bridge, place);
    defer tokens.deinit(it.bridge);
    const known = tokens.find(token);
    const wanted = force orelse (known == null);
    if (wanted == (known != null)) return boolean(wanted);
    if (known) |i| _ = tokens.all.orderedRemove(i) else try tokens.all.append(it.bridge.allocator, token);
    try tokens.write(it, place);
    return boolean(wanted);
}

fn replace(it: *Call) !Value {
    const old = try it.text(0);
    const new = try it.text(1);
    for ([_][]const u8{ old, new }) |token| if (token.len == 0) try checkToken(it, token);
    for ([_][]const u8{ old, new }) |token| try checkToken(it, token);
    const place = try Place.ofThis(it);
    var tokens = try Tokens.read(it.bridge, place);
    defer tokens.deinit(it.bridge);
    const first = tokens.find(old) orelse return boolean(false);
    if (tokens.find(new)) |other| {
        // The first of both places is the one that stays.
        tokens.all.items[@min(first, other)] = new;
        if (first != other) _ = tokens.all.orderedRemove(@max(first, other));
    } else tokens.all.items[first] = new;
    try tokens.write(it, place);
    return boolean(true);
}

fn contains(it: *Call) !Value {
    const token = try it.text(0);
    const place = try Place.ofThis(it);
    const all = place.text(it.bridge) orelse "";
    try it.vm.chargeScan(all.len);
    var words = std.mem.tokenizeAny(u8, all, spaces);
    while (words.next()) |word| if (std.mem.eql(u8, word, token)) return boolean(true);
    return boolean(false);
}

fn supports(it: *Call) !Value {
    const place = try Place.ofThis(it);
    if (place.attribute == .class) return it.fail("TypeError", "DOMTokenList has no supported tokens.", .{});
    const token = try it.text(0);
    const is_link = std.mem.eql(u8, it.dom().get(place.id).?.tag, "link");
    const known: []const []const u8 = if (place.attribute == .sandbox) &sandbox_mod.words else if (is_link) &link_types else &.{ "noopener", "noreferrer", "opener" };
    return boolean(for (known) |word| {
        if (std.ascii.eqlIgnoreCase(word, token)) break true;
    } else false);
}

/// Those that the engine does something for. A page brings its own code for others.
const link_types = [_][]const u8{ "alternate", "prefetch", "preload", "stylesheet" };

fn length(it: *Call) !Value {
    var tokens = try Tokens.read(it.bridge, try Place.ofThis(it));
    defer tokens.deinit(it.bridge);
    return number(tokens.all.items.len);
}

fn item(it: *Call) !Value {
    const i = try it.index(0);
    var tokens = try Tokens.read(it.bridge, try Place.ofThis(it));
    defer tokens.deinit(it.bridge);
    return if (i < tokens.all.items.len) try it.string(tokens.all.items[i]) else .null_val;
}

fn value(it: *Call) !Value {
    return try it.string((try Place.ofThis(it)).text(it.bridge) orelse "");
}

fn setValue(it: *Call) !Value {
    const text = try it.text(0);
    try (try Place.ofThis(it)).store(it, text);
    return .undefined;
}

fn tokensOf(vm: *Vm, obj: *const JsObject) !Tokens {
    const bridge = owners.bridgeOf(vm, obj);
    const list = Lists.of(.{ .object = @constCast(obj) }).?;
    return Tokens.read(bridge, .of(list)) catch |err| return vm.mapNativeError(err);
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

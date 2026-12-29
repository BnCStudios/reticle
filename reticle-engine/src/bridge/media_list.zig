//! `MediaList`: for which media a style sheet, a `@media` rule or an import counts.

const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const css_rules = @import("css_rules.zig");
const inline_style = @import("inline_style.zig");
const members = @import("members.zig");
const node_lists = @import("node_lists.zig");
const owners = @import("owners.zig");
const style_sheets = @import("style_sheets.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members.accessor;
const eql = std.mem.eql;
const getter = members.getter;
const internal = js_mod.internal;
const method = members.method;

pub const list: []const members.Member = &.{
    accessor("mediaText", mediaText, setMediaText),
    getter("length", length),
    method("appendMedium", 1, appendMedium),
    method("deleteMedium", 1, deleteMedium),
    method("item", 1, item),
    method("toString", 0, mediaText),
};

/// Whose media they are.
pub const Of = union(enum) {
    sheet: *style_sheets.Sheet,
    rule: *css_rules.Rule,
};

const State = struct {
    pub const names: internal.Names = .{ .get = getListed, .list = listNames };

    of: Of,
};

const Lists = internal.Slot(State, "MediaList");

pub fn create(bridge: *Bridge, of: Of) !*JsObject {
    return (try Lists.create(&bridge.js.inner, try bridge.interfacePrototype(.MediaList), .{ .of = of })).object;
}

pub fn nodeOf(val: Value) ?NodeId {
    return switch ((Lists.of(val) orelse return null).of) {
        .sheet => |sheet| style_sheets.ownerIn(sheet),
        .rule => |rule| css_rules.ownerIn(rule),
    };
}

pub fn isList(val: Value) bool {
    return Lists.of(val) != null;
}

/// Reads `text` into the sheet.
pub fn read(bridge: *Bridge, sheet: *style_sheets.Sheet, text: []const u8) !void {
    const vm = &bridge.js.inner;
    try vm.chargeElements(inline_style.parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
    defer arena.deinit();
    try keep(bridge, sheet, text, try css_mod.rules.mediaList(arena.allocator(), text));
}

fn keep(bridge: *Bridge, sheet: *style_sheets.Sheet, text: []const u8, queries: []const []const u8) !void {
    const alloc = bridge.js.inner.heap.alloc();
    const own_text = try alloc.dupe(u8, text);
    sheet.media = try css_rules.copyTexts(alloc, queries);
    sheet.media_text = own_text;
}

/// The queries as they are now.
fn queriesOf(bridge: *Bridge, of: Of) ![]const []const u8 {
    switch (of) {
        .rule => |rule| return rule.head.list,
        .sheet => |sheet| {
            if (style_sheets.elementOf(bridge, sheet)) |id| {
                const text = bridge.dom.sheetMedia(id);
                if (!eql(u8, text, sheet.media_text)) try read(bridge, sheet, text);
            }
            return sheet.media;
        },
    }
}

fn change(it: *Call, of: Of, queries: []const []const u8) !void {
    const bridge = it.bridge;
    try it.vm.chargeElements(16 *| queries.len);
    switch (of) {
        .rule => |rule| {
            const own = try css_rules.copyTexts(it.vm.heap.alloc(), queries);
            try css_rules.beginChange(bridge);
            rule.head.list = own;
            css_rules.noteChange(bridge, rule);
        },
        .sheet => |sheet| {
            var arena: std.heap.ArenaAllocator = .init(bridge.allocator);
            defer arena.deinit();
            const text = try std.mem.join(arena.allocator(), ", ", queries);
            try it.vm.chargeBytes(text.len);
            if (style_sheets.elementOf(bridge, sheet)) |id| try it.dom().setSheetMedia(id, text);
            try keep(bridge, sheet, text, queries);
            if (sheet.owner == null) style_sheets.noteChange(bridge, sheet);
        },
    }
}

pub fn setText(it: *Call, of: Of, text: []const u8) !void {
    try it.vm.chargeElements(inline_style.parseCost(text));
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    try change(it, of, try css_mod.rules.mediaList(arena.allocator(), text));
}

/// The media of `val` as text if it is a list of them.
pub fn textOf(bridge: *Bridge, val: Value) !?[]const u8 {
    const state = Lists.of(val) orelse return null;
    const vm = &bridge.js.inner;
    const queries = try queriesOf(bridge, state.of);
    try vm.chargeElements(2 *| queries.len);
    return try std.mem.join(vm.heap.alloc(), ", ", queries);
}

fn receiver(it: *Call) Of {
    return Lists.of(it.this).?.of;
}

fn mediaText(it: *Call) !Value {
    return it.string((try textOf(it.bridge, it.this)).?);
}

fn setMediaText(it: *Call) !Value {
    const text = try it.textOrEmpty(0);
    try setText(it, receiver(it), text);
    return .undefined;
}

fn length(it: *Call) !Value {
    return members.number((try queriesOf(it.bridge, receiver(it))).len);
}

fn item(it: *Call) !Value {
    const i = try it.index(0);
    const queries = try queriesOf(it.bridge, receiver(it));
    return if (i < queries.len) it.string(queries[i]) else .null_val;
}

/// The one query that `text` is.
fn oneQuery(it: *Call, a: std.mem.Allocator, text: []const u8) !?[]const u8 {
    try it.vm.chargeElements(inline_style.parseCost(text));
    const queries = try css_mod.rules.mediaList(a, text);
    return if (queries.len == 1) queries[0] else null;
}

fn appendMedium(it: *Call) !Value {
    const text = try it.text(0);
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const query = try oneQuery(it, a, text) orelse return .undefined;
    const old = try queriesOf(it.bridge, receiver(it));
    try it.vm.chargeElements(16 *| old.len);
    for (old) |known| if (eql(u8, known, query)) return .undefined;
    try change(it, receiver(it), try std.mem.concat(a, []const u8, &.{ old, &.{query} }));
    return .undefined;
}

fn deleteMedium(it: *Call) !Value {
    const text = try it.text(0);
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const query = try oneQuery(it, a, text) orelse "";
    const old = try queriesOf(it.bridge, receiver(it));
    try it.vm.chargeElements(16 *| old.len);
    var left: std.ArrayListUnmanaged([]const u8) = .empty;
    for (old) |known| if (!eql(u8, known, query)) try left.append(a, known);
    if (left.items.len == old.len) return it.fail("NotFoundError", "Failed to delete '{s}'.", .{text});
    try change(it, receiver(it), left.items);
    return .undefined;
}

fn getListed(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    const i = js_mod.objects.arrayIndex(key) orelse return null;
    const state = Lists.of(.{ .object = @constCast(obj) }).?;
    const queries = queriesOf(owners.bridgeOf(vm, obj), state.of) catch |err| return vm.mapNativeError(err);
    return if (i < queries.len) node_lists.listed(key, .{ .string = try vm.heap.newString(queries[i]) }, true) else null;
}

fn listNames(vm: *Vm, obj: *const JsObject, out: *js_mod.value.JsArray) js_mod.Error!void {
    const state = Lists.of(.{ .object = @constCast(obj) }).?;
    const queries = queriesOf(owners.bridgeOf(vm, obj), state.of) catch |err| return vm.mapNativeError(err);
    try vm.chargeElements(48 *| queries.len);
    try node_lists.listIndices(vm, out, queries.len);
}

//! `document.fonts`. The host gives the engine its fonts before the page runs, so none is ever
//! awaited, and script cannot make one.

const std = @import("std");
const css_mod = @import("css");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const members_mod = @import("members.zig");
const plain_target = @import("plain_target.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const Value = js_mod.Value;
const boolean = members_mod.boolean;
const getter = members_mod.getter;
const method = members_mod.method;

pub const members: []const members_mod.Member = &.{
    getter("ready", ready),
    getter("status", status),
    getter("size", size),
    method("check", 1, check),
    method("load", 1, load),
    method("add", 1, needsFace),
    method("delete", 1, needsFace),
    method("has", 1, needsFace),
    method("clear", 0, clear),
    method("forEach", 1, forEach),
    method("entries", 0, iterator),
    method("keys", 0, iterator),
    method("values", 0, iterator),
};

pub fn ofDocument(it: *Call) !Value {
    const table = &it.bridge.interfaces;
    if (table.fonts == null) table.fonts = (try plain_target.PlainTarget.create(it.vm, try it.bridge.interfacePrototype(.FontFaceSet), .{})).object;
    return .{ .object = table.fonts.? };
}

/// The promise waits until the document is complete.
pub fn noteReadyState(self: *Bridge) !void {
    const table = &self.interfaces;
    if (!std.mem.eql(u8, self.main().ready_state, "complete")) return;
    if (table.fonts_ready) |promise| try self.js.inner.resolvePromise(promise, .{ .object = table.fonts.? });
}

fn ready(it: *Call) !Value {
    const table = &it.bridge.interfaces;
    if (table.fonts_ready == null) {
        table.fonts_ready = try it.vm.heap.newPromise();
        try noteReadyState(it.bridge);
    }
    return .{ .promise = table.fonts_ready.? };
}

fn status(it: *Call) !Value {
    return try it.shared("loaded");
}

fn size(_: *Call) !Value {
    return members_mod.number(0);
}

const system_fonts = std.StaticStringMap(void).initComptime(.{ .{"caption"}, .{"icon"}, .{"menu"}, .{"message-box"}, .{"small-caption"}, .{"status-bar"} });

/// Throws unless the argument can be the value of the property `font`.
fn needFont(it: *Call) !void {
    const text = try it.text(0);
    const allocator = it.bridge.allocator;
    if (system_fonts.has(std.mem.trim(u8, text, " "))) return;
    const parts = try css_mod.values.expandShorthand(allocator, "font", text) orelse &.{};
    defer allocator.free(parts);
    // A size and a family that the text does not have were filled in.
    var given: usize = 0;
    for (parts) |found| {
        const is_needed = std.mem.eql(u8, found.property, "font-size") or std.mem.eql(u8, found.property, "font-family");
        if (is_needed and std.mem.indexOf(u8, text, found.value) != null) given += 1;
    }
    if (given != 2) return it.fail("SyntaxError", "Could not resolve '{s}' as a font.", .{text});
}

fn check(it: *Call) !Value {
    try needFont(it);
    return boolean(true);
}

fn load(it: *Call) !Value {
    const vm = it.vm;
    const promise = try vm.heap.newPromise();
    if (needFont(it)) |_| {
        try vm.resolvePromise(promise, .{ .array = try vm.heap.newArray() });
    } else |err| {
        if (err != error.JsException) return err;
        const thrown = vm.thrown orelse return err;
        vm.thrown = null;
        try vm.settlePromise(promise, false, thrown);
    }
    return .{ .promise = promise };
}

fn needsFace(it: *Call) !Value {
    return it.wrongType(0, "FontFace");
}

fn clear(_: *Call) !Value {
    return .undefined;
}

fn forEach(it: *Call) !Value {
    if (!it.arg(0).isCallable()) return it.wrongType(0, "Function");
    return .undefined;
}

fn iterator(it: *Call) !Value {
    const values = it.vm.realm.array_proto.getOwnProp("values").?.val;
    return try it.vm.callValue(values, .{ .array = try it.vm.heap.newArray() }, &.{});
}

//! What `Text`, `Comment` and `ProcessingInstruction` nodes hold. Offsets count UTF-16 units.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const members = @import("members.zig");

const Call = members.Call;
const Value = js_mod.Value;
const accessor = members.accessor;
const getter = members.getter;
const method = members.method;
const none = dom_runtime_mod.none;
const number = members.number;
const text_units = dom_runtime_mod.text_units;

pub const character_data: []const members.Member = &.{
    accessor("data", data, setData),
    getter("length", length),
    method("appendData", 1, appendData),
    method("deleteData", 2, deleteData),
    method("insertData", 2, insertData),
    method("replaceData", 3, replaceData),
    method("substringData", 2, substringData),
};

pub const text: []const members.Member = &.{
    getter("wholeText", wholeText),
    method("splitText", 1, splitText),
};

pub const processing_instruction: []const members.Member = &.{
    getter("target", target),
};

fn target(it: *Call) !Value {
    return try it.string(it.node().tag);
}

fn data(it: *Call) !Value {
    const own = it.node().text;
    try it.vm.chargeBytes(own.len);
    return try it.string(own);
}

fn setData(it: *Call) !Value {
    try write(it, try it.textOrEmpty(0));
    return .undefined;
}

fn write(it: *Call, new: []const u8) !void {
    try it.vm.chargeBytes(new.len);
    try it.dom().setTextContent(it.id, new);
}

/// `Node.nodeValue`, which every node has.
pub fn nodeValue(it: *Call) !Value {
    return if (it.node().isCharacterData()) try data(it) else .null_val;
}

pub fn setNodeValue(it: *Call) !Value {
    const new = try it.nullableText(0);
    if (it.node().isCharacterData()) try write(it, new);
    return .undefined;
}

fn units(it: *Call) !usize {
    const own = it.node().text;
    try it.vm.chargeScan(own.len);
    return text_units.utf16Length(own);
}

fn length(it: *Call) !Value {
    return number(try units(it));
}

/// The bytes from the offset in argument 0 on, as many units as argument 1 says.
fn range(it: *Call) !struct { usize, usize } {
    const offset = try it.index(0);
    const count = try it.index(1);
    const own = it.node().text;
    const len = try units(it);
    if (offset > len) return it.fail("IndexSizeError", "The offset {d} is greater than the node's length ({d}).", .{ offset, len });
    return .{ text_units.byteOffset(own, offset), text_units.byteOffset(own, offset + @min(count, len - offset)) };
}

fn splice(it: *Call, from: usize, to: usize, new: []const u8) !Value {
    const own = it.node().text;
    const joined = try std.mem.concat(it.bridge.allocator, u8, &.{ own[0..from], new, own[to..] });
    defer it.bridge.allocator.free(joined);
    try write(it, joined);
    return .undefined;
}

fn appendData(it: *Call) !Value {
    const new = try it.text(0);
    const end = it.node().text.len;
    return try splice(it, end, end, new);
}

fn deleteData(it: *Call) !Value {
    const from, const to = try range(it);
    return try splice(it, from, to, "");
}

fn insertData(it: *Call) !Value {
    const offset = try it.index(0);
    const new = try it.text(1);
    const len = try units(it);
    if (offset > len) return it.fail("IndexSizeError", "The offset {d} is greater than the node's length ({d}).", .{ offset, len });
    const at = text_units.byteOffset(it.node().text, offset);
    return try splice(it, at, at, new);
}

fn replaceData(it: *Call) !Value {
    const new = try it.text(2);
    const from, const to = try range(it);
    return try splice(it, from, to, new);
}

fn substringData(it: *Call) !Value {
    const from, const to = try range(it);
    try it.vm.chargeBytes(to - from);
    return try it.string(it.node().text[from..to]);
}

fn wholeText(it: *Call) !Value {
    const doc = it.dom();
    var first = it.id;
    while (doc.get(doc.get(first).?.prev_sibling)) |before| {
        if (before.kind != .text) break;
        first = doc.get(first).?.prev_sibling;
    }
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(it.bridge.allocator);
    var cur = first;
    while (doc.get(cur)) |n| : (cur = n.next_sibling) {
        if (n.kind != .text) break;
        try it.vm.chargeElements(1);
        try it.vm.chargeBytes(n.text.len);
        try out.appendSlice(it.bridge.allocator, n.text);
    }
    return try it.string(out.items);
}

fn splitText(it: *Call) !Value {
    const offset = try it.index(0);
    const doc = it.dom();
    if (offset > try units(it)) return it.fail("IndexSizeError", "The offset {d} is larger than the Text node's length.", .{offset});
    const at = text_units.byteOffset(it.node().text, offset);
    const rest_text = it.node().text[at..];
    const rest = if (it.node().is_cdata) try doc.createCdataSection(rest_text) else try doc.createTextNode(rest_text);
    const before = it.node();
    if (before.parent != none) try doc.insertBefore(before.parent, rest, before.next_sibling);
    const kept = try it.bridge.allocator.dupe(u8, it.node().text[0..at]);
    defer it.bridge.allocator.free(kept);
    try doc.setTextContent(it.id, kept);
    return try it.wrap(rest);
}

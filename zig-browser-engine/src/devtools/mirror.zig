//! How a client sees a value: `Runtime.RemoteObject`, as V8 describes it. Only `by_value` runs script,
//! that of getters.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const host_fn = @import("../bridge/host_fn.zig");
const by_value = @import("by_value.zig");

const Writer = devtools_mod.json_rpc.JsonWriter;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const objects = js_mod.objects;

pub const Mode = enum { handle, by_value };

/// A chain of prototypes is not followed further than this.
const max_prototypes = 1000;

/// Nothing of the page is collected before this returns, so nothing else has to hold `val`.
pub fn write(engine: *BrowserEngine, w: *Writer, val: Value, mode: Mode) !void {
    const vm = &engine.state.js.inner;
    vm.blind += 1;
    defer vm.blind -= 1;

    switch (val) {
        .undefined => return w.raw("{\"type\":\"undefined\"}"),
        .null_val => return w.raw("{\"type\":\"object\",\"subtype\":\"null\",\"value\":null}"),
        .bool_val => |b| return w.raw(if (b) "{\"type\":\"boolean\",\"value\":true}" else "{\"type\":\"boolean\",\"value\":false}"),
        .number => |n| return writeNumber(w, n),
        .string => |s| {
            try w.raw("{\"type\":\"string\",\"value\":");
            try w.string(s.bytes);
            return w.byte('}');
        },
        .bigint => {
            const digits = try val.formatAlloc(w.allocator);
            defer w.allocator.free(digits);
            return w.buf.print(w.allocator, "{{\"type\":\"bigint\",\"unserializableValue\":\"{s}n\",\"description\":\"{s}n\"}}", .{ digits, digits });
        },
        else => {},
    }

    try w.raw("{\"type\":\"");
    try w.raw(if (val == .symbol) "symbol" else if (val.isCallable()) "function" else "object");
    try w.byte('"');
    if (mode == .by_value) {
        try w.raw(",\"value\":");
        try by_value.write(vm, w, val);
        return w.byte('}');
    }
    if (subtypeOf(val)) |subtype| {
        try w.raw(",\"subtype\":\"");
        try w.raw(subtype);
        try w.byte('"');
    }
    const class = try className(vm, val);
    if (val != .symbol) {
        try w.raw(",\"className\":");
        try w.string(class);
    }
    try w.raw(",\"description\":");
    try writeDescription(vm, engine, w, val, class);
    try w.buf.print(w.allocator, ",\"objectId\":\"obj-{d}\"}}", .{try engine.state.devtools.registerRemoteObject(val)});
}

fn writeNumber(w: *Writer, n: f64) !void {
    const text = try js_mod.value.formatNumberAlloc(w.allocator, n);
    defer w.allocator.free(text);
    if (n == 0 and std.math.signbit(n)) return w.raw("{\"type\":\"number\",\"unserializableValue\":\"-0\",\"description\":\"-0\"}");
    if (!std.math.isFinite(n)) return w.buf.print(w.allocator, "{{\"type\":\"number\",\"unserializableValue\":\"{s}\",\"description\":\"{s}\"}}", .{ text, text });
    return w.buf.print(w.allocator, "{{\"type\":\"number\",\"value\":{s},\"description\":\"{s}\"}}", .{ text, text });
}

fn subtypeOf(val: Value) ?[]const u8 {
    return switch (val) {
        .array => "array",
        .regexp => "regexp",
        .map => "map",
        .set => "set",
        .weak_map => "weakmap",
        .weak_set => "weakset",
        .promise => "promise",
        .proxy => "proxy",
        .generator, .async_generator => "generator",
        .typed_array => "typedarray",
        .array_buffer => "arraybuffer",
        .data_view => "dataview",
        .err => "error",
        .object => |obj| if (host_fn.extractNodeId(val) != null) "node" else if (slotName(obj)) |name| for ([_][2][]const u8{
            .{ "Date", "date" },
            .{ "Map Iterator", "iterator" },
            .{ "Set Iterator", "iterator" },
        }) |known| {
            if (std.mem.eql(u8, name, known[0])) break known[1];
        } else null else null,
        else => null,
    };
}

fn slotName(obj: *const js_mod.value.JsObject) ?[]const u8 {
    const internal = (obj.rare orelse return null).internal orelse return null;
    return internal.kind.name;
}

/// The name of the class whose prototype `val` has, found without running script.
fn className(vm: *Vm, val: Value) ![]const u8 {
    if (val == .proxy) return "Proxy";
    if (val.isCallable()) return "Function";
    var proto = objects.protoOf(vm, val);
    for (0..max_prototypes) |_| {
        const holder = proto orelse break;
        if (try objects.ownProperty(vm, .{ .object = holder }, "constructor")) |found| {
            if (try functionName(vm, found.val)) |name| if (name.len > 0) return name;
        }
        proto = objects.protoOf(vm, .{ .object = holder });
    }
    return "Object";
}

fn functionName(vm: *Vm, val: Value) !?[]const u8 {
    const own: []const u8, const is_moved = switch (val) {
        .function => |f| .{ f.name, f.fields_in_props },
        .native_fn => |nf| .{ nf.name, nf.fields_in_props },
        else => return null,
    };
    if (!is_moved) return own;
    const found = try objects.ownProperty(vm, val, "name") orelse return own;
    return if (found.val == .string) found.val.string.bytes else own;
}

fn writeDescription(vm: *Vm, engine: *BrowserEngine, w: *Writer, val: Value, class: []const u8) !void {
    const allocator = w.allocator;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(allocator);
    switch (val) {
        .array => |a| try text.print(allocator, "{s}({d})", .{ class, a.items.items.len }),
        .typed_array => |ta| try text.print(allocator, "{s}({d})", .{ class, ta.len() }),
        .array_buffer => |buffer| try text.print(allocator, "{s}({d})", .{ class, buffer.bytes.len }),
        .map => |map| try text.print(allocator, "{s}({d})", .{ class, map.entries.count() }),
        .set => |set| try text.print(allocator, "{s}({d})", .{ class, set.items.count() }),
        .regexp, .symbol => {
            const own = try val.formatAlloc(allocator);
            defer allocator.free(own);
            try text.appendSlice(allocator, own);
        },
        .err => |e| {
            const message = try errorMessage(vm, e);
            try text.appendSlice(allocator, e.name);
            if (message.len > 0) try text.print(allocator, ": {s}", .{message});
        },
        .function => |f| {
            const source = vm.chunks.items[f.chunk_index].source;
            if (source.len > 0) try text.appendSlice(allocator, source) else try text.print(allocator, "function {s}() {{ [native code] }}", .{f.name});
        },
        .native_fn => |nf| try text.print(allocator, "function {s}() {{ [native code] }}", .{nf.name}),
        else => if (host_fn.extractNodeId(val)) |id| try describeNode(engine, allocator, &text, id, class) else try text.appendSlice(allocator, class),
    }
    try w.string(text.items);
}

fn errorMessage(vm: *Vm, e: *js_mod.value.JsError) ![]const u8 {
    if (e.props == null) return e.message;
    const found = try objects.ownProperty(vm, .{ .err = e }, "message") orelse return "";
    return if (found.val == .string) found.val.string.bytes else "";
}

/// `div#main.wide`, as in the panels of Chrome.
fn describeNode(engine: *BrowserEngine, allocator: std.mem.Allocator, text: *std.ArrayList(u8), id: u32, class: []const u8) !void {
    const doc = &engine.state.dom;
    const node = doc.get(id) orelse return text.appendSlice(allocator, class);
    switch (node.kind) {
        .text => return text.appendSlice(allocator, "#text"),
        .comment => return text.appendSlice(allocator, "#comment"),
        .processing_instruction => return text.appendSlice(allocator, node.tag),
        .document => return text.appendSlice(allocator, if (node.is_shadow_root or node.is_document_fragment) "#document-fragment" else "#document"),
        .doctype => return text.print(allocator, "<!DOCTYPE {s}>", .{node.tag}),
        .element => {},
    }
    try text.appendSlice(allocator, node.tag);
    if (doc.getAttribute(id, "id")) |name| if (name.len > 0) try text.print(allocator, "#{s}", .{name});
    var classes = std.mem.tokenizeAny(u8, doc.getAttribute(id, "class") orelse "", " \t\n\r\x0c");
    while (classes.next()) |name| try text.print(allocator, ".{s}", .{name});
}

//! `Runtime.getProperties`: what a client sees when it opens an object. No getter runs.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const mirror = @import("mirror.zig");
const Request = @import("request.zig").Request;
const runtime = @import("runtime.zig");

const Writer = devtools_mod.json_rpc.JsonWriter;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const objects = js_mod.objects;

const max_prototypes = 1000;

pub fn getProperties(it: Request) ![]u8 {
    const id = it.string("objectId") orelse return it.invalid("objectId: a string is required");
    const val = switch (it.engine.state.devtools.findRemoteObject(id)) {
        .value => |val| val,
        .missing => |why| return it.refuse(why),
    };
    const vm = &it.engine.state.js.inner;
    vm.resetInstructionCount();
    // Keys of a proxy come from script.
    vm.blind += 1;
    defer vm.blind -= 1;

    var w: Writer = .init(it.allocator);
    defer w.deinit();
    writeAll(it, &w, val) catch |err| return runtime.refusal(it, err);
    return devtools_mod.json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

fn writeAll(it: Request, w: *Writer, val: Value) !void {
    const vm = &it.engine.state.js.inner;
    const only_own = it.boolean("ownProperties") orelse false;
    const only_accessors = it.boolean("accessorPropertiesOnly") orelse false;

    var arena: std.heap.ArenaAllocator = .init(it.allocator);
    defer arena.deinit();
    var seen: std.StringHashMapUnmanaged(void) = .empty;

    try w.raw("{\"result\":[");
    var is_first = true;
    var holder: ?Value = val;
    for (0..max_prototypes) |distance| {
        const from = holder orelse break;
        const keys = try vm.ownKeys(from);
        for (keys.items.items) |key| {
            const name = if (key == .string) key.string.bytes else try key.formatAlloc(arena.allocator());
            if (!only_own and key == .string and (try seen.getOrPut(arena.allocator(), name)).found_existing) continue;
            const own = try objects.getOwnProperty(vm, from, key) orelse continue;
            if (only_accessors and own.getter == null and own.setter == null) continue;
            if (!is_first) try w.byte(',');
            is_first = false;
            try writeOne(it.engine, w, key, name, own, distance == 0);
        }
        if (only_own) break;
        holder = if (try objects.getProto(vm, from)) |proto| .{ .object = proto } else null;
    }
    try w.byte(']');
    if (!only_accessors) if (try objects.getProto(vm, val)) |proto| {
        try w.raw(",\"internalProperties\":[{\"name\":\"[[Prototype]]\",\"value\":");
        try mirror.write(it.engine, w, .{ .object = proto }, .handle);
        try w.raw("}]");
    };
    try w.byte('}');
}

fn writeOne(engine: *BrowserEngine, w: *Writer, key: Value, name: []const u8, own: Property, is_own: bool) !void {
    try w.raw("{\"name\":");
    try w.string(name);
    if (own.getter != null or own.setter != null) {
        inline for (.{ .{ ",\"get\":", own.getter }, .{ ",\"set\":", own.setter } }) |part| {
            try w.raw(part[0]);
            try mirror.write(engine, w, part[1] orelse .undefined, .handle);
        }
    } else {
        try w.raw(",\"value\":");
        try mirror.write(engine, w, own.val, .handle);
        try w.raw(if (own.writable) ",\"writable\":true" else ",\"writable\":false");
    }
    try w.buf.print(w.allocator, ",\"configurable\":{},\"enumerable\":{},\"isOwn\":{}", .{ own.configurable, own.enumerable, is_own });
    if (key == .symbol) {
        try w.raw(",\"symbol\":");
        try mirror.write(engine, w, key, .handle);
    }
    try w.byte('}');
}

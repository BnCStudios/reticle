//! The bodies of requests and responses, where script cannot get at them.

const std = @import("std");
const js_mod = @import("js");
const abort_mod = @import("abort.zig");
const host_mod = @import("host.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const makeDomException = abort_mod.makeDomException;
const vmFromOpaque = host_mod.vmFromOpaque;

const Owner = enum { request, response };

pub const Body = struct {
    of: Owner,
    /// A string, or an ArrayBuffer when the bytes are not text. Script never gets it.
    bytes: Value,
    is_null: bool = false,
    disturbed: bool = false,
    response_status: u16 = 0,
};

const Slot = js_mod.Slot(Body, "Body");

pub const create = Slot.create;

pub fn response(vm: *Vm, val: Value) !*Body {
    const body = try Slot.need(vm, val);
    if (body.of != .response) return vm.throwJsError("TypeError", "Illegal invocation");
    return body;
}

/// The body of `val` if it is a Request or a Response, whichever `owner` tells.
pub fn of(val: Value, owner: Owner) ?Value {
    const body = Slot.of(val) orelse return null;
    return if (body.of == owner) body.bytes else null;
}

pub fn makeBody(vm: *Vm, bytes: []const u8) !Value {
    if (std.unicode.utf8ValidateSlice(bytes)) return .{ .string = try vm.heap.newString(bytes) };
    return try newBuffer(vm, bytes);
}

/// A body of its own from `val`, which can go on changing.
pub fn extractBody(vm: *Vm, val: Value) !Value {
    const bytes = bufferBytes(val) orelse return .{ .string = try vm.toUsvString(val) };
    return try newBuffer(vm, bytes);
}

/// The bytes that `val` holds or shows, if it is a buffer or a view of one.
pub fn bufferBytes(val: Value) ?[]const u8 {
    return switch (val) {
        .array_buffer => |buffer| buffer.bytes,
        .typed_array => |array| array.byteSlice(),
        .data_view => |view| view.slice(),
        else => null,
    };
}

/// An ArrayBuffer with a copy of `bytes`.
pub fn newBuffer(vm: *Vm, bytes: []const u8) !Value {
    try vm.chargeBytes(bytes.len);
    const buffer = try vm.heap.newArrayBuffer(bytes.len);
    @memcpy(buffer.bytes, bytes);
    return .{ .array_buffer = buffer };
}

pub fn bodyBytes(vm: *Vm, val: Value) ![]const u8 {
    return if (val == .array_buffer) val.array_buffer.bytes else (try vm.toUsvString(val)).bytes;
}

pub fn bodyText(vm: *Vm, val: Value) !Value {
    return .{ .string = if (val == .array_buffer) try vm.decodeUtf8(val.array_buffer.bytes) else try vm.toUsvString(val) };
}

const Reading = enum { text, json, array_buffer, bytes };

/// The method of an `owner` that reads its body, once.
pub fn reader(comptime owner: Owner, comptime what: Reading) js_mod.NativeFnPtr {
    return &struct {
        fn call(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            const p = try vm.heap.newPromise();
            const state = Slot.of(this_val) orelse return try reject(vm, p, "Illegal invocation");
            if (state.of != owner) return try reject(vm, p, "Illegal invocation");
            if (state.disturbed) return try reject(vm, p, "Body has already been consumed");
            state.disturbed = !state.is_null;
            if (owner == .request) try this_val.object.set(vm.heap.alloc(), "bodyUsed", .{ .bool_val = true });
            const body = state.bytes;
            switch (what) {
                .text => try vm.resolvePromise(p, try bodyText(vm, body)),
                .json => try resolveWithJson(vm, p, try bodyText(vm, body)),
                .array_buffer => try vm.resolvePromise(p, try newBuffer(vm, try bodyBytes(vm, body))),
                .bytes => {
                    const buffer = try newBuffer(vm, try bodyBytes(vm, body));
                    try vm.resolvePromise(p, .{ .typed_array = try vm.heap.newTypedArray(.uint8, buffer.array_buffer, 0, buffer.array_buffer.bytes.len) });
                },
            }
            return .{ .promise = p };
        }
    }.call;
}

fn reject(vm: *Vm, p: *js_mod.value.JsPromise, message: []const u8) !Value {
    try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", message));
    return .{ .promise = p };
}

/// Settles `p` as `JSON.parse` does with `text`.
fn resolveWithJson(vm: *Vm, p: *js_mod.value.JsPromise, text: Value) !void {
    const parsed = js_mod.json.parseText(vm, text.string) catch |err| {
        if (err != error.JsException) return err;
        const reason = vm.thrown orelse try makeDomException(vm, "SyntaxError", "Invalid JSON");
        vm.thrown = null;
        return try vm.settlePromise(p, false, reason);
    };
    try vm.resolvePromise(p, parsed);
}

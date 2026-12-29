//! `crypto`, with random numbers from the host only: without `EngineOptions.entropy` there are none,
//! and script hears of it. There is no `crypto.subtle`.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const members = @import("members.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Value = js_mod.Value;
const getter = members.getter;
const method = members.method;

/// What one call fills at most, by the standard.
const max_bytes = 65536;

const window: []const members.Member = &.{
    getter("crypto", ofWindow),
    getter("isSecureContext", isSecureContext),
    getter("crossOriginIsolated", crossOriginIsolated),
};

pub const crypto: []const members.Member = &.{method("getRandomValues", 1, getRandomValues)};

/// Only where the page came in a way that nobody could change.
pub const secure: []const members.Member = &.{method("randomUUID", 0, randomUuid)};

pub fn install(self: *Bridge) !void {
    try members.add(self, self.window_obj.?, .Window, window);
}

/// HTML, "secure contexts". A file of the computer counts as one in Chrome.
pub fn isSecure(self: *const Bridge) bool {
    return self.current_origin.isPotentiallyTrustworthy() or std.ascii.startsWithIgnoreCase(self.current_url.*, "file:");
}

fn isSecureContext(it: *Call) !Value {
    return members.boolean(isSecure(it.bridge));
}

/// No page is alone in its process, whatever its headers ask for.
fn crossOriginIsolated(_: *Call) !Value {
    return members.boolean(false);
}

fn ofWindow(it: *Call) !Value {
    const table = &it.bridge.interfaces;
    if (table.crypto == null) table.crypto = try it.vm.heap.newObject(try it.bridge.interfacePrototype(.Crypto));
    return .{ .object = table.crypto.? };
}

fn getRandomValues(it: *Call) !Value {
    const given = it.arg(0);
    // That is what a view of a buffer without its memory shows.
    var nothing: [0]u8 = .{};
    const bytes: []u8 = switch (given) {
        .typed_array => |array| switch (array.kind) {
            .float16 => return wrongKind(it, "Float16"),
            .float32 => return wrongKind(it, "Float32"),
            .float64 => return wrongKind(it, "Float64"),
            else => array.bytes() orelse &nothing,
        },
        .data_view => return wrongKind(it, "DataView"),
        else => return it.wrongType(0, "ArrayBufferView"),
    };
    if (bytes.len > max_bytes) {
        return it.fail("QuotaExceededError", "The ArrayBufferView's byte length ({d}) exceeds the number of bytes of entropy available via this API ({d}).", .{ bytes.len, max_bytes });
    }
    try fill(it, bytes);
    return given;
}

fn wrongKind(it: *Call, kind: []const u8) anyerror {
    return it.fail("TypeMismatchError", "The provided ArrayBufferView is of type '{s}', which is not an integer array type.", .{kind});
}

fn fill(it: *Call, bytes: []u8) !void {
    try it.vm.chargeBytes(8 *| bytes.len);
    const source = it.vm.limits.entropy orelse return it.fail("OperationError", "There is no source of random numbers.", .{});
    source.fill(source.ctx, bytes) catch return it.fail("OperationError", "The source of random numbers failed.", .{});
}

/// RFC 9562, version 4.
fn randomUuid(it: *Call) !Value {
    var bytes: [16]u8 = undefined;
    try fill(it, &bytes);
    bytes[6] = bytes[6] & 0x0f | 0x40;
    bytes[8] = bytes[8] & 0x3f | 0x80;
    const hex = std.fmt.bytesToHex(bytes, .lower);
    var text: [36]u8 = undefined;
    return it.string(std.fmt.bufPrint(&text, "{s}-{s}-{s}-{s}-{s}", .{ hex[0..8], hex[8..12], hex[12..16], hex[16..20], hex[20..] }) catch unreachable);
}

//! What a window has beside its document: the APIs that need the host, and `atob` and `btoa`.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const data_url = @import("../engine/data_url.zig");
const dom_exception = @import("dom_exception.zig");
const fetch_mod = @import("../fetch.zig");
const storage_bindings_mod = @import("../storage_bindings.zig");
const streaming_mod = @import("../streaming.zig");
const failures_mod = @import("failures.zig");
const host_fn_mod = @import("host_fn.zig");

const Bridge = bridge_mod.Bridge;
const Value = js_mod.Value;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const isEngineFailure = failures_mod.isEngineFailure;

pub fn install(self: *Bridge) !void {
    try host_fn_mod.defineHostFn(&self.js.inner, "atob", self, atob);
    try host_fn_mod.defineHostFn(&self.js.inner, "btoa", self, btoa);

    if (self.fetch_host) |*fh| {
        fh.report_exception_ctx = self;
        fh.report_exception_fn = bridgeReportExceptionCb;
        fh.failures = .{ .ctx = self, .note_fn = bridgeNoteFailureCb };
        try fetch_mod.installApis(fh);
    }

    if (self.isRefusedGuest()) self.storage_host = null;
    if (self.storage_host) |*sh| {
        sh.failures = .{ .ctx = self, .note_fn = bridgeNoteFailureCb };
        try storage_bindings_mod.installApis(sh);
    }

    if (self.streaming_host) |*sth| {
        sth.report_exception_ctx = self;
        sth.report_exception_fn = bridgeReportExceptionCb;
        sth.failures = .{ .ctx = self, .note_fn = bridgeNoteFailureCb };
        try streaming_mod.installApis(sth);
    }
}

/// Each character of the result is a byte.
fn atob(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const vm = &bridge.js.inner;
    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute 'atob' on 'Window': 1 argument required, but only 0 present.");
    const given = try vm.valueToString(args[0]);
    try vm.chargeBytes(2 * given.bytes.len);
    const bytes = try data_url.fromBase64(bridge.allocator, given.bytes) orelse
        return dom_exception.throw(bridge, "InvalidCharacterError", "Failed to execute 'atob' on 'Window': The string to be decoded is not correctly encoded.");
    defer bridge.allocator.free(bytes);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(bridge.allocator);
    try out.ensureTotalCapacity(bridge.allocator, 2 * bytes.len);
    for (bytes) |byte| {
        if (byte < 0x80) out.appendAssumeCapacity(byte) else out.appendSliceAssumeCapacity(&.{ 0xC0 | byte >> 6, 0x80 | (byte & 0x3F) });
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

fn btoa(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const vm = &bridge.js.inner;
    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute 'btoa' on 'Window': 1 argument required, but only 0 present.");
    const given = (try vm.valueToString(args[0])).bytes;
    try vm.chargeBytes(2 * given.len);
    const bytes = try bridge.allocator.alloc(u8, given.len);
    defer bridge.allocator.free(bytes);
    var len: usize = 0;
    var i: usize = 0;
    while (i < given.len) : (len += 1) {
        const lead = given[i];
        // Two bytes that start with these are what is up to U+00FF.
        if (lead >= 0x80 and lead != 0xC2 and lead != 0xC3) return dom_exception.throw(bridge, "InvalidCharacterError", "Failed to execute 'btoa' on 'Window': The string to be encoded contains characters outside of the Latin1 range.");
        bytes[len] = if (lead < 0x80) lead else (lead & 3) << 6 | (given[i + 1] & 0x3F);
        i += if (lead < 0x80) 1 else 2;
    }
    const encoder = std.base64.standard.Encoder;
    const out = try bridge.allocator.alloc(u8, encoder.calcSize(len));
    defer bridge.allocator.free(out);
    return .{ .string = try vm.heap.newString(encoder.encode(out, bytes[0..len])) };
}

fn bridgeReportExceptionCb(ctx: ?*anyopaque, err: anyerror) anyerror!void {
    return bridgeFromCtx(ctx).reportException(err);
}

fn bridgeNoteFailureCb(ctx: ?*anyopaque, err: anyerror) void {
    if (isEngineFailure(err)) bridgeFromCtx(ctx).markDispatch(err);
}

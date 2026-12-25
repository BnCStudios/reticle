const std = @import("std");
const js_mod = @import("js");
const storage_mod = @import("storage");
const devtools_mod = @import("../devtools.zig");
const guard = @import("../guard.zig");
const security_mod = @import("../security.zig");
const timers_mod = @import("../timers.zig");
const state_mod = @import("state.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StreamListener = state_mod.StreamListener;
const StreamingState = state_mod.StreamingState;
const max_stream_listeners = state_mod.max_stream_listeners;

pub const StreamingHost = struct {
    allocator: std.mem.Allocator,
    js: *js_mod.Engine,
    state: *StreamingState,
    current_origin: *storage_mod.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    timers: *timers_mod.TimerQueue,
    devtools: *devtools_mod.DevToolsBridge,
    csp: *?storage_mod.policy.CspList,
    report_exception_ctx: ?*anyopaque = null,
    report_exception_fn: ?*const fn (?*anyopaque, anyerror) anyerror!void = null,
    failures: guard.FailureSink = .{},

    pub fn init(
        allocator: std.mem.Allocator,
        js: *js_mod.Engine,
        state: *StreamingState,
        current_origin: *storage_mod.Origin,
        current_url: *[]u8,
        epoch_s: *i64,
        timers: *timers_mod.TimerQueue,
        devtools: *devtools_mod.DevToolsBridge,
        csp: *?storage_mod.policy.CspList,
    ) StreamingHost {
        return .{
            .allocator = allocator,
            .js = js,
            .state = state,
            .current_origin = current_origin,
            .current_url = current_url,
            .epoch_s = epoch_s,
            .timers = timers,
            .devtools = devtools,
            .csp = csp,
        };
    }

    /// Whether `connect-src` lets the page connect to `raw_url`.
    pub fn mayConnect(self: *StreamingHost, raw_url: []const u8) !bool {
        const csp = if (self.csp.*) |*c| c else return true;
        const url = try security_mod.resolveUrlAlloc(self.allocator, self.current_url.*, raw_url);
        defer self.allocator.free(url);
        if (try csp.enforce(.connect_src, self.current_origin, url, null, null)) return true;
        try self.devtools.noteCspViolation(self.epoch_s.*, self.timers.now_ms, .connect_src, url);
        return false;
    }

    /// Logs an uncaught exception of the page. Returns every other error.
    fn reportException(self: *StreamingHost, err: anyerror) !void {
        const f = self.report_exception_fn orelse return err;
        try f(self.report_exception_ctx, err);
    }
};

pub fn vmFromOpaque(p: *anyopaque) *Vm {
    return @ptrCast(@alignCast(p));
}

pub fn hostFromCtx(ctx: ?*anyopaque) *StreamingHost {
    return @ptrCast(@alignCast(ctx.?));
}

pub fn addHostMethod(vm: *Vm, obj: *JsObject, name: []const u8, host: *StreamingHost, comptime func: js_mod.NativeFnPtr) !void {
    const fn_obj = try vm.heap.newNativeFn(name, guard.guarded(StreamingHost, func), host);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = fn_obj });
}

pub fn fireListenersAndProp(
    host: *StreamingHost,
    target_obj: *JsObject,
    listeners: *[max_stream_listeners]StreamListener,
    event_type: []const u8,
    on_prop: ?[]const u8,
    evt_obj: *JsObject,
) !void {
    const vm = &host.js.inner;
    vm.resetInstructionCount();
    // The object of a slot also keeps the slot.
    const held = .{ target_obj, evt_obj };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    if (on_prop) |prop| {
        if (target_obj.getOwn(prop)) |cb| {
            if (cb == .function or cb == .native_fn) try callListener(host, cb, target_obj, evt_obj);
        }
    }
    for (listeners) |*l| {
        if (l.in_use and std.mem.eql(u8, l.event_type, event_type)) try callListener(host, l.callback, target_obj, evt_obj);
    }
}

fn callListener(host: *StreamingHost, callback: Value, target_obj: *JsObject, evt_obj: *JsObject) !void {
    const vm = &host.js.inner;
    _ = vm.callValue(callback, .{ .object = target_obj }, &.{.{ .object = evt_obj }}) catch |err| try host.reportException(err);
    vm.drainMicrotasks() catch |err| try host.reportException(err);
}

pub fn addStreamListener(
    allocator: std.mem.Allocator,
    listeners: *[max_stream_listeners]StreamListener,
    event_type: []const u8,
    cb: Value,
) !void {
    for (listeners) |*l| {
        if (!l.in_use) {
            const dup = try allocator.dupe(u8, event_type);
            l.* = .{
                .in_use = true,
                .event_type = dup,
                .callback = cb,
            };
            return;
        }
    }
}

pub fn removeStreamListener(
    allocator: std.mem.Allocator,
    listeners: *[max_stream_listeners]StreamListener,
    event_type: []const u8,
    cb: Value,
) void {
    for (listeners) |*l| {
        if (l.in_use and std.mem.eql(u8, l.event_type, event_type) and l.callback.strictEquals(cb)) {
            if (l.event_type.len > 0) allocator.free(l.event_type);
            l.* = .{};
            return;
        }
    }
}

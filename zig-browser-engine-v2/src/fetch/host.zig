const std = @import("std");
const js_v2 = @import("js_v2");
const storage_v2 = @import("storage_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");
const devtools_mod = @import("../devtools.zig");
const guard = @import("../guard.zig");
const security_mod = @import("../security.zig");
const timers_mod = @import("../timers.zig");
const state_mod = @import("state.zig");

const Vm = js_v2.vm.Vm;
const JsObject = js_v2.value.JsObject;
const Dom = dom_runtime_v2.Dom;
const FetchState = state_mod.FetchState;

/// Host context bound to Fetch/Abort/FormData native functions.
pub const FetchHost = struct {
    allocator: std.mem.Allocator,
    dom: *Dom,
    js: *js_v2.Engine,
    profile: *storage_v2.ProfileSnapshot,
    current_origin: *storage_v2.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    timers: *timers_mod.TimerQueue,
    devtools: *devtools_mod.DevToolsBridge,
    fetch_state: *FetchState,
    ssrf_mode: *security_mod.SsrfMode,
    csp: *?storage_v2.policy.CspList,
    refresh_cookie_ctx: ?*anyopaque = null,
    refresh_cookie_fn: ?*const fn (?*anyopaque) anyerror!void = null,
    sync_dom_fn: ?*const fn (?*anyopaque) anyerror!void = null,
    report_exception_fn: ?*const fn (?*anyopaque, anyerror) anyerror!void = null,
    failures: guard.FailureSink = .{},

    headers_proto: ?*JsObject = null,
    request_proto: ?*JsObject = null,
    response_proto: ?*JsObject = null,
    abort_controller_proto: ?*JsObject = null,
    abort_signal_proto: ?*JsObject = null,
    form_data_proto: ?*JsObject = null,

    pub fn clearProtos(self: *FetchHost) void {
        self.headers_proto = null;
        self.request_proto = null;
        self.response_proto = null;
        self.abort_controller_proto = null;
        self.abort_signal_proto = null;
        self.form_data_proto = null;
    }

    pub fn refreshCookies(self: *FetchHost) !void {
        if (self.refresh_cookie_fn) |f| {
            try f(self.refresh_cookie_ctx);
        }
    }

    /// Logs an uncaught exception of the page. Returns every other error.
    pub fn reportException(self: *FetchHost, err: anyerror) !void {
        const f = self.report_exception_fn orelse return err;
        try f(self.refresh_cookie_ctx, err);
    }

    pub fn syncDom(self: *FetchHost) !void {
        if (self.sync_dom_fn) |f| {
            try f(self.refresh_cookie_ctx);
        }
    }
};

pub fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

pub fn hostFromCtx(ctx: ?*anyopaque) *FetchHost {
    return @ptrCast(@alignCast(ctx.?));
}

pub fn addMethod(vm: *Vm, obj: *JsObject, name: []const u8, host: *FetchHost, comptime func: js_v2.NativeFnPtr) !void {
    const nf = try vm.heap.newNativeFn(name, guard.guarded(FetchHost, func), host);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

pub fn setStaticMethod(vm: *Vm, ctor: *js_v2.value.JsNativeFn, name: []const u8, host: *FetchHost, comptime func: js_v2.NativeFnPtr) !void {
    const ha = vm.heap.alloc();
    if (ctor.props == null) {
        ctor.props = try vm.heap.newObject(vm.object_proto);
    }
    const nf = try vm.heap.newNativeFn(name, guard.guarded(FetchHost, func), host);
    try ctor.props.?.set(ha, name, .{ .native_fn = nf });
}

pub fn setCtorProto(vm: *Vm, ctor: *js_v2.value.JsNativeFn, proto: *JsObject) !void {
    const ha = vm.heap.alloc();
    if (ctor.props == null) {
        ctor.props = try vm.heap.newObject(vm.object_proto);
    }
    try ctor.props.?.set(ha, "prototype", .{ .object = proto });
}

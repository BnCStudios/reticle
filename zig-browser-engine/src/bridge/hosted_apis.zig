const bridge_mod = @import("../bridge.zig");
const fetch_mod = @import("../fetch.zig");
const storage_bindings_mod = @import("../storage_bindings.zig");
const streaming_mod = @import("../streaming.zig");
const failures_mod = @import("failures.zig");
const host_fn_mod = @import("host_fn.zig");

const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const isEngineFailure = failures_mod.isEngineFailure;

pub fn install(self: *Bridge) !void {
    if (self.fetch_host) |*fh| {
        fh.refresh_cookie_ctx = self;
        fh.refresh_cookie_fn = bridgeRefreshCookieCb;
        fh.sync_dom_fn = bridgeSyncDomCb;
        fh.report_exception_fn = bridgeReportExceptionCb;
        fh.failures = .{ .ctx = self, .note_fn = bridgeNoteFailureCb };
        try fetch_mod.installApis(fh);
    }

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

fn bridgeRefreshCookieCb(ctx: ?*anyopaque) anyerror!void {
    const bridge = bridgeFromCtx(ctx);
    try bridge.refreshDocumentCookie();
}

fn bridgeSyncDomCb(ctx: ?*anyopaque) anyerror!void {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
}

fn bridgeReportExceptionCb(ctx: ?*anyopaque, err: anyerror) anyerror!void {
    return bridgeFromCtx(ctx).reportException(err);
}

fn bridgeNoteFailureCb(ctx: ?*anyopaque, err: anyerror) void {
    if (isEngineFailure(err)) bridgeFromCtx(ctx).markDispatch(err);
}

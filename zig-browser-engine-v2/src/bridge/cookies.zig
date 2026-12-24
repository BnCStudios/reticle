const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_v2.Value;
const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const defineHostFn = host_fn_mod.defineHostFn;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn refreshDocumentCookie(self: *Bridge) !void {
    const doc_obj = self.doc_obj orelse return;
    const vm = &self.js.inner;
    const cookie_hdr = try self.profile.cookies.cookieHeaderAlloc(
        self.allocator,
        self.current_url.*,
        self.epoch_s.*,
        .{ .is_http_api = false, .is_same_site = true },
    );
    defer self.allocator.free(cookie_hdr);
    try self.cookie.write(vm, doc_obj, "cookie", cookie_hdr);
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    try defineHostFn(vm, "__zbe_getCookie", self, jsDocumentCookieGet);
    try defineHostFn(vm, "__zbe_setCookie", self, jsDocumentCookieSet);
}

fn jsDocumentCookieGet(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const hdr = try bridge.profile.cookies.cookieHeaderAlloc(
        bridge.allocator,
        bridge.current_url.*,
        bridge.epoch_s.*,
        .{ .is_http_api = false, .is_same_site = true },
    );
    defer bridge.allocator.free(hdr);
    return .{ .string = try vm.heap.newString(hdr) };
}

fn jsDocumentCookieSet(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const raw_val: Value = if (args.len > 0) args[0] else .undefined;
    const cstr = try vm.valueToString(raw_val);
    _ = try bridge.profile.cookies.setCookie(
        bridge.current_url.*,
        cstr.bytes,
        bridge.epoch_s.*,
        false,
    );
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .cookie,
        "document.cookie.set",
        bridge.current_url.*,
    );
    try bridge.refreshDocumentCookie();
    return .{ .string = cstr };
}

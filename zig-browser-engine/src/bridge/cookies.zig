const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    try host_fn_mod.addHostAccessor(&self.js.inner, self.doc_obj.?, "cookie", self, jsDocCookie, jsDocSetCookie);
}

fn needDocument(vm_p: *anyopaque, bridge: *Bridge, this_val: Value) !void {
    if (host_fn_mod.extractNodeId(this_val)) |id| if (bridge.dom.get(id)) |node| if (node.extendedKind() == .document) return;
    return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal invocation");
}

fn jsDocCookie(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try needDocument(vm_p, bridge, this_val);
    const header = try bridge.profile.cookies.cookieHeaderAlloc(
        bridge.allocator,
        bridge.current_url.*,
        bridge.epoch_s.*,
        .{ .is_http_api = false, .is_same_site = true },
    );
    defer bridge.allocator.free(header);
    return .{ .string = try vmFromOpaque(vm_p).heap.newString(header) };
}

fn jsDocSetCookie(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try needDocument(vm_p, bridge, this_val);
    const text = try vmFromOpaque(vm_p).toUsvString(host_fn_mod.assigned(args));
    _ = try bridge.profile.cookies.setCookie(bridge.current_url.*, text.bytes, bridge.epoch_s.*, false);
    try bridge.devtools.trace.record(bridge.epoch_s.*, bridge.timers.now_ms, .cookie, "document.cookie.set", bridge.current_url.*);
    return .undefined;
}

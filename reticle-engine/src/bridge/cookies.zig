//! `document.cookie`.

const js_mod = @import("js");
const documents = @import("documents.zig");
const members_mod = @import("members.zig");

const Call = members_mod.Call;
const Value = js_mod.Value;

pub const members: []const members_mod.Member = &.{members_mod.accessor("cookie", cookie, setCookie)};

/// A document without a window has none.
fn cookie(it: *Call) !Value {
    if (!documents.isPage(it)) return try it.shared("");
    if (it.bridge.isWithoutData()) return refuse(it);
    const bridge = it.bridge;
    const header = try bridge.cookies.cookieHeaderAlloc(
        bridge.allocator,
        bridge.current_url.*,
        bridge.epoch_s.*,
        .{ .is_http_api = false, .is_same_site = !bridge.is_cross_site },
    );
    defer bridge.allocator.free(header);
    return try it.string(header);
}

fn refuse(it: *Call) anyerror {
    return it.fail("SecurityError", "The document has no origin that could have cookies.", .{});
}

fn setCookie(it: *Call) !Value {
    const text = try it.vm.toUsvString(it.arg(0));
    if (!documents.isPage(it)) return .undefined;
    if (it.bridge.isWithoutData()) return refuse(it);
    const bridge = it.bridge;
    _ = try bridge.cookies.setCookieFrom(bridge.current_url.*, text.bytes, bridge.epoch_s.*, .{ .is_http_api = false, .is_same_site = !bridge.is_cross_site });
    try bridge.devtools.trace.record(bridge.epoch_s.*, bridge.timers.now_ms, .cookie, "document.cookie.set", bridge.current_url.*);
    return .undefined;
}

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
    const bridge = it.bridge;
    const header = try bridge.profile.cookies.cookieHeaderAlloc(
        bridge.allocator,
        bridge.current_url.*,
        bridge.epoch_s.*,
        .{ .is_http_api = false, .is_same_site = true },
    );
    defer bridge.allocator.free(header);
    return try it.string(header);
}

fn setCookie(it: *Call) !Value {
    const text = try it.vm.toUsvString(it.arg(0));
    if (!documents.isPage(it)) return .undefined;
    const bridge = it.bridge;
    _ = try bridge.profile.cookies.setCookie(bridge.current_url.*, text.bytes, bridge.epoch_s.*, false);
    try bridge.devtools.trace.record(bridge.epoch_s.*, bridge.timers.now_ms, .cookie, "document.cookie.set", bridge.current_url.*);
    return .undefined;
}

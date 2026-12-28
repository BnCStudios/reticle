//! Execution contexts: where a client can run scripts. A document has one, that of the page, and its
//! number is never used again.

const std = @import("std");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const Request = @import("request.zig").Request;

/// Chrome's words. The libraries look for them after a navigation and try again.
pub const not_found = "Cannot find context with specified id";

pub fn enable(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    const was_enabled = devtools.runtime_enabled;
    devtools.runtime_enabled = true;
    if (!was_enabled) try announce(it.engine);
    return it.done();
}

/// The document that had the old ones is gone.
pub fn replace(engine: *BrowserEngine) !void {
    const devtools = engine.state.devtools;
    devtools.context_id += 1;
    if (devtools.runtime_enabled) try devtools.events.pushValue("Runtime.executionContextsCleared", struct {}{});
}

pub fn announce(engine: *BrowserEngine) !void {
    const st = engine.state;
    if (!st.devtools.runtime_enabled) return;
    const origin = try originOf(engine);
    defer st.allocator.free(origin);
    var unique: [48]u8 = undefined;
    try st.devtools.events.pushValue("Runtime.executionContextCreated", .{ .context = .{
        .id = st.devtools.context_id,
        .origin = origin,
        .name = "",
        .uniqueId = std.fmt.bufPrint(&unique, "{d}.{d}", .{ st.context_id, st.devtools.context_id }) catch unreachable,
        .auxData = .{ .isDefault = true, .type = "default", .frameId = st.devtools.frame_id },
    } });
}

/// Whether the context that a message names with `key` is there. Without one, that of the page is meant.
pub fn isKnown(it: Request, key: []const u8) bool {
    const params = it.params orelse return true;
    if (params.get(key) == null) return true;
    const id = it.int(key) orelse return false;
    return id == it.engine.state.devtools.context_id;
}

/// The caller frees it. Chrome writes an opaque origin like this.
pub fn originOf(engine: *const BrowserEngine) ![]u8 {
    const st = engine.state;
    return if (st.current_origin.is_opaque) st.allocator.dupe(u8, "://") else st.current_origin.serialize(st.allocator);
}

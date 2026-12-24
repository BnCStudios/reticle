const std = @import("std");
const devtools_v2 = @import("devtools_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");
const engine_mod = @import("../engine.zig");
const host_callbacks_mod = @import("host_callbacks.zig");
const input_glue_mod = @import("input_glue.zig");

const input = devtools_v2.input;
const NodeId = dom_runtime_v2.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;
const InputHost = input_glue_mod.InputHost;
const hostHistoryPushState = host_callbacks_mod.hostHistoryPushState;

pub fn followFragment(self: *BrowserEngine, fragment: []const u8, is_replace: bool) !bool {
    const st = self.state;
    const current = st.current_url;
    const base = current[0 .. std.mem.indexOfScalar(u8, current, '#') orelse current.len];
    const url = try std.fmt.allocPrint(st.allocator, "{s}#{s}", .{ base, fragment });
    defer st.allocator.free(url);
    try self.noteFollowedHref(url);
    try self.navigateFragment(url, is_replace);
    return false;
}

/// Moves to another fragment of the current document, which stays loaded.
pub fn navigateFragment(self: *BrowserEngine, url: []const u8, is_replace: bool) !void {
    const st = self.state;
    const old_url = try st.allocator.dupe(u8, st.current_url);
    defer st.allocator.free(old_url);
    const same_url = std.mem.eql(u8, old_url, url);
    hostHistoryPushState(st, "null", url, is_replace or same_url) catch |err| switch (err) {
        // Documents with an opaque origin cannot change their URL.
        error.SecurityError => return,
        else => return err,
    };
    // Moving the focus runs listeners, which can change the current URL.
    const new_url = try st.allocator.dupe(u8, st.current_url);
    defer st.allocator.free(new_url);
    try st.bridge.refreshLocationObject();
    try st.bridge.refreshHistoryObject();
    try self.scrollToFragment();
    if (!same_url) try st.bridge.dispatchHashChange(old_url, new_url);
}

/// Scrolls to what the current URL's fragment names and moves focus there, or off the element
/// that has it when the target cannot take focus. A name that matches nothing changes nothing.
pub fn scrollToFragment(self: *BrowserEngine) !void {
    const st = self.state;
    try st.bridge.syncWrappersToDom();
    const hash = std.mem.indexOfScalar(u8, st.current_url, '#') orelse return;
    const fragment = try st.allocator.dupe(u8, st.current_url[hash + 1 ..]);
    defer st.allocator.free(fragment);
    const target = try findFragmentTarget(self, fragment) orelse blk: {
        const decoded = std.Uri.percentDecodeInPlace(fragment);
        if (decoded.len == 0) return self.scrollTo(.{ 0, 0 });
        break :blk try findFragmentTarget(self, decoded) orelse {
            if (std.ascii.eqlIgnoreCase(decoded, "top")) try self.scrollTo(.{ 0, 0 });
            return;
        };
    };

    try self.scrollToElement(target);
    const takes_focus = st.dom.isFocusable(target) and try self.isBeingRendered(target);
    _ = try input.moveFocus(InputHost{ .engine = self }, if (takes_focus) target else null);
    st.dom.focus_start = target;
}

fn findFragmentTarget(self: *BrowserEngine, name: []const u8) !?NodeId {
    const st = self.state;
    if (name.len == 0) return null;
    if (st.dom.getElementById(name)) |id| return id;
    const anchors = try st.dom.getElementsByTagName(st.allocator, "a");
    defer st.allocator.free(anchors);
    for (anchors) |id| {
        if (std.mem.eql(u8, st.dom.getAttribute(id, "name") orelse continue, name)) return id;
    }
    return null;
}

/// Whether going from `current` to `target` only moves to a fragment of the same document.
pub fn isFragmentChange(current: []const u8, target: []const u8) bool {
    const target_hash = std.mem.indexOfScalar(u8, target, '#') orelse return false;
    const current_hash = std.mem.indexOfScalar(u8, current, '#') orelse current.len;
    return std.mem.eql(u8, current[0..current_hash], target[0..target_hash]);
}

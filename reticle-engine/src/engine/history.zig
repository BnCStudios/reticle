const std = @import("std");
const engine_mod = @import("../engine.zig");
const fragment_mod = @import("fragment.zig");
const navigation_mod = @import("../devtools/navigation.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const isFragmentChange = fragment_mod.isFragmentChange;

/// Forgets the history entry before the current one. A page that sent the user on while it
/// loaded leaves no entry, or going back would only lead forward again.
pub fn dropPreviousHistoryEntry(self: *BrowserEngine) !void {
    const st = self.state;
    const idx = st.history_index orelse return;
    if (idx == 0) return;
    st.history.items[idx - 1].deinit(st.allocator);
    _ = st.history.orderedRemove(idx - 1);
    st.history_index = idx - 1;
    try st.bridge.refreshHistoryObject();
}

pub fn go(self: *BrowserEngine, delta: i32) !bool {
    const st = self.state;
    const cur_idx = st.history_index orelse return false;
    if (delta == 0) {
        return self.reload();
    }
    const target_i: i64 = @as(i64, @intCast(cur_idx)) + @as(i64, delta);
    if (target_i < 0 or target_i >= @as(i64, @intCast(st.history.items.len))) return false;
    const next_idx: usize = @intCast(target_i);
    const next_doc_id = st.history.items[next_idx].doc_id;
    if (next_doc_id == 0 or next_doc_id != st.history.items[cur_idx].doc_id) {
        // Its listeners can change the history.
        if (!try self.mayLeave() or st.history_index != cur_idx or next_idx >= st.history.items.len) return false;
    }
    const cur_doc_id = st.history.items[cur_idx].doc_id;
    const target_snap = st.history.items[next_idx];

    st.history.items[cur_idx].scroll = .{ st.scroll_x, st.scroll_y };
    st.history_index = next_idx;

    // Same-document history traversal (pushState / replaceState): update URL & state and fire popstate.
    if (target_snap.doc_id != 0 and target_snap.doc_id == cur_doc_id) {
        // Listeners can change the current URL, but not the addresses hashchange reports.
        const to_url = try st.allocator.dupe(u8, target_snap.url);
        defer st.allocator.free(to_url);
        const new_url = try st.allocator.dupe(u8, to_url);
        const old_url = st.current_url;
        defer st.allocator.free(old_url);
        st.current_url = new_url;
        try st.bridge.refreshHistoryObject();
        try navigation_mod.movedWithin(st, .fragment);
        try self.scrollTo(target_snap.scroll);
        try st.bridge.dispatchWindowEvent("popstate", target_snap.state_json);
        const same_place = std.mem.eql(u8, old_url, to_url);
        if (!same_place and (isFragmentChange(old_url, to_url) or isFragmentChange(to_url, old_url)))
            try st.bridge.dispatchHashChange(old_url, to_url);
        try self.flushPendingNavigation();
        return true;
    }

    // Cross-document traversal: reload target document snapshot.
    try self.loadDocumentInternal(target_snap.url, target_snap.html, target_snap.type, target_snap.csp_header, target_snap.encoding);
    st.history.items[next_idx].doc_id = st.current_doc_id;
    try st.bridge.refreshHistoryObject();
    try self.flushPendingNavigation();
    return true;
}

pub fn back(self: *BrowserEngine) !bool {
    return self.go(-1);
}

pub fn forward(self: *BrowserEngine) !bool {
    return self.go(1);
}

pub fn reload(self: *BrowserEngine) !bool {
    const st = self.state;
    if (st.history_index == null or !try self.mayLeave()) return false;
    const idx = st.history_index.?;
    const snap = st.history.items[idx];
    try self.loadDocumentInternal(snap.url, snap.html, snap.type, snap.csp_header, snap.encoding);
    try self.flushPendingNavigation();
    return true;
}

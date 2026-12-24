const std = @import("std");
const storage_mod = @import("storage");
const engine_mod = @import("../engine.zig");

const BrowserEngine = engine_mod.BrowserEngine;

pub fn setCookieHeader(
    self: *BrowserEngine,
    url: []const u8,
    set_cookie: []const u8,
    is_http_api: bool,
) !storage_mod.cookie.CookieSetResult {
    const st = self.state;
    const res = try st.profile.cookies.setCookie(url, set_cookie, st.epoch_s, is_http_api);
    try st.bridge.refreshDocumentCookie();
    return res;
}

pub fn cookieHeaderAlloc(
    self: *const BrowserEngine,
    allocator: std.mem.Allocator,
    url: []const u8,
    ctx: storage_mod.cookie.CookieAccessContext,
) ![]u8 {
    const st = self.state;
    return st.profile.cookies.cookieHeaderAlloc(allocator, url, st.epoch_s, ctx);
}

pub fn activeStorage(self: *BrowserEngine) *storage_mod.StorageManager {
    return self.state.shared_storage orelse &self.state.profile.storage;
}

pub fn cacheStorage(self: *BrowserEngine) *storage_mod.CacheStorage {
    return &self.state.cache_storage;
}

pub fn idbFactory(self: *BrowserEngine) *storage_mod.IdbFactory {
    return &self.state.idb;
}

pub fn getStorageItem(
    self: *const BrowserEngine,
    area: storage_mod.StorageArea,
    key: []const u8,
) !?[]const u8 {
    const sm = self.state.shared_storage orelse &self.state.profile.storage;
    return sm.getItem(area, &self.state.current_origin, key);
}

pub fn setStorageItem(
    self: *BrowserEngine,
    area: storage_mod.StorageArea,
    key: []const u8,
    value: []const u8,
) !void {
    const st = self.state;
    const sm = st.shared_storage orelse &st.profile.storage;
    try sm.setItemInContext(area, &st.current_origin, key, value, st.context_id, st.current_url);
    try st.bridge.refreshStorageLengths();
}

/// Delivers all pending cross-context `storage` events queued for this
/// browsing context's `context_id` into `window.onstorage` and `window` listeners.
pub fn deliverStorageEvents(self: *BrowserEngine) !usize {
    const st = self.state;
    const sm = st.shared_storage orelse &st.profile.storage;
    var delivered: usize = 0;
    while (sm.popEventForContext(st.context_id)) |ev_val| {
        var ev = ev_val;
        defer ev.deinit(sm.allocator);
        try st.bridge.dispatchStorageEvent(&ev);
        delivered += 1;
    }
    if (delivered > 0) {
        try st.bridge.refreshStorageLengths();
        try self.flushPendingNavigation();
    }
    return delivered;
}

pub fn exportProfileSnapshot(self: *const BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
    return self.state.profile.serialize(allocator);
}

pub fn importProfileSnapshot(self: *BrowserEngine, bytes: []const u8) !void {
    const st = self.state;
    var restored = try storage_mod.ProfileSnapshot.deserialize(
        st.allocator,
        bytes,
        st.options.limits.cookies,
        st.options.limits.storage,
    );
    var committed = false;
    errdefer if (!committed) restored.deinit();

    const previous = st.profile;
    st.profile = restored;
    errdefer if (!committed) {
        st.profile = previous;
        st.bridge.refreshDocumentCookie() catch {};
        st.bridge.refreshStorageLengths() catch {};
    };

    try st.bridge.refreshDocumentCookie();
    try st.bridge.refreshStorageLengths();

    committed = true;
    var old_profile = previous;
    old_profile.deinit();
}

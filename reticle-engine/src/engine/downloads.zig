//! Links with a `download` attribute: what they lead to is for the disk, and the document stays.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const storage_mod = @import("storage");
const devtools_frames = @import("../devtools/frames.zig");
const devtools_mod = @import("../devtools.zig");
const engine_mod = @import("../engine.zig");
const data_url = @import("data_url.zig");
const loads_mod = @import("loads.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const NodeId = dom_runtime_mod.NodeId;

/// So many wait for the host. A script can click more links than that.
const max_wanted = 32;

/// What the host is to save. The caller of `takeDownload` frees it with the allocator of the engine.
pub const Wanted = struct {
    /// Absolute, of the origin of the document that asks unless it is a `data:` address.
    url: []u8,
    /// What the page calls it. It can be empty, and has to be made safe.
    name: []u8,
    /// The address of the document that asks.
    from: []u8,
    /// The number of its frame, for `frameName`.
    frame: u64,

    pub fn deinit(self: *Wanted, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.name);
        allocator.free(self.from);
        self.* = undefined;
    }
};

/// Of a page and its frames, the oldest first.
pub const Queue = std.ArrayList(Wanted);

/// The next one that a page wants. Only with `EngineOptions.saves_downloads`.
pub fn takeDownload(self: *BrowserEngine) ?Wanted {
    const queue = &self.state.common.downloads;
    return if (queue.items.len == 0) null else queue.orderedRemove(0);
}

pub fn drop(queue: *Queue, allocator: std.mem.Allocator) void {
    for (queue.items) |*wanted| wanted.deinit(allocator);
    queue.deinit(allocator);
}

/// What clients of DevTools call the frame. In `allocator`.
pub fn frameName(self: *const BrowserEngine, allocator: std.mem.Allocator, place: devtools_mod.Place) ![]u8 {
    const name = devtools_frames.nameOf(self.state.devtools, place.frame);
    return if (name.number == 0) allocator.dupe(u8, name.page) else allocator.print("{s}-{d}", .{ name.page, name.number });
}

/// Whether the link is followed like this: HTML, "download the hyperlink". One to another origin leads
/// there, as in Chrome.
pub fn followDownload(self: *BrowserEngine, link: NodeId) !bool {
    const st = self.state;
    if (!st.options.saves_downloads) return false;
    const name = st.dom.getAttribute(link, "download") orelse return false;
    const url = try self.resolveUrl(st.dom.getAttribute(link, "href") orelse return false) orelse return false;
    defer st.allocator.free(url);
    if (!data_url.isDataUrl(url)) {
        if (!std.ascii.startsWithIgnoreCase(url, "http://") and !std.ascii.startsWithIgnoreCase(url, "https://")) return false;
        var arena: std.heap.ArenaAllocator = .init(st.allocator);
        defer arena.deinit();
        const target = storage_mod.Origin.fromUrl(arena.allocator(), url) catch |err| return if (err == error.OutOfMemory) err else false;
        if (!target.isSameOrigin(&st.current_origin)) return false;
        try self.checkUrlAllowed(url);
    }
    const queue = &st.common.downloads;
    const refused: ?[]const u8 = if (st.bridge.sandbox.downloads)
        "download blocked: the frame is sandboxed"
    else if (queue.items.len >= max_wanted) "download blocked: too many at once" else null;
    if (refused) |text| {
        st.console.push(.err, text) catch {};
        return true;
    }
    try queue.ensureUnusedCapacity(st.allocator, 1);
    const own_url = try st.allocator.dupe(u8, loads_mod.withoutFragment(url));
    errdefer st.allocator.free(own_url);
    const own_name = try st.allocator.dupe(u8, name);
    errdefer st.allocator.free(own_name);
    queue.appendAssumeCapacity(.{ .url = own_url, .name = own_name, .from = try st.allocator.dupe(u8, st.address()), .frame = st.place.frame });
    return true;
}

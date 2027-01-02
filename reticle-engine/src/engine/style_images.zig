//! The images that styles name, as `background-image` and `content` do. Each layout says which of them
//! its boxes show, and only these are loaded: once for the document, however many boxes show them.

const std = @import("std");
const render_mod = @import("render");
const data_url = @import("data_url.zig");
const engine_mod = @import("../engine.zig");
const frame_boxes = @import("frame_boxes.zig");
const images_mod = @import("images.zig");
const loads_mod = @import("loads.zig");
const sheet_urls = @import("sheet_urls.zig");
const styleInput = @import("style.zig").styleInput;

const Allocator = std.mem.Allocator;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = @import("state.zig").EngineState;
const Picture = images_mod.Picture;

pub const StyleImages = struct {
    /// By the whole address without its fragment. What is refused or did not come stays too, so that
    /// nobody asks for it again.
    of: std.StringHashMapUnmanaged(Entry) = .empty,
    /// Counts the layouts of the document.
    layout: u64 = 0,
    is_in_layout: bool = false,
    /// Whether a style of the document has named an address so far.
    has_any: bool = false,
    /// The state of the document whose styles have all been asked about, and when that was.
    checked: ?u64 = null,
    checked_ms: u64 = 0,

    const Entry = struct {
        picture: ?*Picture = null,
        /// The last layout that it was in.
        layout: u64,
    };

    pub fn clear(self: *StyleImages, allocator: Allocator) void {
        var keys = self.of.keyIterator();
        while (keys.next()) |key| allocator.free(key.*);
        self.of.clearRetainingCapacity();
        self.* = .{ .of = self.of };
    }

    pub fn deinit(self: *StyleImages, allocator: Allocator) void {
        self.clear(allocator);
        self.of.deinit(allocator);
        self.* = undefined;
    }

    /// Marks what the last layout shows. One that is being made can still come to what the one before had.
    pub fn markUsed(self: *StyleImages) void {
        const first = self.layout - @intFromBool(self.is_in_layout);
        var entries = self.of.valueIterator();
        while (entries.next()) |entry| if (entry.picture) |picture| {
            if (entry.layout >= first) picture.is_used = true;
        };
    }

    /// Forgets the pictures without a mark, which are about to go.
    pub fn dropUnused(self: *StyleImages, allocator: Allocator) void {
        var entries = self.of.iterator();
        while (entries.next()) |entry| {
            const picture = entry.value_ptr.picture orelse continue;
            if (picture.is_used) continue;
            const key = entry.key_ptr.*;
            self.of.removeByPtr(entry.key_ptr);
            allocator.free(key);
        }
    }
};

/// For a layout that begins. `endLayout` has to follow.
pub fn beginLayout(st: *EngineState) render_mod.StylePictures {
    st.files.styles.layout += 1;
    st.files.styles.is_in_layout = true;
    return .{ .ctx = st, .find = find };
}

pub fn endLayout(st: *EngineState) void {
    st.files.styles.is_in_layout = false;
}

fn find(ctx: *anyopaque, url: []const u8) error{OutOfMemory}!?render_mod.Picture {
    var self: BrowserEngine = .{ .state = @ptrCast(@alignCast(ctx)) };
    const picture = pictureOf(&self, url) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null;
    return if (picture) |known| known.shown() else null;
}

/// What is there of the image at `raw`, which is relative to the document if it has no other base. Asks for
/// one that is new.
fn pictureOf(self: *BrowserEngine, raw: []const u8) !?*Picture {
    const st = self.state;
    const styles = &st.files.styles;
    var arena: std.heap.ArenaAllocator = .init(st.allocator);
    defer arena.deinit();
    const text = std.mem.trim(u8, try st.bridge.sheet_bases.resolve(arena.allocator(), raw) orelse return null, " \t\r\n\x0c");
    if (text.len == 0 or text[0] == '#') return null;
    const is_data = data_url.isDataUrl(text);
    const full = if (is_data) null else try self.resolveUrl(text) orelse return null;
    defer if (full) |made| st.allocator.free(made);
    const url = if (full) |made| loads_mod.withoutFragment(made) else text;
    if (styles.of.getPtr(url)) |known| {
        known.layout = styles.layout;
        return known.picture;
    }

    try styles.of.ensureUnusedCapacity(st.allocator, 1);
    const key = try st.allocator.dupe(u8, url);
    styles.of.putAssumeCapacityNoClobber(key, .{ .layout = styles.layout });
    errdefer {
        _ = styles.of.remove(key);
        st.allocator.free(key);
    }
    const rules = self.rulesFor(.img_src, null);
    if (!try self.allowsRequest(rules, key, null)) return null;
    const picture = try images_mod.available(st, .none, key) orelse
        try given(self, text, key) orelse {
        if (!is_data) {
            _ = try self.requestLoad(.{ .kind = .image, .node = st.dom.root, .url = key, .rules = rules, .is_shared = true, .finish = ready });
            // The layout can be for the host, which then does not know that there is something to do.
            st.page.loads.needs_completion = true;
        }
        return null;
    };
    styles.of.getPtr(key).?.picture = picture;
    return picture;
}

/// The picture that the address itself has in it, or that the host gave in advance.
fn given(self: *BrowserEngine, text: []const u8, url: []const u8) !?*Picture {
    const st = self.state;
    if (try data_url.decode(st.allocator, url)) |content| {
        defer st.allocator.free(content.body);
        var response: loads_mod.Response = try .copy(st.allocator, "", .{ .body = content.body, .headers = &.{.{ .name = "content-type", .value = content.media_type }} });
        defer response.deinit(st.allocator);
        return images_mod.keep(self, .none, url, &response);
    }
    const bytes = for (st.options.resources) |known| {
        if (std.mem.eql(u8, known.url, text)) break known.bytes;
        const full = try self.resolveUrl(known.url) orelse continue;
        defer st.allocator.free(full);
        if (std.mem.eql(u8, loads_mod.withoutFragment(full), url)) break known.bytes;
    } else return null;
    var response: loads_mod.Response = try .copy(st.allocator, "", .{ .body = bytes });
    defer response.deinit(st.allocator);
    return images_mod.keep(self, .none, url, &response);
}

fn ready(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const st = self.state;
    const styles = &st.files.styles;
    const picture = try images_mod.loaded(self, load) orelse return;
    const entry = styles.of.getPtr(load.url) orelse return;
    entry.picture = picture;
    if (entry.layout == styles.layout) markChanged(st);
}

/// Another picture is shown, which changes the layout but no style.
pub fn markChanged(st: *EngineState) void {
    const styles = &st.files.styles;
    const was_checked = styles.checked == st.dom.generation;
    st.dom.markDirty();
    if (was_checked) styles.checked = st.dom.generation;
}

/// The same document has other styles, as in a window of another size.
pub fn noteMedia(st: *EngineState) void {
    const styles = &st.files.styles;
    if (styles.checked != null) styles.checked = st.dom.generation -% 1;
}

/// Asks for the images of the document as it is now. That takes a layout if its styles name any.
pub fn request(self: *BrowserEngine) !void {
    const st = self.state;
    const styles = &st.files.styles;
    if (styles.checked == st.dom.generation) return;
    defer {
        styles.checked = st.dom.generation;
        styles.checked_ms = st.page.timers.now_ms;
    }
    if (!styles.has_any) styles.has_any = try isAnyNamed(self);
    // Nothing of a frame without a box is shown.
    if (!styles.has_any or !try frame_boxes.fit(self)) return;
    _ = self.ensureLayout() catch |err| if (err == error.OutOfMemory) return err;
}

pub const Check = struct { window: *EngineState, due_ms: u64 };

/// A window whose document changed since it was asked about its images. One that still loads is asked when
/// all else is there, and one that is shown with each layout.
pub fn nextCheck(self: *const BrowserEngine, target_ms: u64) ?Check {
    var first: ?Check = null;
    for (self.state.bridge.shared.bridges.items) |bridge| {
        const st: *EngineState = .of(bridge);
        const styles = &st.files.styles;
        // The first time is when the document loads.
        if (bridge.dom.is_closed or st.loads.is_window_waiting or styles.checked == null or styles.checked == st.dom.generation) continue;
        // No more often than a page that is shown is laid out.
        const due_ms = styles.checked_ms +| st.page.timers.frame_interval_ms;
        if (due_ms <= target_ms and (first == null or due_ms < first.?.due_ms)) first = .{ .window = st, .due_ms = due_ms };
    }
    return first;
}

fn isAnyNamed(self: *BrowserEngine) !bool {
    const st = self.state;
    const input = try styleInput(self);
    for (input.external_stylesheets) |text| if (sheet_urls.mayBeIn(text)) return true;
    var trees = st.bridge.adopted.valueIterator();
    while (trees.next()) |tree| for (tree.texts) |own| if (sheet_urls.mayBeIn(own.text)) return true;
    const dom = &st.dom;
    var nodes = dom.nodes.iterator();
    while (nodes.next()) |entry| {
        const id = entry.id;
        if (entry.node.kind == .element) {
            if (dom.styleText(id)) |text| if (sheet_urls.mayBeIn(text)) return true;
            // The hint for it names one.
            if (dom.hasAttribute(id, "background")) return true;
        }
        for (st.bridge.imports.partsOf(dom, id)) |*part| if (sheet_urls.mayBeIn(part.text)) return true;
        const text = try dom.sheetText(st.allocator, id) orelse continue;
        defer st.allocator.free(text);
        if (sheet_urls.mayBeIn(text)) return true;
    }
    return false;
}

/// Gives the page the pixels of the images in its styles, for a writer that asks for none. The caller puts
/// back what it returns.
pub fn fill(st: *EngineState, page: *render_mod.PageContext) ![]render_mod.DecodedImage {
    const images = page.images.items;
    const before = try st.allocator.dupe(render_mod.DecodedImage, images);
    errdefer {
        @memcpy(images, before);
        st.allocator.free(before);
    }
    const loader = images_mod.loader(st);
    var ids = page.style_images.valueIterator();
    while (ids.next()) |id| {
        if (id.* == 0) continue;
        const image = &images[id.* - 1];
        const later = image.later orelse continue;
        const pixels: render_mod.Pixels = try loader.load(loader.ctx, later.handle) orelse .{ .width = 0, .height = 0, .bytes = &.{} };
        image.width = pixels.width;
        image.height = pixels.height;
        image.pixels = pixels.bytes;
    }
    return before;
}

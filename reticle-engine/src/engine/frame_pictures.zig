//! Frames as pictures: the document in a frame is painted by itself, with nothing behind it, and that is
//! painted into the box of the frame each time that the document around it is.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const render_mod = @import("render");
const bridge_frames = @import("../bridge/frames.zig");
const engine_mod = @import("../engine.zig");
const frame_boxes = @import("frame_boxes.zig");
const images_mod = @import("images.zig");
const layout_mod = @import("layout.zig");

const Allocator = std.mem.Allocator;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = engine_mod.EngineState;
const NodeId = dom_runtime_mod.NodeId;

const FramePicture = struct {
    element: NodeId,
    /// What the surface shows, see `keyOf`.
    key: u64 = 0,
    surface: ?render_mod.Pixels = null,
    /// The last painting that it was a part of.
    painting: u64 = 0,

    fn dropSurface(self: *FramePicture, allocator: Allocator) void {
        if (self.surface) |surface| allocator.free(surface.bytes);
        self.surface = null;
    }
};

/// Those of the frames of one document. Its layout points to them.
pub const FramePictures = struct {
    all: std.AutoArrayHashMapUnmanaged(NodeId, *FramePicture) = .empty,

    pub fn clear(self: *FramePictures, allocator: Allocator) void {
        for (self.all.values()) |picture| destroy(allocator, picture);
        self.all.clearRetainingCapacity();
    }

    pub fn deinit(self: *FramePictures, allocator: Allocator) void {
        self.clear(allocator);
        self.all.deinit(allocator);
    }

    fn destroy(allocator: Allocator, picture: *FramePicture) void {
        picture.dropSurface(allocator);
        allocator.destroy(picture);
    }

    pub fn pixelBytes(self: *const FramePictures) usize {
        var total: usize = 0;
        for (self.all.values()) |picture| if (picture.surface) |surface| {
            total += surface.bytes.len;
        };
        return total;
    }

    /// Frees what was not a part of the painting.
    pub fn dropUnpainted(self: *FramePictures, allocator: Allocator, painting: u64) void {
        for (self.all.values()) |picture| if (picture.painting != painting) picture.dropSurface(allocator);
    }
};

/// Adds the frames of the document to what its elements show.
pub fn show(st: *EngineState, shown: *images_mod.Shown) !void {
    const pictures = &st.files.frame_pictures;
    for (st.bridge.frames.items) |frame| {
        const id = frame.element;
        try pictures.all.ensureUnusedCapacity(st.allocator, 1);
        const picture = pictures.all.get(id) orelse made: {
            const new = try st.allocator.create(FramePicture);
            new.* = .{ .element = id };
            pictures.all.putAssumeCapacity(id, new);
            break :made new;
        };
        try shown.of.put(st.allocator, id, shown.items.items.len);
        try shown.items.append(st.allocator, .{ .later = .{ .width = 1, .height = 1, .picture = .{ .handle = picture, .hash = id } } });
    }
}

/// Forgets the frames that are gone. No layout may point to them any more.
pub fn forgetLeft(st: *EngineState) void {
    const pictures = &st.files.frame_pictures;
    var i = pictures.all.count();
    while (i > 0) {
        i -= 1;
        if (bridge_frames.of(&st.bridge, pictures.all.keys()[i]) != null) continue;
        FramePictures.destroy(st.allocator, pictures.all.values()[i]);
        pictures.all.swapRemoveAt(i);
    }
}

pub fn find(st: *EngineState, handle: *anyopaque) ?*FramePicture {
    for (st.files.frame_pictures.all.values()) |picture| if (@as(*anyopaque, picture) == handle) return picture;
    return null;
}

/// The frame as it is now. The document around it has to be laid out. Nothing for a frame without a
/// document, without a box, or whose picture would be too large.
pub fn pixelsOf(st: *EngineState, picture: *FramePicture) error{OutOfMemory}!?render_mod.Pixels {
    const frame = bridge_frames.of(&st.bridge, picture.element) orelse return null;
    const window = frame.window orelse return null;
    const page = if (st.cached_page) |*known| known else return null;
    const size = frame_boxes.sizeOf(page, picture.element) orelse return null;
    var self: BrowserEngine = .{ .state = .of(window) };
    frame_boxes.setSize(self.state, size);
    return paint(&self, st, picture, size) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        try st.console.push(.err, "frame left out because it cannot be laid out");
        return null;
    };
}

fn paint(self: *BrowserEngine, around: *EngineState, picture: *FramePicture, size: [2]u32) !?render_mod.Pixels {
    const st = self.state;
    const allocator = st.allocator;
    const painting = st.page.files.pictures.painting;
    const page = try layout_mod.layOut(self);
    const key = try keyOf(self, 0);
    if (picture.painting != painting or picture.key != key) {
        const bytes = 4 *| @as(usize, size[0]) *| size[1];
        if (!try images_mod.takeRoom(around, bytes)) return null;
        picture.painting = painting;
    }
    if (picture.surface != null and picture.key == key) return picture.surface;
    picture.dropSurface(allocator);
    const part: render_mod.picture.Part = .{ .x = 0, .y = 0, .width = size[0], .height = size[1] };
    const bytes = if (size[1] <= st.options.viewport_height)
        try render_mod.picture.paint(allocator, page, part, st.options.background)
    else tall: {
        errdefer st.layout_dirty = true;
        break :tall try render_mod.picture.paintDocument(allocator, page, part, st.options.background);
    };
    picture.surface = .{ .width = size[0], .height = size[1], .bytes = bytes };
    picture.key = key;
    return picture.surface;
}

/// Another number for whatever changes the picture of a document, with that of the frames in it.
fn keyOf(self: *BrowserEngine, seed: u64) anyerror!u64 {
    const st = self.state;
    const page = try layout_mod.layOut(self);
    var hash: std.hash.Wyhash = .init(seed);
    std.hash.autoHash(&hash, .{ st.current_doc_id, st.layout_rebuilds, st.dom.text_state_generation, st.element_scroll_generation });
    std.hash.autoHash(&hash, .{ @as(u32, @bitCast(st.scroll_x)), @as(u32, @bitCast(st.scroll_y)), st.options.viewport_width, st.options.viewport_height });
    for (st.bridge.frames.items) |frame| {
        const window = frame.window orelse continue;
        const size = frame_boxes.sizeOf(page, frame.element) orelse continue;
        var inner: BrowserEngine = .{ .state = .of(window) };
        frame_boxes.setSize(inner.state, size);
        // One that cannot be laid out shows nothing.
        const its = keyOf(&inner, frame.element) catch |err| if (err == error.OutOfMemory) return err else 0;
        std.hash.autoHash(&hash, .{ frame.element, size, its });
    }
    return hash.final();
}

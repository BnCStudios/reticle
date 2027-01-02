//! The images of `<img>` elements: HTML, "update the image data".

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const media_mod = @import("media");
const render_mod = @import("render");
const engine_mod = @import("../engine.zig");
const files_mod = @import("files.zig");
const frame_boxes = @import("frame_boxes.zig");
const frame_pictures = @import("frame_pictures.zig");
const loads_mod = @import("loads.zig");
const script_kinds = @import("script_kinds.zig");
const style_images = @import("style_images.zig");

const Allocator = std.mem.Allocator;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = @import("state.zig").EngineState;
const NodeId = dom_runtime_mod.NodeId;
const Scale = media_mod.JpegScale;
const Size = render_mod.Loader.Size;

const spaces = " \t\r\n\x0c";
/// How far below the screen a lazy image loads, as in Chrome on a fast connection.
const lazy_distance_px = 1250;
/// What it costs to work out what an image shows, in elements of a budget.
const update_cost = 256;

const Cached = struct {
    surface: ?render_mod.Pixels = null,
    /// The last painting that used these pixels.
    painting: u64 = 0,
};

pub const Picture = struct {
    body: []u8,
    width: u32,
    height: u32,
    is_svg: bool,
    /// Of `body`.
    hash: u64,
    /// The same picture can occur at several sizes in one painting.
    surfaces: std.EnumArray(Scale, Cached) = .initFill(.{}),
    scalable: ?bool = null,
    /// A refused size need not rule out a smaller one.
    over_pixel_limit: bool = false,
    /// Nothing can be made of it.
    is_broken: bool = false,
    /// For `dropUnused`.
    is_used: bool = false,

    fn isJpeg(self: *const Picture) bool {
        return std.mem.startsWith(u8, self.body, "\xff\xd8");
    }

    fn canScale(self: *Picture) bool {
        if (self.scalable == null) self.scalable = self.isJpeg() and media_mod.canScaleJpeg(self.body, .{});
        return self.scalable.?;
    }

    fn scaleFor(self: *Picture, size: Size) Scale {
        // A one-pixel image also rounds up to one at every reduced scale.
        if ((size.width == self.width and size.height == self.height) or !self.isJpeg()) return .full;
        for ([_]Scale{ .eighth, .quarter, .half }) |scale| {
            if (scale.dimension(self.width) < size.width or scale.dimension(self.height) < size.height) continue;
            // Progressive and other full-only JPEGs share a single cache entry.
            return if (self.canScale()) scale else .full;
        }
        return .full;
    }

    pub fn shown(self: *Picture) render_mod.Picture {
        return if (self.is_svg) .{ .svg = self.body } else .{ .later = .{
            .width = self.width,
            .height = self.height,
            .picture = .{ .handle = self, .hash = self.hash },
        } };
    }

    fn deinit(self: *Picture, allocator: Allocator) void {
        allocator.free(self.body);
        for (self.surfaces.values) |cached| {
            if (cached.surface) |surface| allocator.free(surface.bytes);
        }
        self.* = undefined;
    }
};

/// HTML, "list of available images": every picture that the document has loaded.
pub const Pictures = struct {
    /// By the way that it was asked for and its address.
    known: std.StringHashMapUnmanaged(*Picture) = .empty,
    viewport: ?render_mod.Framebuffer = null,
    body_bytes: usize = 0,
    pixel_bytes: usize = 0,
    /// Counts how often the page was painted. This and what follows is that of the page for its frames too.
    painting: u64 = 0,
    /// What the pictures of the last painting take.
    painted_bytes: usize = 0,
    /// Whether the user was told that not all of them fit.
    is_told: bool = false,

    pub fn clear(self: *Pictures, allocator: Allocator) void {
        var entries = self.known.iterator();
        while (entries.next()) |entry| drop(allocator, entry.key_ptr.*, entry.value_ptr.*);
        self.known.clearRetainingCapacity();
        if (self.viewport) |*fb| fb.deinit();
        self.viewport = null;
        self.body_bytes = 0;
        self.pixel_bytes = 0;
        self.is_told = false;
    }

    fn dropPixels(self: *Pictures, allocator: Allocator, picture: *Picture, keep_painting: ?u64) void {
        for (&picture.surfaces.values) |*cached| {
            if (cached.painting == keep_painting) continue;
            const surface = cached.surface orelse continue;
            self.pixel_bytes -= surface.bytes.len;
            allocator.free(surface.bytes);
            cached.* = .{};
        }
    }

    pub fn deinit(self: *Pictures, allocator: Allocator) void {
        self.clear(allocator);
        self.known.deinit(allocator);
    }

    fn drop(allocator: Allocator, key: []const u8, picture: *Picture) void {
        allocator.free(key);
        picture.deinit(allocator);
        allocator.destroy(picture);
    }
};

pub const Image = struct {
    /// What it shows.
    picture: ?*Picture = null,
    /// The address of that, or of what could not be loaded.
    url: []u8 = &.{},
    is_waiting: bool = false,
    /// Waits until it comes near the screen.
    is_lazy: bool = false,
    /// The request, or the event that is still to come.
    load: ?u64 = null,

    pub fn deinit(self: *Image, allocator: Allocator) void {
        allocator.free(self.url);
        self.* = undefined;
    }
};

/// What script sees of an image.
pub const Facts = struct {
    is_complete: bool = true,
    size: ?[2]u32 = null,
    url: []const u8 = "",
};

pub fn factsOf(self: *const BrowserEngine, id: NodeId) Facts {
    const image = self.state.files.images.getPtr(id) orelse return .{};
    return .{
        .is_complete = !image.is_waiting,
        .size = if (image.picture) |picture| .{ picture.width, picture.height } else null,
        .url = image.url,
    };
}

/// Drops what is known of images whose nodes were freed. Their pictures stay in the list of
/// available images until that needs the room.
pub fn forgetFreed(st: *EngineState) void {
    const images = &st.files.images;
    var left = images.count();
    while (left > 0) {
        left -= 1;
        if (st.dom.get(images.keys()[left]) != null) continue;
        images.values()[left].deinit(st.allocator);
        images.swapRemoveAt(left);
    }
}

pub fn update(self: *BrowserEngine, id: NodeId) !void {
    const st = self.state;
    // Looking for the request that this one replaces takes longer, the more there are.
    if (st.js.inner.isRunning()) st.js.inner.noteElements(update_cost +| self.openLoads());
    const images = &st.files.images;
    try images.ensureUnusedCapacity(st.allocator, 1);
    const entry = images.getOrPutAssumeCapacity(id);
    if (!entry.found_existing) entry.value_ptr.* = .{};
    const image = entry.value_ptr;
    if (image.load) |load| self.cancelLoad(load);
    image.load = null;
    image.is_waiting = false;
    image.is_lazy = false;
    try st.bridge.settleDecodes(id, false);

    const raw = std.mem.trim(u8, st.dom.getAttribute(id, "src") orelse {
        show(self, image, null);
        return setUrl(self, image, "");
    }, spaces);
    if (raw.len == 0) {
        try setUrl(self, image, "");
        return refuse(self, id, image);
    }
    const url = try self.resolveUrl(raw) orelse {
        try setUrl(self, image, raw);
        return refuse(self, id, image);
    };
    defer st.allocator.free(url);
    try setUrl(self, image, url);
    if (!try self.allowsRequest(self.rulesFor(.img_src, null), url, null)) return refuse(self, id, image);

    const cors = script_kinds.corsOf(&st.dom, id);
    const key = try keyOf(st.allocator, cors, url);
    defer st.allocator.free(key);
    if (st.files.pictures.known.get(key)) |picture| {
        show(self, image, picture);
        image.load = try tellLater(self, id, .loaded);
        return;
    }
    image.is_waiting = true;
    image.is_lazy = std.ascii.eqlIgnoreCase(st.dom.getAttribute(id, "loading") orelse "", "lazy");
    if (!image.is_lazy) try request(self, id, image);
}

fn request(self: *BrowserEngine, id: NodeId, image: *Image) !void {
    const st = self.state;
    const is_lazy = image.is_lazy;
    image.is_lazy = false;
    const raw = std.mem.trim(u8, st.dom.getAttribute(id, "src") orelse "", spaces);
    // What the host gave in advance.
    const content = for (st.options.resources) |known| {
        if (std.mem.eql(u8, known.url, raw)) break known.bytes;
    } else null;
    image.load = try self.requestLoad(.{
        .kind = .image,
        .node = id,
        .url = image.url,
        .cors = script_kinds.corsOf(&st.dom, id),
        .rules = self.rulesFor(.img_src, null),
        .content = content,
        .delays_window = !is_lazy,
        .is_shared = true,
        .finish = ready,
    });
}

fn keyOf(allocator: Allocator, cors: loads_mod.Cors, url: []const u8) ![]u8 {
    return std.mem.concat(allocator, u8, &.{ @tagName(cors), " ", loads_mod.withoutFragment(url) });
}

/// The picture at `url` if the document has it already.
pub fn available(st: *EngineState, cors: loads_mod.Cors, url: []const u8) !?*Picture {
    const key = try keyOf(st.allocator, cors, url);
    defer st.allocator.free(key);
    return st.files.pictures.known.get(key);
}

fn setUrl(self: *BrowserEngine, image: *Image, url: []const u8) !void {
    const own = try self.state.allocator.dupe(u8, url);
    self.state.allocator.free(image.url);
    image.url = own;
}

fn show(self: *BrowserEngine, image: *Image, picture: ?*Picture) void {
    if (image.picture == picture) return;
    image.picture = picture;
    style_images.markChanged(self.state);
}

fn refuse(self: *BrowserEngine, id: NodeId, image: *Image) !void {
    show(self, image, null);
    image.load = try tellLater(self, id, .failed);
}

fn tellLater(self: *BrowserEngine, id: NodeId, outcome: files_mod.Outcome) !u64 {
    return self.requestLoad(.{ .kind = .image, .node = id, .url = "", .rules = null, .content = "", .tag = @backingInt(outcome), .finish = ready });
}

fn ready(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const st = self.state;
    const image = st.files.images.getPtr(load.node).?;
    image.load = null;
    const known: files_mod.Outcome = @fromBackingInt(@intCast(load.tag));
    if (known != .unknown) return files_mod.tell(self, load.node, known);
    image.is_waiting = false;
    const picture = try loaded(self, load);
    show(self, image, picture);
    try st.bridge.settleDecodes(load.node, picture != null);
    try files_mod.tell(self, load.node, if (picture != null) .loaded else .failed);
}

/// What a request with `is_shared` brought, or another one for the same picture.
pub fn loaded(self: *BrowserEngine, load: *loads_mod.Load) !?*Picture {
    const picture = if (load.response) |*response| try keep(self, load.cors, load.url, response) else try available(self.state, load.cors, load.url);
    if (picture == null) loads_mod.failWaiting(self, load);
    return picture;
}

/// Returns null when the answer is no image. As in browsers its status does not matter.
pub fn keep(self: *BrowserEngine, cors: loads_mod.Cors, url: []const u8, response: *loads_mod.Response) !?*Picture {
    const st = self.state;
    const is_svg = render_mod.isSvg(response.body) and mayBeSvg(response);
    const size: [2]u32 = if (is_svg) try render_mod.svgSize(st.allocator, response.body) orelse return null else size: {
        const header = media_mod.probeHeader(response.body) catch return null;
        break :size .{ header.width, header.height };
    };
    const pictures = &st.files.pictures;
    const max = st.options.limits.max_image_bytes;
    if (keptBytes(st) +| response.body.len > max) dropUnused(self);
    if (keptBytes(st) +| response.body.len > max) return null;

    const key = try keyOf(st.allocator, cors, url);
    errdefer st.allocator.free(key);
    // Two elements can have asked for the same image at once.
    if (pictures.known.get(key)) |other| {
        st.allocator.free(key);
        return other;
    }
    try pictures.known.ensureUnusedCapacity(st.allocator, 1);
    const picture = try st.allocator.create(Picture);
    picture.* = .{ .body = response.body, .width = size[0], .height = size[1], .is_svg = is_svg, .hash = std.hash_map.hashString(response.body) };
    response.body = &.{};
    pictures.known.putAssumeCapacity(key, picture);
    pictures.body_bytes += picture.body.len;
    return picture;
}

/// What the files of the images take in all windows of the page.
fn keptBytes(st: *EngineState) usize {
    var total: usize = 0;
    for (st.bridge.shared.bridges.items) |bridge| total += EngineState.of(bridge).files.pictures.body_bytes;
    return total;
}

fn mayBeSvg(response: *const loads_mod.Response) bool {
    const kind = response.header("content-type") orelse return true;
    return std.ascii.startsWithIgnoreCase(std.mem.trim(u8, kind, spaces), "image/svg+xml");
}

/// The page that was laid out has the pictures.
fn dropPage(self: *BrowserEngine) void {
    const st = self.state;
    if (st.cached_page) |*page| page.deinit();
    st.cached_page = null;
}

fn dropUnused(self: *BrowserEngine) void {
    const st = self.state;
    const pictures = &st.files.pictures;
    dropPage(self);
    var all = pictures.known.valueIterator();
    while (all.next()) |picture| picture.*.is_used = false;
    for (st.files.images.values()) |*image| if (image.picture) |picture| {
        picture.is_used = true;
    };
    st.files.styles.markUsed();
    st.files.styles.dropUnused(st.allocator);
    var entries = pictures.known.iterator();
    while (entries.next()) |entry| {
        const picture = entry.value_ptr.*;
        if (picture.is_used) continue;
        pictures.body_bytes -= picture.body.len;
        pictures.dropPixels(st.allocator, picture, null);
        const key = entry.key_ptr.*;
        pictures.known.removeByPtr(entry.key_ptr);
        Pictures.drop(st.allocator, key, picture);
    }
}

/// What the images in the document show, and which each has.
pub const Shown = struct {
    items: std.ArrayList(render_mod.Picture) = .empty,
    of: std.AutoHashMapUnmanaged(NodeId, usize) = .empty,

    pub fn deinit(self: *Shown, allocator: Allocator) void {
        self.items.deinit(allocator);
        self.of.deinit(allocator);
        self.* = undefined;
    }
};

pub fn shownPictures(self: *BrowserEngine) !Shown {
    const st = self.state;
    var shown: Shown = .{};
    errdefer shown.deinit(st.allocator);
    for (st.files.images.keys(), st.files.images.values()) |id, *image| {
        const picture = image.picture orelse continue;
        if (!st.dom.isConnected(id)) continue;
        try shown.of.put(st.allocator, id, shown.items.items.len);
        try shown.items.append(st.allocator, picture.shown());
    }
    try frame_pictures.show(st, &shown);
    return shown;
}

pub fn loader(st: *EngineState) render_mod.Loader {
    return .{ .ctx = st, .load = fullPixels, .loadSized = pixelsOf };
}

pub fn beginPainting(st: *EngineState) void {
    const pictures = &st.page.files.pictures;
    pictures.painting += 1;
    pictures.painted_bytes = 0;
}

/// Makes room for a picture of the page or a frame that is about to be painted. Returns false when it
/// would take more than `max_image_bytes` together with those that were painted before it.
pub fn takeRoom(st: *EngineState, bytes: usize) error{OutOfMemory}!bool {
    return reserve(st, bytes, bytes);
}

/// Charge this paint in display order. Only bytes outside the retained
/// surfaces need extra room, including any live decoder scratch.
fn reserve(st: *EngineState, bytes: usize, extra: usize) error{OutOfMemory}!bool {
    const max = st.options.limits.max_image_bytes;
    const pictures = &st.page.files.pictures;
    if (pictures.painted_bytes +| bytes > max) {
        if (!pictures.is_told) try st.console.push(.err, "images left out because all of them together are too large");
        pictures.is_told = true;
        return false;
    }
    pictures.painted_bytes += bytes;
    var kept: usize = 0;
    const windows = st.bridge.shared.bridges.items;
    for (windows) |bridge| {
        const files = &EngineState.of(bridge).files;
        kept +|= files.pictures.pixel_bytes +| files.frame_pictures.pixelBytes();
    }
    if (kept +| extra <= max) return true;
    for (windows) |bridge| {
        const files = &EngineState.of(bridge).files;
        var all = files.pictures.known.valueIterator();
        while (all.next()) |other| files.pictures.dropPixels(st.allocator, other.*, pictures.painting);
        files.frame_pictures.dropUnpainted(st.allocator, pictures.painting);
    }
    return true;
}

/// The decoder for a single scan needs only its output buffer. Allocate
/// both on the calling thread and let one worker fill the second buffer.
/// No allocator, browser state or mutable DOM storage crosses threads.
const Decode = struct {
    body: []const u8,
    scale: Scale,
    pixels: []u8,
    ready: ?render_mod.Pixels = null,

    fn run(self: *Decode) void {
        const image = media_mod.decodeJpegScaledInto(self.body, .{}, .straight, self.scale, self.pixels) catch return;
        if (image.pixels.len == self.pixels.len) self.ready = .{ .width = image.width, .height = image.height, .bytes = self.pixels };
    }
};

/// Warm the existing surface cache only when both outputs fit without
/// eviction. pixelsOf still charges the painting in display list order.
pub fn preparePair(st: *EngineState, page: *const render_mod.PageContext, part: render_mod.picture.Part) void {
    const builtin = @import("builtin");
    if (builtin.single_threaded or builtin.os.tag == .freestanding) return;
    const requests = render_mod.picture.visiblePair(page, part, 512 * 512) orelse return;
    var slots: [2]*Cached = undefined;
    var jobs: [2]Decode = undefined;
    var sizes: [2]usize = undefined;
    const limits: media_mod.Limits = .{};
    for (requests, &slots, &jobs, &sizes) |wanted, *slot, *job, *size| {
        if (frame_pictures.find(st, wanted.handle) != null) return;
        const picture: *Picture = @ptrCast(@alignCast(wanted.handle));
        if (picture.is_broken or !picture.isJpeg()) return;
        limits.validateSourceDimensions(picture.width, picture.height) catch return;
        const scale = picture.scaleFor(wanted.size);
        const pixels = limits.validateDimensions(scale.dimension(picture.width), scale.dimension(picture.height)) catch return;
        slot.* = picture.surfaces.getPtr(scale);
        if (slot.*.surface != null) return;
        job.* = .{ .body = picture.body, .scale = scale, .pixels = undefined };
        size.* = @intCast(pixels * 4);
    }
    var needed = sizes[0] + sizes[1];
    for (st.bridge.shared.bridges.items) |bridge| {
        const files = &EngineState.of(bridge).files;
        needed +|= files.pictures.pixel_bytes +| files.frame_pictures.pixelBytes();
    }
    if (needed > st.options.limits.max_image_bytes) return;

    const allocator = st.allocator;
    jobs[0].pixels = allocator.alloc(u8, sizes[0]) catch return;
    defer if (jobs[0].ready == null) allocator.free(jobs[0].pixels);
    jobs[1].pixels = allocator.alloc(u8, sizes[1]) catch return;
    defer if (jobs[1].ready == null) allocator.free(jobs[1].pixels);
    const worker = std.Thread.spawn(.{}, Decode.run, .{&jobs[1]}) catch return;
    jobs[0].run();
    worker.join();
    for (slots, jobs) |slot, job| {
        // Progressive or invalid JPEGs go through the ordinary decoder.
        slot.surface = job.ready orelse continue;
        st.files.pictures.pixel_bytes += job.pixels.len;
    }
}

fn fullPixels(ctx: *anyopaque, handle: *anyopaque) error{OutOfMemory}!?render_mod.Pixels {
    return pixelsOf(ctx, handle, .{ .width = std.math.maxInt(u32), .height = std.math.maxInt(u32) });
}

fn pixelsOf(ctx: *anyopaque, handle: *anyopaque, size: Size) error{OutOfMemory}!?render_mod.Pixels {
    const st: *EngineState = @ptrCast(@alignCast(ctx));
    if (frame_pictures.find(st, handle)) |frame| return frame_pictures.pixelsOf(st, frame);
    const picture: *Picture = @ptrCast(@alignCast(handle));
    if (picture.is_broken) return null;
    const scale = picture.scaleFor(size);
    if (scale == .full and picture.over_pixel_limit) return null;
    const cached = picture.surfaces.getPtr(scale);
    const painting = st.page.files.pictures.painting;
    if (cached.painting != painting) {
        cached.painting = painting;
        if (cached.surface) |surface| {
            if (!try reserve(st, surface.bytes.len, 0)) {
                cached.painting = 0;
                return null;
            }
        } else decode(st, picture, scale);
    }
    return cached.surface;
}

/// Charge the output and live scratch together, including PNG scanlines
/// and JPEG coefficients. Only the output stays charged after decoding.
const ImageMemory = struct {
    st: *EngineState,
    live: usize = 0,

    fn allocator(self: *ImageMemory) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .free = free, .resize = Allocator.noResize, .remap = Allocator.noRemap } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *ImageMemory = @ptrCast(@alignCast(ctx));
        if (!(reserve(self.st, len, self.live +| len) catch return null)) return null;
        const ptr = self.st.allocator.rawAlloc(len, alignment, ret) orelse {
            self.st.page.files.pictures.painted_bytes -= len;
            return null;
        };
        self.live += len;
        return ptr;
    }

    fn free(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *ImageMemory = @ptrCast(@alignCast(ctx));
        self.live -= buf.len;
        self.st.page.files.pictures.painted_bytes -= buf.len;
        self.st.allocator.rawFree(buf, alignment, ret);
    }
};

fn decode(st: *EngineState, picture: *Picture, scale: Scale) void {
    var memory: ImageMemory = .{ .st = st };
    const result = if (picture.isJpeg())
        media_mod.decodeJpegScaled(memory.allocator(), picture.body, .{}, .straight, scale)
    else
        media_mod.decodeImage(memory.allocator(), picture.body, .{});
    const made = result catch |err| {
        // A later painting may have room for this image.
        if (err == error.OutOfMemory) return;
        if (err == error.PixelBudgetExceeded) {
            picture.is_broken = !picture.canScale();
            if (!picture.over_pixel_limit) {
                picture.over_pixel_limit = true;
                st.console.push(.err, "image left out because its decoded size exceeds the pixel limit") catch return;
            }
            return;
        }
        picture.is_broken = true;
        return;
    };
    picture.surfaces.getPtr(scale).surface = .{ .width = made.width, .height = made.height, .bytes = made.pixels };
    st.files.pictures.pixel_bytes += made.pixels.len;
}

/// Asks for the lazy images that are near the screen now.
pub fn requestNearImages(self: *BrowserEngine) !void {
    const st = self.state;
    const images = &st.files.images;
    for (0..images.count()) |i| {
        if (!images.values()[i].is_lazy) continue;
        const id = images.keys()[i];
        if (!st.dom.isConnected(id)) continue;
        // Nothing is near the screen in a frame that is not shown.
        if (!try frame_boxes.fit(self)) return;
        const page = try self.ensureLayout();
        const box = page.boxes.get(id) orelse continue;
        const rects = try render_mod.client_rects.ofBox(st.allocator, page, box, .viewport);
        defer st.allocator.free(rects);
        const rect = render_mod.client_rects.around(rects, .all);
        const is_near = rect.y <= page.tree.viewport_height + lazy_distance_px and rect.y + rect.h >= -lazy_distance_px and
            rect.x <= page.tree.viewport_width + lazy_distance_px and rect.x + rect.w >= -lazy_distance_px;
        if (is_near) try request(self, id, &images.values()[i]);
    }
}

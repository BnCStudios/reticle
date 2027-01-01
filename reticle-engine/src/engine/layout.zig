const std = @import("std");
const render_mod = @import("render");
const html_mod = @import("html");
const css_mod = @import("css");
const layout_mod = @import("layout");
const dom_runtime_mod = @import("dom_runtime");
const frame_boxes = @import("frame_boxes.zig");
const frame_pictures = @import("frame_pictures.zig");
const engine_mod = @import("../engine.zig");
const security_mod = @import("../security.zig");
const validation_mod = @import("../validation.zig");
const images_mod = @import("images.zig");
const render_document_mod = @import("render_document.zig");
const render_html_mod = @import("render_html.zig");
const scroll_mod = @import("scroll.zig");
const style_resolver = @import("../style_resolver.zig");
const used_values = @import("../used_values.zig");
const visual_viewport = @import("../bridge/visual_viewport.zig");

const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const BrowserEngine = engine_mod.BrowserEngine;
const field_state = @import("devtools").field_state;
const EngineState = @import("state.zig").EngineState;
const styleInput = @import("style.zig").styleInput;
const node_id_attribute = render_html_mod.node_id_attribute;

pub fn layoutRebuildCount(self: *const BrowserEngine) u64 {
    return self.state.layout_rebuilds;
}

/// What laying out the page costs for each byte of its markup and for each node, in elements of a budget.
const byte_cost = 32;
const node_cost = 256;
/// What it costs to make the four bytes of a pixel of an image that is not kept, as a background.
const pixel_cost = 2;
/// Even an empty document costs as much as this many nodes.
const least_nodes = 64;

const LiveNodes = struct {
    page: *const render_mod.PageContext,

    pub fn of(self: LiveNodes, id: html_mod.tree.NodeId) ?NodeId {
        return resolveRenderHitToDom(self.page, id);
    }
};

/// What the user is told about the invalid control that has the focus.
fn noticeOf(st: *EngineState, page: *render_mod.PageContext) !?render_mod.Notice {
    const doc = &st.dom;
    const id = doc.reported_control;
    if (id == none) return null;
    const result = if (doc.activeElement() == id)
        try validation_mod.validateControl(st.allocator, doc, id, dom_runtime_mod.forms.findAncestorForm(doc, id))
    else
        validation_mod.ValidationResult{};
    if (result.valid) {
        doc.reported_control = none;
        return null;
    }
    const control = page.boxes.get(id) orelse return null;
    const message = try validation_mod.messageAlloc(st.allocator, doc, id, result.reason);
    defer st.allocator.free(message);
    const title = if (result.reason == .pattern_mismatch) doc.getAttribute(id, "title") orelse "" else "";
    const viewport = [2]f32{ @floatFromInt(st.options.viewport_width), @floatFromInt(st.options.viewport_height) };
    return try render_mod.Notice.init(page, control, viewport, message, title);
}

/// The editor scrolls, so ordinary inline layout used its bottom edge
/// as the baseline. Single-line controls instead share the baseline of
/// their centred text with the rest of the line.
fn alignEditors(page: *render_mod.PageContext, allocator: std.mem.Allocator) !void {
    const nodes = page.tree.nodes.items;
    const Line = struct {
        parent: layout_mod.NodeId,
        baseline: u32,

        fn of(node: *const layout_mod.LayoutNode) @This() {
            return .{ .parent = node.parent, .baseline = @bitCast(node.geom.margin.y + node.geom.line_ascent) };
        }
    };
    // Only boxes placed on the same line can provide room to move.
    // Index the lines with editors once, even in forms with many fields.
    const Span = struct { top: f32, bottom: f32 };
    var lines: std.AutoHashMapUnmanaged(Line, Span) = .empty;
    defer lines.deinit(allocator);
    for (page.fields.items) |field| {
        const node = &nodes[field.control];
        if (field.multiline or node.geom.line_ascent == 0) continue;
        const margin = node.geom.margin;
        try lines.put(allocator, .of(node), .{ .top = margin.y, .bottom = margin.bottom() });
    }
    if (lines.count() == 0) return;
    for (nodes) |*node| {
        if (node.geom.line_ascent == 0) continue;
        const span = lines.getPtr(.of(node)) orelse continue;
        span.top = @min(span.top, node.geom.margin.y);
        span.bottom = @max(span.bottom, node.geom.margin.bottom());
    }
    for (page.fields.items) |field| {
        const control = &nodes[field.control];
        const geom = &control.geom;
        if (field.multiline or geom.line_ascent == 0 or control.style.alignmentInLine() != .baseline or
            control.style.frame.isVertical() or control.parent == layout_mod.invalid_node) continue;
        const editor = &nodes[field.editor];
        const line = editor.geom.content;
        const metrics = page.textMeasurer().measure("", editor.style.textFont());
        const baseline = line.y + @floor((line.h - metrics.ascent - metrics.descent) / 2 + 0.001) + metrics.ascent;
        const dy = geom.margin.y + geom.line_ascent - baseline;
        const room = lines.get(.of(control)) orelse continue;
        if (geom.margin.y + dy < room.top or geom.margin.bottom() + dy > room.bottom) continue;
        page.tree.shiftSubtree(field.control, 0, dy, 0);
        geom.line_ascent -= dy;
    }
}

fn showFieldState(st: *EngineState, page: *render_mod.PageContext) !void {
    const had_notice = page.notice != null;
    page.notice = try noticeOf(st, page);
    try field_state.apply(&st.dom, page, LiveNodes{ .page = page });
    if (page.fields.items.len == 0 and (had_notice or page.notice != null)) try page.rebuildRenderList();
    st.shown_text_state = st.dom.text_state_generation;
}

/// Gives the page another size, from 1 to `max_viewport_dim`, and tells it. No script may be running.
pub fn setViewport(self: *BrowserEngine, width: u32, height: u32) !void {
    const st = self.state;
    if (st.options.viewport_width == width and st.options.viewport_height == height) return;
    st.options.viewport_width = width;
    st.options.viewport_height = height;
    st.layout_dirty = true;
    const page = try self.ensureLayout();
    // The new layout may allow less scrolling than before.
    if (page.tree.nodes.items.len > 0) {
        st.scroll_x = page.tree.nodes.items[0].scroll_x;
        st.scroll_y = page.tree.nodes.items[0].scroll_y;
    }
    st.js.resetInstructionCount();
    st.bridge.dispatchWindowEvent("resize", null) catch |err| try self.noteScriptFailure("resize", err);
    visual_viewport.dispatchResize(&st.bridge) catch |err| try self.noteScriptFailure("resize", err);
    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
    try self.flushPendingNavigation();
}

pub fn ensureLayout(self: *BrowserEngine) !*render_mod.PageContext {
    _ = try frame_boxes.fit(self);
    return layOut(self);
}

/// `ensureLayout` for a viewport whose size is known.
pub fn layOut(self: *BrowserEngine) !*render_mod.PageContext {
    const st = self.state;
    const style_input = try styleInput(self);

    if (!st.layout_dirty and st.cached_page != null and st.rendered_generation == st.dom.generation) {
        if (st.shown_text_state != st.dom.text_state_generation) try showFieldState(st, &st.cached_page.?);
        return &st.cached_page.?;
    }

    var arena: std.heap.ArenaAllocator = .init(st.allocator);
    defer arena.deinit();
    var pictures = try images_mod.shownPictures(self);
    defer pictures.deinit(st.allocator);
    const files: render_html_mod.Files = .{ .styles = style_input.decisions, .pictures = &pictures.of };
    const is_xml = st.dom.typeOf(st.dom.root) != .html;
    const serialized = if (is_xml) "" else try render_html_mod.serializeWithFiles(st.allocator, &st.dom, files);
    defer st.allocator.free(serialized);
    var made: ?render_document_mod.Made = if (is_xml) try render_document_mod.make(st.allocator, &st.dom, files) else null;
    defer if (made) |*unused| unused.document.deinit();
    const bytes = if (made) |document| document.bytes else serialized.len;
    // A script that asks for it again and again after small changes pays for it.
    if (st.js.inner.isRunning()) st.js.inner.noteElements(byte_cost *| bytes +| node_cost *| (least_nodes + st.dom.nodes.walkLength()));

    // Images of style sheets, that the policies allow.
    var resources: std.ArrayList(render_mod.ResourceEntry) = .empty;
    for (st.options.resources) |entry| {
        if (st.csp) |*csp| {
            const resolved = try security_mod.resolveUrlAlloc(arena.allocator(), st.current_url, entry.url);
            if (!csp.allows(.img_src, &st.current_origin, resolved, null)) continue;
        }
        try resources.append(arena.allocator(), entry);
    }

    var focused_buf: [16]u8 = undefined;
    const focused: ?css_mod.Attribute = if (st.dom.activeElement()) |id| .{
        .name = node_id_attribute,
        .value = std.fmt.bufPrint(&focused_buf, "{d}", .{id}) catch unreachable,
    } else null;

    const styles = &st.bridge.styles.cache;
    var sheets: style_resolver.Sheets = try .of(styles, st.allocator, style_input, st.dom.root);
    defer sheets.release(styles, st.allocator);
    var shadow_sheets: style_resolver.ShadowSheets = try .of(styles, st.allocator, style_input);
    defer shadow_sheets.release(styles, st.allocator);
    const options: render_mod.RenderOptions = .{
        .viewport_width = st.options.viewport_width,
        .viewport_height = st.options.viewport_height,
        .style_cache = styles,
        .author_sheets = sheets.items.items,
        .shadow_sheets = .{ .attribute = node_id_attribute, .by_host = &shadow_sheets.by_host },
        .reads_style_elements = false,
        .resources = resources.items,
        .pictures = .{ .attribute = render_html_mod.picture_attribute, .items = pictures.items.items, .loader = images_mod.loader(st) },
        .max_image_bytes = st.options.limits.max_image_bytes,
        .fonts = st.options.fonts,
        .background = st.options.background,
        .color_scheme = st.options.color_scheme,
        .reduced_motion = st.options.reduced_motion,
        .medium = st.options.medium,
        .focused = focused,
        .style_override = render_html_mod.style_attribute,
        .filled_slot = render_html_mod.filled_slot_attribute,
    };
    var page = if (made) |document| blk: {
        made = null;
        break :blk try render_mod.buildPageFrom(st.allocator, document.document, options);
    } else try render_mod.buildPage(st.allocator, serialized, options);
    var committed = false;
    errdefer if (!committed) page.deinit();
    try st.bridge.noteStyleSheets();
    if (st.js.inner.isRunning()) st.js.inner.noteElements(page.image_bytes / 4 *| pixel_cost);

    for (page.own_boxes, 0..) |box, render_id| {
        if (box == layout_mod.invalid_node) continue;
        const live = liveNodeId(&page, @intCast(render_id)) orelse continue;
        const known = try page.boxes.getOrPut(st.allocator, live);
        // The parser may copy an element. The first copy with a box stands for it.
        if (!known.found_existing or box < known.value_ptr.*) known.value_ptr.* = box;
    }

    try alignEditors(&page, arena.allocator());
    try showFieldState(st, &page);
    if (page.tree.nodes.items.len > 0) {
        const root = &page.tree.nodes.items[0];
        const vw: f32 = @floatFromInt(st.options.viewport_width);
        const vh: f32 = @floatFromInt(st.options.viewport_height);
        var content_right: f32 = 0;
        var content_bottom: f32 = 0;
        layout_mod.flow.accumulateScrollExtents(&page.tree, 0, &content_right, &content_bottom, 0);
        // Content that sticks out of the root box counts unless the page hides it.
        if (root.style.overflow_x == .hidden) content_right = 0;
        if (root.style.overflow_y == .hidden) content_bottom = 0;
        root.style.overflow_x = .auto;
        root.style.overflow_y = .auto;
        const laid_out = root.geom.padding;
        root.geom.padding.w = @min(laid_out.w, vw);
        root.geom.padding.h = @min(laid_out.h, vh);
        root.geom.scroll_size = .{
            .w = @max(root.geom.scroll_size.w, laid_out.w, root.geom.padding.w + content_right - vw),
            .h = @max(root.geom.scroll_size.h, laid_out.h, root.geom.padding.h + content_bottom - vh),
        };
        if (st.scroll_x != 0 or st.scroll_y != 0) {
            _ = try render_mod.scrollPage(&page, 0, st.scroll_x, st.scroll_y);
        }
    }

    try scroll_mod.restoreElementScrolls(st, &page);

    // Perform fallible trace recording before transferring page ownership.
    try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .layout, "rebuild", st.current_url);

    if (st.cached_page) |*old| old.deinit();
    st.cached_page = page;
    committed = true;
    frame_pictures.forgetLeft(st);
    st.rendered_generation = st.dom.generation;
    st.layout_dirty = false;
    st.layout_rebuilds += 1;
    return &st.cached_page.?;
}

const Capture = struct {
    allocator: std.mem.Allocator,
    /// A clip in document coordinates. Without one, use the current viewport.
    clip: ?render_mod.picture.Part = null,
    beyond_viewport: bool = false,
    format: enum { png, rgba } = .png,
};

/// Start a fresh image budget for the whole output, including tiles and child frames.
fn layoutForPainting(self: *BrowserEngine) !*render_mod.PageContext {
    const page = try self.ensureLayout();
    images_mod.beginPainting(self.state);
    return page;
}

/// The caller supplies the PDF module so engines built without printing need no PDF writer.
pub fn printPdf(self: *BrowserEngine, comptime pdf: type, allocator: std.mem.Allocator, options: pdf.Options, out: *std.Io.Writer) !pdf.Result {
    return pdf.write(allocator, try layoutForPainting(self), options, out);
}

pub fn capture(self: *BrowserEngine, request: Capture) ![]u8 {
    const st = self.state;
    const page = try layoutForPainting(self);
    const allocator = request.allocator;
    var part = request.clip orelse render_mod.picture.Part{
        .x = 0,
        .y = 0,
        .width = st.options.viewport_width,
        .height = st.options.viewport_height,
    };
    if (request.clip != null and !request.beyond_viewport) {
        part.x -= @intFromFloat(st.scroll_x);
        part.y -= @intFromFloat(st.scroll_y);
    } else if (request.clip == null and request.beyond_viewport) {
        part.x = @intFromFloat(st.scroll_x);
        part.y = @intFromFloat(st.scroll_y);
    }
    if (!request.beyond_viewport) images_mod.preparePair(st, page, part);
    // PNG owns its encoded bytes. Keep at most one small viewport's
    // working storage across layout rebuilds, never a previous rendering.
    if (request.format == .png and request.clip == null and !request.beyond_viewport) {
        const pictures = &st.files.pictures;
        if (pictures.viewport) |*fb| {
            if (fb.width != part.width or fb.height != part.height) {
                fb.deinit();
                pictures.viewport = null;
            }
        }
        if (@as(u64, part.width) * part.height <= 1024 * 1024) {
            if (pictures.viewport == null) pictures.viewport = try .uninitialized(st.allocator, part.width, part.height);
            const fb = &pictures.viewport.?;
            try render_mod.rasterize(page, fb, st.options.background);
            return render_mod.encodePng(allocator, part.width, part.height, fb.pixels);
        }
    }
    const pixels = if (request.beyond_viewport) document: {
        errdefer st.layout_dirty = true;
        break :document try render_mod.picture.paintDocument(allocator, page, part, st.options.background);
    } else try render_mod.picture.paint(allocator, page, part, st.options.background);
    if (request.format == .rgba) return pixels;
    defer allocator.free(pixels);
    return render_mod.encodePng(allocator, part.width, part.height, pixels);
}

pub fn renderRgba(self: *BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
    return capture(self, .{ .allocator = allocator, .format = .rgba });
}

/// An allocator alone requests the current viewport.
pub fn renderPng(self: *BrowserEngine, options: anytype) ![]u8 {
    if (@TypeOf(options) == std.mem.Allocator) return capture(self, .{ .allocator = options });
    return capture(self, .{ .allocator = options.allocator, .clip = options.clip, .beyond_viewport = options.beyond_viewport });
}

/// Topmost live element whose box is at a viewport point.
pub fn hitTestDom(self: *BrowserEngine, x: f32, y: f32) !?NodeId {
    return hitTestLaidOut(try self.ensureLayout(), x, y);
}

/// The box of an element in the current layout.
pub fn elementBox(self: *BrowserEngine, node: NodeId) !?used_values.Box {
    const page = try self.ensureLayout();
    return .{ .page = page, .id = page.boxes.get(node) orelse return null };
}

/// The border rect of the first element of the document with this `id`. Those in shadow trees do not count.
pub fn elementRectById(self: *BrowserEngine, elem_id: []const u8) !?layout_mod.Rect {
    const page = try self.ensureLayout();
    const node = self.state.dom.getElementById(elem_id) orelse return null;
    const lid = page.boxes.get(node) orelse return null;
    return page.tree.nodes.items[lid].geom.border;
}

/// Topmost live element whose box is at a viewport point of an already laid out page.
pub fn hitTestLaidOut(page: *const render_mod.PageContext, x: f32, y: f32) ?NodeId {
    const hit = render_mod.hitTestPage(page, x, y) orelse return null;
    return resolveRenderHitToDom(page, hit.dom_node);
}

/// The render parse fills selectedcontent again. Its copies carry the numbers of
/// the original option and its children, whose boxes and hits belong to them alone.
fn liveNodeId(page: *const render_mod.PageContext, id: html_mod.tree.NodeId) ?NodeId {
    if (page.doc.get(id).is_selectedcontent_clone) return null;
    const stamp = page.doc.getAttr(id, node_id_attribute) orelse return null;
    return std.fmt.parseInt(NodeId, stamp, 10) catch null;
}

/// The live element of a node of the page, or the one that it is in when the page is shown.
pub fn resolveRenderHitToDom(page: *const render_mod.PageContext, hit_dom: html_mod.tree.NodeId) ?NodeId {
    var cur = hit_dom;
    var depth: usize = 0;
    while (cur != html_mod.tree.none and cur < page.doc.nodes.items.len and depth < 256) : (depth += 1) {
        if (liveNodeId(page, cur)) |id| return id;
        cur = page.parentOf(cur);
    }
    return null;
}

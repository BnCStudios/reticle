const std = @import("std");
const render_mod = @import("render");
const html_mod = @import("html");
const css_mod = @import("css");
const layout_mod = @import("layout");
const storage_mod = @import("storage");
const dom_runtime_mod = @import("dom_runtime");
const devtools_mod = @import("../devtools.zig");
const engine_mod = @import("../engine.zig");
const security_mod = @import("../security.zig");
const validation_mod = @import("../validation.zig");
const render_html_mod = @import("render_html.zig");
const scroll_mod = @import("scroll.zig");
const style_resolver = @import("../style_resolver.zig");
const used_values = @import("../used_values.zig");

const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const BrowserEngine = engine_mod.BrowserEngine;
const field_state = @import("devtools").field_state;
const EngineState = @import("state.zig").EngineState;
const styleInput = @import("style.zig").styleInput;
const node_id_attribute = render_html_mod.node_id_attribute;
const serializeDomForRenderFiltered = render_html_mod.serializeDomForRenderFiltered;

pub fn layoutRebuildCount(self: *const BrowserEngine) u64 {
    return self.state.layout_rebuilds;
}

/// What laying out the page costs for each byte of its markup and for each node, in elements of a budget.
const byte_cost = 32;
const node_cost = 256;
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
    const control = devtools_mod.findLayoutNodeForDom(page, id) orelse return null;
    const message = try validation_mod.messageAlloc(st.allocator, doc, id, result.reason);
    defer st.allocator.free(message);
    const title = if (result.reason == .pattern_mismatch) doc.getAttribute(id, "title") orelse "" else "";
    const viewport = [2]f32{ @floatFromInt(st.options.viewport_width), @floatFromInt(st.options.viewport_height) };
    return try render_mod.Notice.init(page, control, viewport, message, title);
}

fn showFieldState(st: *EngineState, page: *render_mod.PageContext) !void {
    const had_notice = page.notice != null;
    page.notice = try noticeOf(st, page);
    try field_state.apply(&st.dom, page, LiveNodes{ .page = page });
    if (page.fields.items.len == 0 and (had_notice or page.notice != null)) try page.rebuildRenderList();
    st.shown_text_state = st.dom.text_state_generation;
}

pub fn ensureLayout(self: *BrowserEngine) !*render_mod.PageContext {
    const st = self.state;
    const style_input = try styleInput(self);

    if (!st.layout_dirty and st.cached_page != null and st.rendered_generation == st.dom.generation) {
        if (st.shown_text_state != st.dom.text_state_generation) try showFieldState(st, &st.cached_page.?);
        return &st.cached_page.?;
    }

    // Enforce img-src CSP for newly mutated DOM <img> nodes before building render inputs.
    if (st.csp != null and st.dom.generation != st.last_csp_audit_generation) {
        const imgs = try st.dom.getElementsByTagName(st.allocator, "img");
        defer st.allocator.free(imgs);
        for (imgs) |iid| {
            const raw_src = st.dom.getAttribute(iid, "src") orelse continue;
            const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_src);
            defer st.allocator.free(resolved);
            _ = try self.checkCsp(.img_src, resolved, null, null);
        }
        st.last_csp_audit_generation = st.dom.generation;
    }

    const csp_ptr: ?*const storage_mod.policy.CspList = if (st.csp) |*c| c else null;
    const serialized = try serializeDomForRenderFiltered(
        st.allocator,
        &st.dom,
        st.current_url,
        &st.current_origin,
        csp_ptr,
        style_input.decisions,
    );
    defer st.allocator.free(serialized);
    // A script that asks for it again and again after small changes pays for it.
    if (st.js.inner.isRunning()) st.js.inner.noteElements(byte_cost *| serialized.len +| node_cost *| (least_nodes + st.dom.nodes.items.len));

    var filtered_resources: std.ArrayList(render_mod.ResourceEntry) = .empty;
    defer filtered_resources.deinit(st.allocator);
    const render_resources: []const render_mod.ResourceEntry = if (csp_ptr) |csp| blk: {
        for (st.options.resources) |entry| {
            const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, entry.url);
            defer st.allocator.free(resolved);
            if (csp.allows(.img_src, &st.current_origin, resolved, null)) {
                try filtered_resources.append(st.allocator, entry);
            }
        }
        break :blk filtered_resources.items;
    } else st.options.resources;

    var focused_buf: [16]u8 = undefined;
    const focused: ?css_mod.Attribute = if (st.dom.activeElement()) |id| .{
        .name = node_id_attribute,
        .value = std.fmt.bufPrint(&focused_buf, "{d}", .{id}) catch unreachable,
    } else null;

    var sheets_arena: std.heap.ArenaAllocator = .init(st.allocator);
    defer sheets_arena.deinit();
    const sheets = try style_resolver.sheetTexts(sheets_arena.allocator(), style_input, st.dom.root);

    var page = try render_mod.buildPage(st.allocator, serialized, .{
        .viewport_width = st.options.viewport_width,
        .viewport_height = st.options.viewport_height,
        .style_cache = &st.bridge.styles.cache,
        .external_stylesheets = sheets,
        .reads_style_elements = false,
        .resources = render_resources,
        .fonts = st.options.fonts,
        .background = st.options.background,
        .color_scheme = st.options.color_scheme,
        .focused = focused,
        .style_override = render_html_mod.style_attribute,
    });
    var committed = false;
    errdefer if (!committed) page.deinit();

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

    for (page.layout_to_dom.items, 0..) |render_id, i| {
        if (render_id == html_mod.tree.none) continue;
        const stamp = page.doc.getAttr(render_id, node_id_attribute) orelse continue;
        const known = try page.boxes.getOrPut(st.allocator, std.fmt.parseInt(NodeId, stamp, 10) catch continue);
        if (!known.found_existing) known.value_ptr.* = @intCast(i);
    }

    try scroll_mod.restoreElementScrolls(st, &page);

    // Perform fallible trace recording before transferring page ownership.
    try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .layout, "rebuild", st.current_url);

    if (st.cached_page) |*old| old.deinit();
    st.cached_page = page;
    committed = true;
    st.rendered_generation = st.dom.generation;
    st.layout_dirty = false;
    st.layout_rebuilds += 1;
    return &st.cached_page.?;
}

pub fn renderRgba(self: *BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
    const st = self.state;
    const page = try self.ensureLayout();
    var fb = try render_mod.Framebuffer.init(allocator, st.options.viewport_width, st.options.viewport_height);
    errdefer fb.deinit();
    try render_mod.rasterize(page, &fb, st.options.background);
    const pixels = fb.pixels;
    return pixels;
}

pub fn renderPng(self: *BrowserEngine, allocator: std.mem.Allocator) ![]u8 {
    const st = self.state;
    const page = try self.ensureLayout();
    var fb = try render_mod.Framebuffer.init(allocator, st.options.viewport_width, st.options.viewport_height);
    defer fb.deinit();
    try render_mod.rasterize(page, &fb, st.options.background);
    return render_mod.encodePng(allocator, fb.width, fb.height, fb.pixels);
}

/// Topmost live element whose box is at a viewport point.
pub fn hitTestDom(self: *BrowserEngine, x: f32, y: f32) !?NodeId {
    return hitTestLaidOut(try self.ensureLayout(), x, y);
}

/// Whether `node` has a visible box, which may be empty.
pub fn isBeingRendered(self: *BrowserEngine, node: NodeId) !bool {
    const page = try self.ensureLayout();
    const id = devtools_mod.findLayoutNodeForDom(page, node) orelse return false;
    return page.tree.nodes.items[id].style.visible;
}

/// The box of an element in the current layout.
pub fn elementBox(self: *BrowserEngine, node: NodeId) !?used_values.Box {
    const page = try self.ensureLayout();
    return .{ .page = page, .id = page.boxes.get(node) orelse return null };
}

/// Helper: returns the border rect of an element by `id` in the current layout.
pub fn elementRectById(self: *BrowserEngine, elem_id: []const u8) !?layout_mod.Rect {
    const page = try self.ensureLayout();
    const lid = page.findLayoutNodeById(elem_id) orelse return null;
    return page.tree.nodes.items[lid].geom.border;
}

/// Topmost live element whose box is at a viewport point of an already laid out page.
pub fn hitTestLaidOut(page: *const render_mod.PageContext, x: f32, y: f32) ?NodeId {
    const hit = render_mod.hitTestPage(page, x, y) orelse return null;
    return resolveRenderHitToDom(page, hit.dom_node);
}

pub fn resolveRenderHitToDom(page: *const render_mod.PageContext, hit_dom: html_mod.tree.NodeId) ?NodeId {
    var cur = hit_dom;
    var depth: usize = 0;
    while (cur != html_mod.tree.none and cur < page.doc.nodes.items.len and depth < 256) : (depth += 1) {
        const n = page.doc.get(cur);
        if (n.kind == .element) {
            if (page.doc.getAttr(cur, "data-zbe-nid")) |raw| {
                return std.fmt.parseInt(NodeId, raw, 10) catch null;
            }
        }
        cur = n.parent;
    }
    return null;
}

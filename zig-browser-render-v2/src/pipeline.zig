const std = @import("std");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const font_v1 = @import("font_v1");
const layout_v2 = @import("layout_v2");
const media_v1 = @import("media_v1");
const svg_v1 = @import("svg_v1");
const gradient = @import("gradient.zig");
const effects = @import("effects.zig");
const transform = @import("transform.zig");
const compositing = @import("compositing.zig");
const stacking = @import("stacking.zig");

pub const max_viewport_dim: u32 = 4096;
pub const max_viewport_pixels: u64 = 4096 * 4096;
pub const max_images: usize = 256;
pub const max_svg_xml_bytes: usize = 512 * 1024;
pub const max_stylesheets: usize = 64;

pub const RenderError = error{
    InvalidViewport,
    TooManyImages,
    OutOfMemory,
} || html_v2.tree.Error || layout_v2.LayoutError;

pub const ResourceEntry = struct {
    url: []const u8,
    bytes: []const u8,
};

pub const DecodedImage = struct {
    id: u32,
    width: u32,
    height: u32,
    pixels: []u8,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = undefined;
    }
};

pub const RenderOptions = struct {
    viewport_width: u32 = 800,
    viewport_height: u32 = 600,
    external_stylesheets: []const []const u8 = &.{},
    resources: []const ResourceEntry = &.{},
    font_bytes: ?[]const u8 = null,
    background: layout_v2.Color = layout_v2.Color.white,
    color_scheme: css_v2.ColorScheme = .light,
    max_images: usize = max_images,
    /// The element that `:focus` matches, named by an attribute only it has.
    focused: ?css_v2.Attribute = null,
};

pub const max_gradients: usize = 512;

/// Per-layout-node paint metadata not represented in `layout_v2.LayoutStyle`.
pub const NodePaintExtra = struct {
    corner_radii: gradient.CornerRadiiSpec = .{},
    gradient_index: ?u32 = null,
    has_solid_bg: bool = true,
    shadows: effects.ShadowSlice = .{},
    border_styles: effects.BorderEdgeStyles = .{},
    border_widths: effects.BorderWidths = .{},
    border_colors: effects.BorderColors = .{},
    outline: effects.OutlineSpec = .{},
    transforms: transform.TransformList = .{},
    transform_origin: transform.TransformOrigin = .{},
    mix_blend_mode: compositing.MixBlendMode = .normal,
    isolation_isolate: bool = false,
    filters: compositing.FilterList = .{},
    image_rendering: compositing.ImageRendering = .auto,
    object_fit: compositing.ObjectFit = .fill,
    object_position: compositing.Position2D = compositing.Position2D.center,
    bg_image: compositing.BackgroundImageSpec = .{},
    text_decoration: compositing.TextDecoration = .{},
    text_shadows: compositing.TextShadowSlice = .{},
    text_overflow: compositing.TextOverflow = .clip,
    color_scheme: css_v2.ColorScheme = .light,
};

pub const PageContext = struct {
    allocator: std.mem.Allocator,
    doc: html_v2.Document,
    tree: layout_v2.LayoutTree,
    display_list: layout_v2.DisplayList,
    render_list: stacking.RenderDisplayList,
    images: std.ArrayList(DecodedImage) = .empty,
    layout_to_dom: std.ArrayList(html_v2.tree.NodeId) = .empty,
    node_extras: std.ArrayList(NodePaintExtra) = .empty,
    gradients: std.ArrayList(gradient.BackgroundGradient) = .empty,
    shadows: std.ArrayList(effects.BoxShadow) = .empty,
    text_shadows: std.ArrayList(compositing.TextShadow) = .empty,
    track_slices: std.ArrayList([]layout_v2.TrackSize) = .empty,
    text_arena: std.heap.ArenaAllocator,
    font: ?font_v1.Font = null,

    pub fn deinit(self: *PageContext) void {
        for (self.images.items) |*img| img.deinit(self.allocator);
        self.images.deinit(self.allocator);
        for (self.track_slices.items) |sl| self.allocator.free(sl);
        self.track_slices.deinit(self.allocator);
        self.text_shadows.deinit(self.allocator);
        self.shadows.deinit(self.allocator);
        self.gradients.deinit(self.allocator);
        self.node_extras.deinit(self.allocator);
        self.layout_to_dom.deinit(self.allocator);
        self.render_list.deinit();
        self.display_list.deinit();
        self.tree.deinit();
        self.doc.deinit();
        self.text_arena.deinit();
        self.* = undefined;
    }

    pub fn findImage(self: *const PageContext, image_id: u32) ?*const DecodedImage {
        for (self.images.items) |*img| {
            if (img.id == image_id) return img;
        }
        return null;
    }

    pub fn nodeExtra(self: *const PageContext, node_id: layout_v2.NodeId) ?*const NodePaintExtra {
        if (node_id >= self.node_extras.items.len) return null;
        return &self.node_extras.items[node_id];
    }

    pub fn getGradient(self: *const PageContext, index: u32) ?*const gradient.BackgroundGradient {
        if (index >= self.gradients.items.len) return null;
        return &self.gradients.items[index];
    }

    pub fn getShadows(self: *const PageContext, slice: effects.ShadowSlice) []const effects.BoxShadow {
        if (slice.len == 0) return &.{};
        const start: usize = slice.start;
        const end = start + slice.len;
        if (start > self.shadows.items.len or end > self.shadows.items.len) return &.{};
        return self.shadows.items[start..end];
    }

    pub fn getTextShadows(self: *const PageContext, slice: compositing.TextShadowSlice) []const compositing.TextShadow {
        if (slice.len == 0) return &.{};
        const start: usize = slice.start;
        const end = start + slice.len;
        if (start > self.text_shadows.items.len or end > self.text_shadows.items.len) return &.{};
        return self.text_shadows.items[start..end];
    }

    pub fn rebuildRenderList(self: *PageContext) layout_v2.LayoutError!void {
        try stacking.buildRenderDisplayList(&self.tree, self.node_extras.items, &self.render_list);
    }

    /// Finds the first layout node whose originating HTML element has the given `id` attribute.
    pub fn findLayoutNodeById(self: *const PageContext, elem_id: []const u8) ?layout_v2.NodeId {
        for (self.layout_to_dom.items, 0..) |dom_id, li| {
            if (dom_id == html_v2.tree.none) continue;
            if (self.doc.getAttr(dom_id, "id")) |val| {
                if (std.mem.eql(u8, val, elem_id)) return @intCast(li);
            }
        }
        return null;
    }
};

const ua_stylesheet =
    \\html, body, div, header, nav, main, section, article, aside, footer, ul, ol, li, p, h1, h2, h3, h4, h5, h6, form, figure, blockquote, pre { display: block; }
    \\head, style, script, meta, link, title, noscript, template { display: none; }
    \\body { margin: 0; color: #111111; font-size: 16px; }
    \\h1 { font-size: 32px; margin-top: 12px; margin-bottom: 12px; }
    \\h2 { font-size: 24px; margin-top: 10px; margin-bottom: 10px; }
    \\h3 { font-size: 18px; margin-top: 8px; margin-bottom: 8px; }
    \\p { margin-top: 8px; margin-bottom: 8px; }
    \\span, a, strong, b, em, i, code, small, label { display: inline; }
    \\a { color: #1a56db; }
    \\img, svg { display: inline-block; }
    \\table { display: table; }
    \\tr { display: table-row; }
    \\td, th { display: table-cell; }
    \\input, button, select, textarea { display: inline-block; box-sizing: border-box; font-size: 14px; }
    \\input, textarea, select { background-color: #ffffff; border-color: #9ca3af; border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px; padding-top: 4px; padding-bottom: 4px; padding-left: 8px; padding-right: 8px; width: 160px; height: 30px; }
    \\button { background-color: #e5e7eb; border-color: #6b7280; border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px; padding-top: 4px; padding-bottom: 4px; padding-left: 10px; padding-right: 10px; height: 30px; }
;

pub fn buildPage(
    allocator: std.mem.Allocator,
    html: []const u8,
    options: RenderOptions,
) RenderError!PageContext {
    if (options.viewport_width == 0 or options.viewport_height == 0 or
        options.viewport_width > max_viewport_dim or options.viewport_height > max_viewport_dim)
    {
        return error.InvalidViewport;
    }
    const vp_pixels: u64 = @as(u64, options.viewport_width) * @as(u64, options.viewport_height);
    if (vp_pixels > max_viewport_pixels) return error.InvalidViewport;

    const vp_w: f32 = @floatFromInt(options.viewport_width);
    const vp_h: f32 = @floatFromInt(options.viewport_height);

    var page = PageContext{
        .allocator = allocator,
        .doc = try html_v2.parse(allocator, html, .{}),
        .tree = layout_v2.LayoutTree.init(allocator, vp_w, vp_h),
        .display_list = layout_v2.DisplayList.init(allocator),
        .render_list = stacking.RenderDisplayList.init(allocator),
        .text_arena = std.heap.ArenaAllocator.init(allocator),
    };
    errdefer page.deinit();

    var css_arena = std.heap.ArenaAllocator.init(allocator);
    defer css_arena.deinit();
    const ca = css_arena.allocator();

    if (options.font_bytes) |fb| {
        page.font = font_v1.Font.parse(fb) catch null;
    }

    // 1. Parse UA, external, and inline <style> stylesheets.
    const css_limits: css_v2.Limits = .{};
    var parsed_sheets: std.ArrayList(ParsedSheet) = .empty;
    defer {
        for (parsed_sheets.items) |*ps| ps.sheet.deinit();
        parsed_sheets.deinit(allocator);
    }

    try appendStylesheet(allocator, &parsed_sheets, ua_stylesheet, .user_agent, css_limits);

    for (options.external_stylesheets) |css_text| {
        if (parsed_sheets.items.len >= max_stylesheets) break;
        try appendStylesheet(allocator, &parsed_sheets, css_text, .author, css_limits);
    }

    // Collect <style> elements from the parsed DOM (stored in css_arena so StyleSheet slices stay valid).
    for (page.doc.nodes.items) |node| {
        if (parsed_sheets.items.len >= max_stylesheets) break;
        if (node.kind != .element or !std.mem.eql(u8, node.tag, "style")) continue;
        var buf: std.ArrayList(u8) = .empty;
        var child = node.first_child;
        while (child != html_v2.tree.none) {
            const cn = page.doc.get(child);
            if (cn.kind == .text) try buf.appendSlice(ca, cn.text);
            child = cn.next_sibling;
        }
        if (buf.items.len > 0) {
            try appendStylesheet(allocator, &parsed_sheets, buf.items, .author, css_limits);
        }
    }

    var sources = try allocator.alloc(css_v2.cascade.StyleSheetSource, parsed_sheets.items.len);
    defer allocator.free(sources);
    for (parsed_sheets.items, 0..) |*ps, i| {
        sources[i] = .{ .sheet = &ps.sheet, .origin = ps.origin };
    }

    // 2. Build flat css_v2.Element table for selector matching.
    const dom_count = page.doc.nodes.items.len;
    const dom_to_elem = try ca.alloc(?usize, dom_count);
    @memset(dom_to_elem, null);

    var elem_to_dom: std.ArrayList(html_v2.tree.NodeId) = .empty;
    defer elem_to_dom.deinit(allocator);

    for (page.doc.nodes.items, 0..) |n, i| {
        if (n.kind == .element) {
            dom_to_elem[i] = elem_to_dom.items.len;
            try elem_to_dom.append(allocator, @intCast(i));
        }
    }

    const elem_count = elem_to_dom.items.len;
    const css_elems = try ca.alloc(css_v2.Element, elem_count);

    for (elem_to_dom.items, 0..) |dom_id, ei| {
        const dn = page.doc.get(dom_id);
        const css_attrs = try ca.alloc(css_v2.Attribute, dn.attrs.len);
        var id_attr: ?[]const u8 = null;
        var classes_list: std.ArrayList([]const u8) = .empty;
        var state: css_v2.ElementState = .{};

        for (dn.attrs, 0..) |a, ai| {
            css_attrs[ai] = .{ .name = a.name, .value = a.value };
            if (std.mem.eql(u8, a.name, "id")) {
                id_attr = a.value;
            } else if (std.mem.eql(u8, a.name, "class")) {
                var tok = std.mem.tokenizeAny(u8, a.value, " \t\r\n");
                while (tok.next()) |cls| {
                    try classes_list.append(ca, cls);
                }
            } else if (std.mem.eql(u8, a.name, "disabled")) {
                state.disabled = true;
            } else if (std.mem.eql(u8, a.name, "checked")) {
                state.checked = true;
            }
            if (options.focused) |f| {
                if (std.mem.eql(u8, a.name, f.name) and std.mem.eql(u8, a.value, f.value)) state.focus = true;
            }
        }

        const parent_ei: ?usize = if (dn.parent != html_v2.tree.none) dom_to_elem[dn.parent] else null;
        var prev_ei: ?usize = null;
        var p_cur = dn.prev_sibling;
        while (p_cur != html_v2.tree.none) {
            if (dom_to_elem[p_cur]) |pei| {
                prev_ei = pei;
                break;
            }
            p_cur = page.doc.get(p_cur).prev_sibling;
        }
        var next_ei: ?usize = null;
        var n_cur = dn.next_sibling;
        while (n_cur != html_v2.tree.none) {
            if (dom_to_elem[n_cur]) |nei| {
                next_ei = nei;
                break;
            }
            n_cur = page.doc.get(n_cur).next_sibling;
        }

        css_elems[ei] = .{
            .tag = dn.tag,
            .id = id_attr,
            .classes = classes_list.items,
            .attrs = css_attrs,
            .state = state,
            .parent = parent_ei,
            .prev_sibling = prev_ei,
            .next_sibling = next_ei,
        };
    }

    // 3. Compute cascaded styles top-down.
    const computed = try allocator.alloc(?css_v2.ComputedStyle, elem_count);
    @memset(computed, null);
    defer {
        for (computed) |*opt| {
            if (opt.*) |*cs| cs.deinit();
        }
        allocator.free(computed);
    }

    const media_ctx: css_v2.MediaContext = .{
        .viewport_width = vp_w,
        .viewport_height = vp_h,
        .color_scheme = options.color_scheme,
    };

    for (elem_to_dom.items, 0..) |dom_id, ei| {
        const parent_style: ?*const css_v2.ComputedStyle = if (css_elems[ei].parent) |pei|
            if (computed[pei]) |*ps| ps else null
        else
            null;
        const inline_style = page.doc.getAttr(dom_id, "style");
        computed[ei] = css_v2.cascade.computeElementStyle(
            allocator,
            css_elems,
            ei,
            sources,
            inline_style,
            parent_style,
            media_ctx,
            css_limits,
        ) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => css_v2.ComputedStyle.init(allocator),
        };
    }

    // 4. Build layout_v2.LayoutTree from body (or root document).
    const body_dom: html_v2.tree.NodeId = if (page.doc.body_id != html_v2.tree.none)
        page.doc.body_id
    else if (page.doc.html_id != html_v2.tree.none)
        page.doc.html_id
    else
        page.doc.root;

    var root_style: layout_v2.LayoutStyle = .{
        .display = .block,
        .width = .{ .px = vp_w },
        .min_height = .{ .px = vp_h },
        .background_color = options.background,
    };
    var root_extra: NodePaintExtra = .{ .color_scheme = options.color_scheme };
    if (page.doc.html_id != html_v2.tree.none and page.doc.html_id != body_dom and page.doc.html_id < dom_count) {
        if (dom_to_elem[page.doc.html_id]) |hei| {
            if (computed[hei]) |*hcs| {
                root_extra.color_scheme = resolveEffectiveColorScheme(
                    hcs.get("color-scheme"),
                    options.color_scheme,
                    options.color_scheme,
                );
            }
        }
    }
    if (body_dom < dom_count) {
        if (dom_to_elem[body_dom]) |bei| {
            if (computed[bei]) |*bcs| {
                const mapped = try mapComputedStyle(&page, options, bcs, 16.0, true, vp_w, vp_h, root_extra);
                root_style = mapped.style;
                root_extra = mapped.extra;
                if (root_style.width == .auto) root_style.width = .{ .px = vp_w };
                if (root_style.min_height == .auto and root_style.height == .auto) {
                    root_style.min_height = .{ .px = vp_h };
                }
                if (!root_style.background_color.isVisible()) {
                    root_style.background_color = options.background;
                    root_extra.has_solid_bg = true;
                }
            }
        }
    }

    const root_layout_id = try page.tree.addNode(.document, root_style);
    try appendNodeMeta(&page, body_dom, root_extra);

    var ctx = BuildCtx{
        .page = &page,
        .dom_to_elem = dom_to_elem,
        .computed = computed,
        .options = options,
        .vp_w = vp_w,
        .vp_h = vp_h,
    };

    var child = page.doc.get(body_dom).first_child;
    while (child != html_v2.tree.none) {
        try ctx.buildSubtree(child, root_layout_id, root_style, root_extra, 0);
        child = page.doc.get(child).next_sibling;
    }

    // 5. Run layout & emit DisplayList + stacking-ordered RenderDisplayList.
    const fb_measurer: layout_v2.FallbackMeasurer = .{ .advance_ratio = 0.6 };
    const measurer: layout_v2.TextMeasurer = if (page.font) |*f|
        layout_v2.fontV1Measurer(font_v1.Font, font_v1.measureText, f)
    else
        fb_measurer.measurer();

    try layout_v2.layoutTree(&page.tree, measurer);
    try layout_v2.buildDisplayList(&page.tree, &page.display_list);
    try page.rebuildRenderList();

    return page;
}

/// What a password field shows for each character.
pub const password_bullet: u21 = 0x2022;

fn bullets(arena: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error![]const u8 {
    var count: usize = 0;
    for (value) |c| count += @intFromBool(c & 0xc0 != 0x80);
    const out = try arena.alloc([3]u8, count);
    @memset(out, std.unicode.utf8EncodeComptime(password_bullet));
    return std.mem.sliceAsBytes(out);
}

const BuildCtx = struct {
    page: *PageContext,
    dom_to_elem: []const ?usize,
    computed: []const ?css_v2.ComputedStyle,
    options: RenderOptions,
    vp_w: f32,
    vp_h: f32,

    fn buildSubtree(
        self: *BuildCtx,
        dom_id: html_v2.tree.NodeId,
        parent_layout: layout_v2.NodeId,
        parent_style: layout_v2.LayoutStyle,
        parent_extra: NodePaintExtra,
        depth: usize,
    ) RenderError!void {
        if (depth >= layout_v2.box.max_depth) return;
        const dn = self.page.doc.get(dom_id);

        switch (dn.kind) {
            .text => {
                if (isAllWhitespace(dn.text)) return;
                var ts = parent_style;
                ts.display = .inline_flow;
                ts.background_color = layout_v2.Color.transparent;
                ts.border_color = layout_v2.Color.transparent;
                ts.border = .{};
                ts.padding = .{};
                ts.margin = .{};
                ts.width = .auto;
                ts.height = .auto;
                ts.min_width = .auto;
                ts.max_width = .auto;
                ts.min_height = .auto;
                ts.max_height = .auto;
                ts.position = .static;
                ts.float = .none;
                ts.z_index = null;
                ts.opacity = 1.0;
                const tid = try self.page.tree.addText(dn.text, ts);
                const text_extra: NodePaintExtra = .{
                    .text_decoration = parent_extra.text_decoration,
                    .text_shadows = parent_extra.text_shadows,
                };
                try appendNodeMeta(self.page, dom_id, text_extra);
                self.page.tree.nodes.items[tid].interactive = self.page.tree.nodes.items[parent_layout].interactive;
                try self.page.tree.appendChild(parent_layout, tid);
                return;
            },
            .element => {},
            else => return,
        }

        if (isSkippedTag(dn.tag)) return;

        const ei = self.dom_to_elem[dom_id] orelse return;
        const cs_ptr: ?*const css_v2.ComputedStyle = if (self.computed[ei]) |*cs| cs else null;
        const mapped = if (cs_ptr) |cs|
            try mapComputedStyle(self.page, self.options, cs, parent_style.font_size, parent_style.pointer_events, self.vp_w, self.vp_h, parent_extra)
        else
            MappedStyle{};
        const style = mapped.style;
        const extra = mapped.extra;

        if (style.display == .none) return;

        // Inline <svg>: serialize subtree and rasterize via svg_v1.
        if (std.mem.eql(u8, dn.tag, "svg")) {
            try self.buildSvgElement(dom_id, parent_layout, style, extra);
            return;
        }

        // Replaced <img>: decode from data: URI or preloaded resource map.
        if (std.mem.eql(u8, dn.tag, "img")) {
            try self.buildImgElement(dom_id, parent_layout, style, extra);
            return;
        }

        const is_interactive = std.mem.eql(u8, dn.tag, "a") or
            std.mem.eql(u8, dn.tag, "input") or
            std.mem.eql(u8, dn.tag, "button") or
            std.mem.eql(u8, dn.tag, "select") or
            std.mem.eql(u8, dn.tag, "textarea") or
            self.page.doc.hasAttr(dom_id, "onclick") or
            self.page.doc.hasAttr(dom_id, "tabindex");

        const lid = try self.page.tree.addNode(.element, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.tree.nodes.items[lid].interactive = is_interactive;
        try self.page.tree.appendChild(parent_layout, lid);

        // Form controls (<input>) carry display text in value/placeholder attributes.
        if (std.mem.eql(u8, dn.tag, "input")) {
            const value = self.page.doc.getAttr(dom_id, "value");
            const is_password = std.ascii.eqlIgnoreCase(self.page.doc.getAttr(dom_id, "type") orelse "", "password");
            const label = if (value != null and is_password)
                try bullets(self.page.text_arena.allocator(), value.?)
            else
                value orelse self.page.doc.getAttr(dom_id, "placeholder") orelse "";
            if (label.len > 0) {
                var ts = style;
                ts.display = .inline_flow;
                ts.background_color = layout_v2.Color.transparent;
                ts.border_color = layout_v2.Color.transparent;
                ts.border = .{};
                ts.padding = .{};
                ts.margin = .{};
                ts.width = .auto;
                ts.height = .auto;
                ts.position = .static;
                ts.float = .none;
                ts.z_index = null;
                ts.opacity = 1.0;
                const tid = try self.page.tree.addText(label, ts);
                try appendNodeMeta(self.page, dom_id, .{
                    .text_decoration = extra.text_decoration,
                    .text_shadows = extra.text_shadows,
                });
                self.page.tree.nodes.items[tid].interactive = true;
                try self.page.tree.appendChild(lid, tid);
            }
            return;
        }

        var child = dn.first_child;
        while (child != html_v2.tree.none) {
            try self.buildSubtree(child, lid, style, extra, depth + 1);
            child = self.page.doc.get(child).next_sibling;
        }
    }

    fn buildImgElement(
        self: *BuildCtx,
        dom_id: html_v2.tree.NodeId,
        parent_layout: layout_v2.NodeId,
        in_style: layout_v2.LayoutStyle,
        extra: NodePaintExtra,
    ) RenderError!void {
        var style = in_style;
        const attr_w = parseAttrFloat(self.page.doc.getAttr(dom_id, "width"));
        const attr_h = parseAttrFloat(self.page.doc.getAttr(dom_id, "height"));
        if (style.width == .auto) {
            if (attr_w) |w| style.width = .{ .px = w };
        }
        if (style.height == .auto) {
            if (attr_h) |h| style.height = .{ .px = h };
        }

        var img_id: u32 = 0;
        var iw: f32 = attr_w orelse 0;
        var ih: f32 = attr_h orelse 0;

        if (self.page.doc.getAttr(dom_id, "src")) |src| {
            if (try loadImageFromSrc(self.page, self.options, src, attr_w, attr_h)) |decoded| {
                img_id = decoded.id;
                iw = @floatFromInt(decoded.width);
                ih = @floatFromInt(decoded.height);
            }
        }

        const lid = try self.page.tree.addImage(img_id, iw, ih, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.tree.nodes.items[lid].interactive = self.page.tree.nodes.items[parent_layout].interactive;
        try self.page.tree.appendChild(parent_layout, lid);
    }

    fn buildSvgElement(
        self: *BuildCtx,
        dom_id: html_v2.tree.NodeId,
        parent_layout: layout_v2.NodeId,
        in_style: layout_v2.LayoutStyle,
        extra: NodePaintExtra,
    ) RenderError!void {
        const style = in_style;
        const attr_w = parseAttrFloat(self.page.doc.getAttr(dom_id, "width"));
        const attr_h = parseAttrFloat(self.page.doc.getAttr(dom_id, "height"));
        const opt_w: ?u32 = resolveOptionalU32(style.width, attr_w);
        const opt_h: ?u32 = resolveOptionalU32(style.height, attr_h);

        var xml_buf: std.ArrayList(u8) = .empty;
        defer xml_buf.deinit(self.page.allocator);
        try serializeDomToXml(self.page.allocator, &self.page.doc, dom_id, &xml_buf, 0);

        var img_id: u32 = 0;
        var iw: f32 = attr_w orelse 32;
        var ih: f32 = attr_h orelse 32;

        if (xml_buf.items.len > 0 and self.page.images.items.len < self.options.max_images) {
            const svg_img_opt = svg_v1.renderSvg(self.page.allocator, xml_buf.items, opt_w, opt_h, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
            if (svg_img_opt) |svg_img| {
                const next_id: u32 = @intCast(self.page.images.items.len + 1);
                errdefer self.page.allocator.free(svg_img.pixels);
                try self.page.images.append(self.page.allocator, .{
                    .id = next_id,
                    .width = svg_img.width,
                    .height = svg_img.height,
                    .pixels = svg_img.pixels,
                });
                img_id = next_id;
                iw = @floatFromInt(svg_img.width);
                ih = @floatFromInt(svg_img.height);
            }
        }

        const lid = try self.page.tree.addImage(img_id, iw, ih, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.tree.nodes.items[lid].interactive = self.page.tree.nodes.items[parent_layout].interactive;
        try self.page.tree.appendChild(parent_layout, lid);
    }
};

fn loadImageFromSrc(
    page: *PageContext,
    options: RenderOptions,
    src: []const u8,
    hint_w: ?f32,
    hint_h: ?f32,
) RenderError!?DecodedImage {
    if (page.images.items.len >= options.max_images) return null;

    const trimmed = std.mem.trim(u8, src, " \t\r\n");
    if (trimmed.len == 0) return null;

    const opt_w: ?u32 = if (hint_w) |w| if (w >= 1 and w <= 4096) @intFromFloat(@round(w)) else null else null;
    const opt_h: ?u32 = if (hint_h) |h| if (h >= 1 and h <= 4096) @intFromFloat(@round(h)) else null else null;

    if (std.ascii.startsWithIgnoreCase(trimmed, "data:")) {
        // Support data:image/svg+xml and data:image/png|jpeg|... via svg_v1 / media_v1.
        const surf_opt = media_v1.decodeDataUri(page.allocator, trimmed, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        if (surf_opt) |surf| {
            const next_id: u32 = @intCast(page.images.items.len + 1);
            errdefer page.allocator.free(surf.pixels);
            const rec = DecodedImage{
                .id = next_id,
                .width = surf.width,
                .height = surf.height,
                .pixels = surf.pixels,
            };
            try page.images.append(page.allocator, rec);
            return rec;
        }
        return null;
    }

    // Look up in preloaded resource map.
    for (options.resources) |entry| {
        if (!std.mem.eql(u8, entry.url, trimmed)) continue;
        const bytes = std.mem.trimStart(u8, entry.bytes, " \t\r\n");
        if (std.mem.startsWith(u8, bytes, "<svg") or std.mem.startsWith(u8, bytes, "<?xml")) {
            const svg_img_opt = svg_v1.renderSvg(page.allocator, entry.bytes, opt_w, opt_h, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
            if (svg_img_opt) |svg_img| {
                const next_id: u32 = @intCast(page.images.items.len + 1);
                errdefer page.allocator.free(svg_img.pixels);
                const rec = DecodedImage{
                    .id = next_id,
                    .width = svg_img.width,
                    .height = svg_img.height,
                    .pixels = svg_img.pixels,
                };
                try page.images.append(page.allocator, rec);
                return rec;
            }
        } else {
            const surf_opt = media_v1.decodeImage(page.allocator, entry.bytes, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
            if (surf_opt) |surf| {
                const next_id: u32 = @intCast(page.images.items.len + 1);
                errdefer page.allocator.free(surf.pixels);
                const rec = DecodedImage{
                    .id = next_id,
                    .width = surf.width,
                    .height = surf.height,
                    .pixels = surf.pixels,
                };
                try page.images.append(page.allocator, rec);
                return rec;
            }
        }
        break;
    }
    return null;
}

const ParsedSheet = struct {
    sheet: css_v2.StyleSheet,
    origin: css_v2.Origin,
};

fn appendStylesheet(
    allocator: std.mem.Allocator,
    sheets: *std.ArrayList(ParsedSheet),
    css_text: []const u8,
    origin: css_v2.Origin,
    limits: css_v2.Limits,
) RenderError!void {
    const sh = css_v2.parser.parseStylesheet(allocator, css_text, limits) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return,
    };
    errdefer {
        var mut_sh = sh;
        mut_sh.deinit();
    }
    try sheets.append(allocator, .{ .sheet = sh, .origin = origin });
}

const MappedStyle = struct {
    style: layout_v2.LayoutStyle = .{},
    extra: NodePaintExtra = .{},
};

fn appendNodeMeta(page: *PageContext, dom_id: html_v2.tree.NodeId, extra: NodePaintExtra) RenderError!void {
    try page.layout_to_dom.append(page.allocator, dom_id);
    try page.node_extras.append(page.allocator, extra);
}

fn mapComputedStyle(
    page: *PageContext,
    options: RenderOptions,
    cs: *const css_v2.ComputedStyle,
    parent_font_size: f32,
    parent_pointer_events: bool,
    vp_w: f32,
    vp_h: f32,
    parent_extra: NodePaintExtra,
) RenderError!MappedStyle {
    var out: layout_v2.LayoutStyle = .{};
    out.pointer_events = parent_pointer_events;
    var extra: NodePaintExtra = .{};

    // Propagate inheritable text paint extras and resolve effective CSS `color-scheme`.
    extra.text_shadows = parent_extra.text_shadows;
    extra.text_decoration = parent_extra.text_decoration;
    extra.color_scheme = resolveEffectiveColorScheme(
        cs.get("color-scheme"),
        parent_extra.color_scheme,
        options.color_scheme,
    );
    const scheme = extra.color_scheme;

    // Font size first so `em` resolves accurately.
    const base_ctx: css_v2.LengthContext = .{
        .em_px = parent_font_size,
        .rem_px = 16.0,
        .viewport_width = vp_w,
        .viewport_height = vp_h,
        .percent_base = parent_font_size,
    };
    if (cs.getLengthPx("font-size", base_ctx)) |fs| {
        if (fs > 0 and std.math.isFinite(fs)) out.font_size = fs;
    } else {
        out.font_size = parent_font_size;
    }

    const len_ctx: css_v2.LengthContext = .{
        .em_px = out.font_size,
        .rem_px = 16.0,
        .viewport_width = vp_w,
        .viewport_height = vp_h,
        .percent_base = vp_w,
    };

    if (cs.get("display")) |d| {
        out.display = parseDisplay(d);
    }
    if (cs.get("box-sizing")) |bs| {
        if (std.ascii.eqlIgnoreCase(bs, "border-box")) out.box_sizing = .border_box;
    }
    if (cs.get("position")) |p| {
        out.position = parsePosition(p);
    }
    if (cs.get("float")) |fl| {
        out.float = parseFloat(fl);
    }
    if (cs.get("clear")) |cl| {
        out.clear = parseClear(cl);
    }
    if (cs.get("white-space")) |ws| {
        out.white_space = parseWhiteSpace(ws);
    }
    if (cs.get("overflow")) |ov| {
        const o = parseOverflow(ov);
        out.overflow_x = o;
        out.overflow_y = o;
    }
    if (cs.get("overflow-x")) |ov| out.overflow_x = parseOverflow(ov);
    if (cs.get("overflow-y")) |ov| out.overflow_y = parseOverflow(ov);

    if (cs.get("z-index")) |z| {
        if (std.fmt.parseInt(i32, css_v2.parser.trimCss(z), 10)) |zi| {
            out.z_index = zi;
        } else |_| {}
    }
    if (cs.get("opacity")) |op| {
        if (std.fmt.parseFloat(f32, css_v2.parser.trimCss(op))) |f| {
            if (std.math.isFinite(f)) out.opacity = std.math.clamp(f, 0.0, 1.0);
        } else |_| {}
    }
    if (cs.get("visibility")) |vis| {
        const tv = css_v2.parser.trimCss(vis);
        if (std.ascii.eqlIgnoreCase(tv, "hidden") or std.ascii.eqlIgnoreCase(tv, "collapse")) {
            out.visible = false;
        } else if (std.ascii.eqlIgnoreCase(tv, "visible")) {
            out.visible = true;
        }
    }
    if (cs.get("pointer-events")) |pe| {
        const tpe = css_v2.parser.trimCss(pe);
        if (std.ascii.eqlIgnoreCase(tpe, "none")) {
            out.pointer_events = false;
        } else if (std.ascii.eqlIgnoreCase(tpe, "inherit")) {
            out.pointer_events = parent_pointer_events;
        } else if (std.ascii.eqlIgnoreCase(tpe, "auto") or
            std.ascii.eqlIgnoreCase(tpe, "all") or
            std.ascii.eqlIgnoreCase(tpe, "visible") or
            std.ascii.eqlIgnoreCase(tpe, "visiblepainted") or
            std.ascii.eqlIgnoreCase(tpe, "visiblefill") or
            std.ascii.eqlIgnoreCase(tpe, "visiblestroke") or
            std.ascii.eqlIgnoreCase(tpe, "painted") or
            std.ascii.eqlIgnoreCase(tpe, "fill") or
            std.ascii.eqlIgnoreCase(tpe, "stroke"))
        {
            out.pointer_events = true;
        }
    }

    // 2D CSS transforms & transform-origin.
    if (cs.get("transform")) |tr| {
        extra.transforms = transform.parseTransform(tr, len_ctx);
    }
    if (cs.get("transform-origin")) |to| {
        extra.transform_origin = transform.parseTransformOrigin(to, len_ctx);
    }

    // Blend modes, isolation, and CSS filters.
    if (cs.get("mix-blend-mode")) |mbm| {
        extra.mix_blend_mode = compositing.parseMixBlendMode(mbm);
    }
    if (cs.get("isolation")) |iso| {
        if (std.ascii.eqlIgnoreCase(css_v2.parser.trimCss(iso), "isolate")) {
            extra.isolation_isolate = true;
        }
    }

    if (cs.get("width")) |v| out.width = parseLayoutLength(v, len_ctx);
    if (cs.get("height")) |v| out.height = parseLayoutLength(v, len_ctx);
    if (cs.get("min-width")) |v| out.min_width = parseLayoutLength(v, len_ctx);
    if (cs.get("max-width")) |v| out.max_width = parseLayoutLength(v, len_ctx);
    if (cs.get("min-height")) |v| out.min_height = parseLayoutLength(v, len_ctx);
    if (cs.get("max-height")) |v| out.max_height = parseLayoutLength(v, len_ctx);

    if (cs.get("top")) |v| out.top = parseLayoutLength(v, len_ctx);
    if (cs.get("right")) |v| out.right = parseLayoutLength(v, len_ctx);
    if (cs.get("bottom")) |v| out.bottom = parseLayoutLength(v, len_ctx);
    if (cs.get("left")) |v| out.left = parseLayoutLength(v, len_ctx);

    out.margin = .{
        .top = getEdgePx(cs, "margin-top", len_ctx),
        .right = getEdgePx(cs, "margin-right", len_ctx),
        .bottom = getEdgePx(cs, "margin-bottom", len_ctx),
        .left = getEdgePx(cs, "margin-left", len_ctx),
    };
    out.padding = .{
        .top = @max(0.0, getEdgePx(cs, "padding-top", len_ctx)),
        .right = @max(0.0, getEdgePx(cs, "padding-right", len_ctx)),
        .bottom = @max(0.0, getEdgePx(cs, "padding-bottom", len_ctx)),
        .left = @max(0.0, getEdgePx(cs, "padding-left", len_ctx)),
    };
    extra.border_styles = extractBorderStyles(cs);
    const bw_fallback = if (cs.get("border-width")) |bw|
        effects.parseBorderWidthShorthand(bw, len_ctx) orelse effects.BorderWidths{}
    else
        effects.BorderWidths{};
    const raw_bt = getBorderEdgePx(cs, "border-top-width", bw_fallback.top, len_ctx);
    const raw_br = getBorderEdgePx(cs, "border-right-width", bw_fallback.right, len_ctx);
    const raw_bb = getBorderEdgePx(cs, "border-bottom-width", bw_fallback.bottom, len_ctx);
    const raw_bl = getBorderEdgePx(cs, "border-left-width", bw_fallback.left, len_ctx);
    out.border = .{
        .top = if (extra.border_styles.top.isVisible()) raw_bt else 0.0,
        .right = if (extra.border_styles.right.isVisible()) raw_br else 0.0,
        .bottom = if (extra.border_styles.bottom.isVisible()) raw_bb else 0.0,
        .left = if (extra.border_styles.left.isVisible()) raw_bl else 0.0,
    };
    extra.border_widths = .{
        .top = out.border.top,
        .right = out.border.right,
        .bottom = out.border.bottom,
        .left = out.border.left,
    };
    extra.corner_radii = extractCornerRadii(cs, len_ctx);
    out.border_radius = extra.corner_radii.maxPxHint();

    if (cs.get("line-height")) |lh_str| {
        if (css_v2.values.parseLength(lh_str)) |lh_len| {
            out.line_height = lh_len.toPx(len_ctx);
        } else if (std.fmt.parseFloat(f32, css_v2.parser.trimCss(lh_str))) |mult| {
            if (std.math.isFinite(mult) and mult > 0) out.line_height = mult * out.font_size;
        } else |_| {}
    }

    if (cs.get("text-align")) |ta| {
        if (std.ascii.eqlIgnoreCase(ta, "center")) out.text_align = .center else if (std.ascii.eqlIgnoreCase(ta, "right") or std.ascii.eqlIgnoreCase(ta, "end")) out.text_align = .right else out.text_align = .left;
    }
    if (cs.get("vertical-align")) |va| {
        if (std.ascii.eqlIgnoreCase(va, "middle")) out.vertical_align = .middle else if (std.ascii.eqlIgnoreCase(va, "top")) out.vertical_align = .top else if (std.ascii.eqlIgnoreCase(va, "bottom")) out.vertical_align = .bottom else out.vertical_align = .baseline;
    }

    if (cs.getColorForScheme("color", scheme)) |cv| {
        out.color = resolveColorValue(cv, layout_v2.Color.black);
    }

    // Parse filter after `color` so `drop-shadow` defaults to `currentColor`.
    if (cs.get("filter")) |flt| {
        extra.filters = compositing.parseFilterWithScheme(flt, out.color, len_ctx, scheme);
    }

    // Image surface options.
    if (cs.get("image-rendering")) |ir| {
        extra.image_rendering = compositing.parseImageRendering(ir);
    }
    if (cs.get("object-fit")) |of| {
        extra.object_fit = compositing.parseObjectFit(of);
    }
    if (cs.get("object-position")) |op| {
        extra.object_position = compositing.parsePosition2D(op, len_ctx, compositing.Position2D.center);
    }

    // Text polish: text-decoration, text-shadow, text-overflow.
    if (cs.get("text-decoration")) |td| {
        extra.text_decoration = compositing.parseTextDecorationWithScheme(td, out.color, len_ctx, extra.text_decoration, scheme);
    }
    if (cs.get("text-decoration-line")) |tdl| {
        extra.text_decoration = compositing.parseTextDecorationWithScheme(tdl, out.color, len_ctx, extra.text_decoration, scheme);
    }
    if (cs.getColorForScheme("text-decoration-color", scheme)) |tdc| {
        extra.text_decoration.color = resolveColorValue(tdc, out.color);
    }
    if (cs.getLengthPx("text-decoration-thickness", len_ctx)) |tdt| {
        if (std.math.isFinite(tdt) and tdt > 0.0) {
            extra.text_decoration.thickness = std.math.clamp(tdt, 0.5, 32.0);
        }
    }
    if (cs.get("text-shadow")) |ts_raw| {
        const trimmed_ts = css_v2.parser.trimCss(ts_raw);
        if (std.ascii.eqlIgnoreCase(trimmed_ts, "none")) {
            extra.text_shadows = .{};
        } else {
            var tsh_buf: [compositing.max_text_shadows_per_node]compositing.TextShadow = undefined;
            const tsh_count = compositing.parseTextShadowWithScheme(trimmed_ts, out.color, len_ctx, &tsh_buf, scheme);
            if (tsh_count > 0 and page.text_shadows.items.len + tsh_count <= compositing.max_text_shadows_total) {
                const start_idx: u32 = @intCast(page.text_shadows.items.len);
                try page.text_shadows.appendSlice(page.allocator, tsh_buf[0..tsh_count]);
                extra.text_shadows = .{ .start = start_idx, .len = @intCast(tsh_count) };
            }
        }
    }
    if (cs.get("text-overflow")) |tov| {
        extra.text_overflow = compositing.parseTextOverflow(tov);
    }

    if (cs.getColorForScheme("background-color", scheme)) |cv| {
        out.background_color = resolveColorValue(cv, out.color);
    }
    if (cs.get("background-image") orelse cs.get("background")) |bg_raw| {
        if (gradient.parseBackgroundGradientWithScheme(bg_raw, out.color, len_ctx, scheme)) |grad| {
            if (page.gradients.items.len < max_gradients) {
                const gi: u32 = @intCast(page.gradients.items.len);
                try page.gradients.append(page.allocator, grad);
                extra.gradient_index = gi;
                if (!out.background_color.isVisible()) {
                    // Emit a background display command at the exact stacking slot
                    // while skipping solid fill in raster.zig.
                    extra.has_solid_bg = false;
                    out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
                }
            }
        } else if (compositing.extractCssUrl(bg_raw)) |bg_url| {
            if (try loadImageFromSrc(page, options, bg_url, null, null)) |decoded| {
                extra.bg_image.image_id = decoded.id;
                if (!out.background_color.isVisible()) {
                    extra.has_solid_bg = false;
                    out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
                }
            }
        }
    }
    if (cs.get("background-repeat")) |br| {
        extra.bg_image.repeat = compositing.parseBackgroundRepeat(br);
    }
    if (cs.get("background-size")) |bs| {
        extra.bg_image.size = compositing.parseBackgroundSize(bs, len_ctx);
    }
    if (cs.get("background-position")) |bp| {
        extra.bg_image.position = compositing.parsePosition2D(bp, len_ctx, compositing.Position2D.top_left);
    }

    if (cs.get("box-shadow")) |bs_raw| {
        var sh_buf: [effects.max_shadows_per_node]effects.BoxShadow = undefined;
        const sh_count = effects.parseBoxShadowWithScheme(bs_raw, out.color, len_ctx, &sh_buf, scheme);
        if (sh_count > 0 and page.shadows.items.len + sh_count <= effects.max_shadow_layers_total) {
            const start_idx: u32 = @intCast(page.shadows.items.len);
            try page.shadows.appendSlice(page.allocator, sh_buf[0..sh_count]);
            extra.shadows = .{ .start = start_idx, .len = @intCast(sh_count) };
            if (!out.background_color.isVisible()) {
                extra.has_solid_bg = false;
                out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
            }
        }
    }
    if (cs.getColorForScheme("border-color", scheme) orelse cs.getColorForScheme("border-top-color", scheme)) |cv| {
        out.border_color = resolveColorValue(cv, out.color);
    }
    if (cs.getColorForScheme("border-top-color", scheme)) |cv| extra.border_colors.top = resolveColorValue(cv, out.color);
    if (cs.getColorForScheme("border-right-color", scheme)) |cv| extra.border_colors.right = resolveColorValue(cv, out.color);
    if (cs.getColorForScheme("border-bottom-color", scheme)) |cv| extra.border_colors.bottom = resolveColorValue(cv, out.color);
    if (cs.getColorForScheme("border-left-color", scheme)) |cv| extra.border_colors.left = resolveColorValue(cv, out.color);

    // CSS outline shorthand + longhands (non-layout-affecting, painted outside border box).
    if (cs.get("outline")) |ol_raw| {
        if (effects.parseOutlineShorthandWithScheme(ol_raw, out.color, len_ctx, scheme)) |parsed| {
            extra.outline = parsed;
        }
    }
    if (cs.get("outline-style")) |os_raw| {
        const tos = css_v2.parser.trimCss(os_raw);
        if (std.ascii.eqlIgnoreCase(tos, "auto")) {
            extra.outline.style = .solid;
        } else if (effects.parseBorderLineStyle(tos)) |st| {
            extra.outline.style = st;
        }
    }
    if (cs.get("outline-width")) |ow_raw| {
        if (effects.parseBorderWidthToken(ow_raw, len_ctx)) |w| {
            extra.outline.width = std.math.clamp(w, 0.0, effects.max_outline_width_px);
        }
    }
    if (cs.getColorForScheme("outline-color", scheme)) |cv| {
        extra.outline.color = resolveColorValue(cv, out.color);
    } else if (cs.get("outline-color")) |oc_raw| {
        if (std.ascii.eqlIgnoreCase(css_v2.parser.trimCss(oc_raw), "invert")) {
            extra.outline.color = out.color;
        }
    }
    if (cs.get("outline-offset")) |oo_raw| {
        if (effects.parseOutlineOffset(oo_raw, len_ctx)) |off| {
            extra.outline.offset = off;
        }
    }

    if (cs.get("flex-direction")) |fd| out.flex_direction = parseFlexDirection(fd);
    if (cs.get("flex-wrap")) |fw| {
        if (std.ascii.eqlIgnoreCase(fw, "wrap")) out.flex_wrap = .wrap;
    }
    if (cs.get("justify-content")) |jc| out.justify_content = parseJustifyContent(jc);
    if (cs.get("align-items")) |ai| out.align_items = parseAlignItems(ai);
    if (cs.get("align-self")) |as| out.align_self = parseAlignSelf(as);
    if (cs.get("flex-grow")) |fg| {
        if (std.fmt.parseFloat(f32, css_v2.parser.trimCss(fg))) |f| {
            if (std.math.isFinite(f) and f >= 0) out.flex_grow = f;
        } else |_| {}
    }
    if (cs.get("flex-shrink")) |fs_s| {
        if (std.fmt.parseFloat(f32, css_v2.parser.trimCss(fs_s))) |f| {
            if (std.math.isFinite(f) and f >= 0) out.flex_shrink = f;
        } else |_| {}
    }
    if (cs.get("flex-basis")) |fb| out.flex_basis = parseLayoutLength(fb, len_ctx);
    if (cs.get("order")) |ord| {
        if (std.fmt.parseInt(i32, css_v2.parser.trimCss(ord), 10)) |o| out.order = o else |_| {}
    }

    if (cs.getLengthPx("gap", len_ctx)) |g| {
        out.row_gap = @max(0.0, g);
        out.column_gap = @max(0.0, g);
    }
    if (cs.getLengthPx("row-gap", len_ctx)) |rg| out.row_gap = @max(0.0, rg);
    if (cs.getLengthPx("column-gap", len_ctx)) |cg| out.column_gap = @max(0.0, cg);

    if (cs.get("grid-template-columns")) |gtc| {
        const tracks = layout_v2.parseTrackList(page.allocator, gtc) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        if (tracks) |tr| {
            errdefer page.allocator.free(tr);
            try page.track_slices.append(page.allocator, tr);
            out.grid_template_columns = tr;
        }
    }
    if (cs.get("grid-template-rows")) |gtr| {
        const tracks = layout_v2.parseTrackList(page.allocator, gtr) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        if (tracks) |tr| {
            errdefer page.allocator.free(tr);
            try page.track_slices.append(page.allocator, tr);
            out.grid_template_rows = tr;
        }
    }
    if (cs.get("grid-column")) |gc| {
        const parsed = parseGridPlacement(gc);
        out.grid_column_start = parsed.start;
        out.grid_column_span = parsed.span;
    }
    if (cs.get("grid-row")) |gr| {
        const parsed = parseGridPlacement(gr);
        out.grid_row_start = parsed.start;
        out.grid_row_span = parsed.span;
    }

    return .{ .style = out, .extra = extra };
}

fn extractCornerRadii(cs: *const css_v2.ComputedStyle, len_ctx: css_v2.LengthContext) gradient.CornerRadiiSpec {
    var radii: gradient.CornerRadiiSpec = .{};
    var has_longhand = false;
    if (cs.get("border-top-left-radius")) |v| {
        radii.tl = gradient.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (cs.get("border-top-right-radius")) |v| {
        radii.tr = gradient.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (cs.get("border-bottom-right-radius")) |v| {
        radii.br = gradient.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (cs.get("border-bottom-left-radius")) |v| {
        radii.bl = gradient.parseCornerRadiusValue(v, len_ctx);
        has_longhand = true;
    }
    if (!has_longhand) {
        if (cs.get("border-radius")) |sh| {
            radii = gradient.parseBorderRadiusShorthand(sh, len_ctx);
        }
    }
    return radii;
}

fn extractBorderStyles(cs: *const css_v2.ComputedStyle) effects.BorderEdgeStyles {
    var styles: effects.BorderEdgeStyles = .{};
    if (cs.get("border-style")) |sh| {
        if (effects.parseBorderStyleShorthand(sh)) |parsed| {
            styles = parsed;
        }
    }
    if (cs.get("border-top-style")) |v| {
        if (effects.parseBorderLineStyle(v)) |s| styles.top = s;
    }
    if (cs.get("border-right-style")) |v| {
        if (effects.parseBorderLineStyle(v)) |s| styles.right = s;
    }
    if (cs.get("border-bottom-style")) |v| {
        if (effects.parseBorderLineStyle(v)) |s| styles.bottom = s;
    }
    if (cs.get("border-left-style")) |v| {
        if (effects.parseBorderLineStyle(v)) |s| styles.left = s;
    }
    return styles;
}

fn getBorderEdgePx(cs: *const css_v2.ComputedStyle, prop: []const u8, fallback: f32, ctx: css_v2.LengthContext) f32 {
    if (cs.get(prop)) |raw| {
        if (effects.parseBorderWidthToken(raw, ctx)) |px| return px;
    }
    return @max(0.0, fallback);
}

fn resolveColorValue(cv: css_v2.ColorValue, current: layout_v2.Color) layout_v2.Color {
    return switch (cv) {
        .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
        .transparent => layout_v2.Color.transparent,
        .current_color => current,
    };
}

fn getEdgePx(cs: *const css_v2.ComputedStyle, prop: []const u8, ctx: css_v2.LengthContext) f32 {
    const v = cs.getLengthPx(prop, ctx) orelse return 0.0;
    return if (std.math.isFinite(v)) v else 0.0;
}

fn resolveEffectiveColorScheme(
    raw: ?[]const u8,
    parent_scheme: css_v2.ColorScheme,
    preferred_scheme: css_v2.ColorScheme,
) css_v2.ColorScheme {
    const val = raw orelse return parent_scheme;
    const trimmed = css_v2.parser.trimCss(val);
    if (trimmed.len == 0) return parent_scheme;

    var has_light = false;
    var has_dark = false;
    var has_normal = false;
    var it = std.mem.tokenizeAny(u8, trimmed, " \t\r\n\x0c");
    while (it.next()) |tok| {
        if (std.ascii.eqlIgnoreCase(tok, "light")) {
            has_light = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "dark")) {
            has_dark = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "normal")) {
            has_normal = true;
        }
    }
    if (has_dark and !has_light) return .dark;
    if (has_light and !has_dark) return .light;
    if ((has_light and has_dark) or has_normal) return preferred_scheme;
    return parent_scheme;
}

fn parseLayoutLength(raw: []const u8, ctx: css_v2.LengthContext) layout_v2.Length {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "auto") or std.ascii.eqlIgnoreCase(s, "none")) {
        return .auto;
    }
    if (std.ascii.eqlIgnoreCase(s, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(s, "max-content")) return .max_content;
    if (std.ascii.eqlIgnoreCase(s, "fit-content")) return .{ .fit_content = 0.0 };
    if (s.len >= 13 and std.ascii.startsWithIgnoreCase(s, "fit-content(") and s[s.len - 1] == ')') {
        const inner = css_v2.parser.trimCss(s[12 .. s.len - 1]);
        if (css_v2.values.parseLength(inner)) |lim| {
            const px = lim.toPx(ctx);
            if (std.math.isFinite(px) and px > 0.0) return .{ .fit_content = px };
        }
        return .{ .fit_content = 0.0 };
    }
    const len = css_v2.values.parseLength(s) orelse return .auto;
    return switch (len.unit) {
        .percent => .{ .pct = len.value },
        else => .{ .px = len.toPx(ctx) },
    };
}

fn parseDisplay(raw: []const u8) layout_v2.Display {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "none")) return .none;
    if (std.ascii.eqlIgnoreCase(s, "inline")) return .inline_flow;
    if (std.ascii.eqlIgnoreCase(s, "inline-block")) return .inline_block;
    if (std.ascii.eqlIgnoreCase(s, "flex") or std.ascii.eqlIgnoreCase(s, "inline-flex")) return .flex;
    if (std.ascii.eqlIgnoreCase(s, "grid") or std.ascii.eqlIgnoreCase(s, "inline-grid")) return .grid;
    if (std.ascii.eqlIgnoreCase(s, "table")) return .table;
    if (std.ascii.eqlIgnoreCase(s, "table-row")) return .table_row;
    if (std.ascii.eqlIgnoreCase(s, "table-cell")) return .table_cell;
    return .block;
}

fn parsePosition(raw: []const u8) layout_v2.Position {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "relative")) return .relative;
    if (std.ascii.eqlIgnoreCase(s, "absolute")) return .absolute;
    if (std.ascii.eqlIgnoreCase(s, "fixed")) return .fixed;
    if (std.ascii.eqlIgnoreCase(s, "sticky")) return .sticky;
    return .static;
}

fn parseFloat(raw: []const u8) layout_v2.box.Float {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "left")) return .left;
    if (std.ascii.eqlIgnoreCase(s, "right")) return .right;
    return .none;
}

fn parseClear(raw: []const u8) layout_v2.box.Clear {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "left")) return .left;
    if (std.ascii.eqlIgnoreCase(s, "right")) return .right;
    if (std.ascii.eqlIgnoreCase(s, "both")) return .both;
    return .none;
}

fn parseWhiteSpace(raw: []const u8) layout_v2.box.WhiteSpace {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "nowrap")) return .nowrap;
    if (std.ascii.eqlIgnoreCase(s, "pre")) return .pre;
    if (std.ascii.eqlIgnoreCase(s, "pre-wrap")) return .pre_wrap;
    return .normal;
}

fn parseOverflow(raw: []const u8) layout_v2.Overflow {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "hidden") or std.ascii.eqlIgnoreCase(s, "clip")) return .hidden;
    if (std.ascii.eqlIgnoreCase(s, "scroll")) return .scroll;
    if (std.ascii.eqlIgnoreCase(s, "auto")) return .auto;
    return .visible;
}

fn parseFlexDirection(raw: []const u8) layout_v2.FlexDirection {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "column")) return .column;
    if (std.ascii.eqlIgnoreCase(s, "row-reverse")) return .row_reverse;
    if (std.ascii.eqlIgnoreCase(s, "column-reverse")) return .column_reverse;
    return .row;
}

fn parseJustifyContent(raw: []const u8) layout_v2.JustifyContent {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "center")) return .center;
    if (std.ascii.eqlIgnoreCase(s, "flex-end") or std.ascii.eqlIgnoreCase(s, "end")) return .flex_end;
    if (std.ascii.eqlIgnoreCase(s, "space-between")) return .space_between;
    if (std.ascii.eqlIgnoreCase(s, "space-around")) return .space_around;
    if (std.ascii.eqlIgnoreCase(s, "space-evenly")) return .space_evenly;
    return .flex_start;
}

fn parseAlignItems(raw: []const u8) layout_v2.AlignItems {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "flex-start") or std.ascii.eqlIgnoreCase(s, "start")) return .flex_start;
    if (std.ascii.eqlIgnoreCase(s, "center")) return .center;
    if (std.ascii.eqlIgnoreCase(s, "flex-end") or std.ascii.eqlIgnoreCase(s, "end")) return .flex_end;
    if (std.ascii.eqlIgnoreCase(s, "baseline")) return .baseline;
    return .stretch;
}

fn parseAlignSelf(raw: []const u8) layout_v2.AlignSelf {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "stretch")) return .stretch;
    if (std.ascii.eqlIgnoreCase(s, "flex-start") or std.ascii.eqlIgnoreCase(s, "start")) return .flex_start;
    if (std.ascii.eqlIgnoreCase(s, "center")) return .center;
    if (std.ascii.eqlIgnoreCase(s, "flex-end") or std.ascii.eqlIgnoreCase(s, "end")) return .flex_end;
    if (std.ascii.eqlIgnoreCase(s, "baseline")) return .baseline;
    return .auto;
}

fn parseGridPlacement(raw: []const u8) struct { start: u16, span: u16 } {
    const s = css_v2.parser.trimCss(raw);
    if (std.mem.indexOfScalar(u8, s, '/')) |slash| {
        const lhs = css_v2.parser.trimCss(s[0..slash]);
        const rhs = css_v2.parser.trimCss(s[slash + 1 ..]);
        const start = std.fmt.parseInt(u16, lhs, 10) catch 0;
        if (std.ascii.startsWithIgnoreCase(rhs, "span")) {
            const sp = std.fmt.parseInt(u16, css_v2.parser.trimCss(rhs[4..]), 10) catch 1;
            return .{ .start = start, .span = @max(1, sp) };
        }
        const end = std.fmt.parseInt(u16, rhs, 10) catch 0;
        if (start > 0 and end > start) {
            return .{ .start = start, .span = end - start };
        }
        return .{ .start = start, .span = 1 };
    }
    if (std.ascii.startsWithIgnoreCase(s, "span")) {
        const sp = std.fmt.parseInt(u16, css_v2.parser.trimCss(s[4..]), 10) catch 1;
        return .{ .start = 0, .span = @max(1, sp) };
    }
    const start = std.fmt.parseInt(u16, s, 10) catch 0;
    return .{ .start = start, .span = 1 };
}

fn parseAttrFloat(raw: ?[]const u8) ?f32 {
    const s = css_v2.parser.trimCss(raw orelse return null);
    if (s.len == 0) return null;
    const stripped = if (std.mem.endsWith(u8, s, "px")) s[0 .. s.len - 2] else s;
    const v = std.fmt.parseFloat(f32, stripped) catch return null;
    if (!std.math.isFinite(v) or v <= 0) return null;
    return v;
}

fn resolveOptionalU32(len: layout_v2.Length, attr_val: ?f32) ?u32 {
    const v: f32 = switch (len) {
        .px => |p| p,
        else => attr_val orelse return null,
    };
    if (!std.math.isFinite(v) or v < 1 or v > 4096) return null;
    return @intFromFloat(@round(v));
}

fn isAllWhitespace(s: []const u8) bool {
    for (s) |c| {
        if (c != ' ' and c != '\t' and c != '\n' and c != '\r' and c != '\x0c') return false;
    }
    return true;
}

fn isSkippedTag(tag: []const u8) bool {
    const skipped = [_][]const u8{
        "head", "style", "script", "meta", "link", "title", "noscript", "template",
    };
    for (skipped) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

fn serializeDomToXml(
    allocator: std.mem.Allocator,
    doc: *const html_v2.Document,
    id: html_v2.tree.NodeId,
    out: *std.ArrayList(u8),
    depth: usize,
) RenderError!void {
    if (depth > 64 or out.items.len >= max_svg_xml_bytes) return;
    const n = doc.get(id);
    if (n.kind == .text) {
        try appendEscapedXml(allocator, out, n.text);
        return;
    }
    if (n.kind != .element) return;

    try out.append(allocator, '<');
    try out.appendSlice(allocator, n.tag);
    for (n.attrs) |attr| {
        try out.append(allocator, ' ');
        // Restore camelCase SVG attributes if HTML5 lowercased them.
        if (std.mem.eql(u8, attr.name, "viewbox")) {
            try out.appendSlice(allocator, "viewBox");
        } else if (std.mem.eql(u8, attr.name, "preserveaspectratio")) {
            try out.appendSlice(allocator, "preserveAspectRatio");
        } else if (std.mem.eql(u8, attr.name, "gradientunits")) {
            try out.appendSlice(allocator, "gradientUnits");
        } else if (std.mem.eql(u8, attr.name, "spreadmethod")) {
            try out.appendSlice(allocator, "spreadMethod");
        } else if (std.mem.eql(u8, attr.name, "gradienttransform")) {
            try out.appendSlice(allocator, "gradientTransform");
        } else if (std.mem.eql(u8, attr.name, "clippathunits")) {
            try out.appendSlice(allocator, "clipPathUnits");
        } else {
            try out.appendSlice(allocator, attr.name);
        }
        try out.appendSlice(allocator, "=\"");
        try appendEscapedXml(allocator, out, attr.value);
        try out.append(allocator, '"');
    }
    if (n.first_child == html_v2.tree.none) {
        try out.appendSlice(allocator, "/>");
        return;
    }
    try out.append(allocator, '>');
    var child = n.first_child;
    while (child != html_v2.tree.none) {
        try serializeDomToXml(allocator, doc, child, out, depth + 1);
        child = doc.get(child).next_sibling;
    }
    try out.appendSlice(allocator, "</");
    try out.appendSlice(allocator, n.tag);
    try out.append(allocator, '>');
}

fn appendEscapedXml(allocator: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) RenderError!void {
    for (text) |c| {
        if (out.items.len >= max_svg_xml_bytes) return;
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            '"' => try out.appendSlice(allocator, "&quot;"),
            else => try out.append(allocator, c),
        }
    }
}

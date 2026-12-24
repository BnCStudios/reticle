const std = @import("std");
const html_mod = @import("html");
const css_mod = @import("css");
const font_mod = @import("font");
const layout_mod = @import("layout");
const stacking = @import("stacking.zig");
const page_mod = @import("page.zig");
const ua_stylesheet_mod = @import("ua_stylesheet.zig");
const style_map = @import("style_map.zig");
const box_tree = @import("box_tree.zig");

const RenderOptions = page_mod.RenderOptions;
const RenderError = page_mod.RenderError;
const PageContext = page_mod.PageContext;
const max_viewport_dim = page_mod.max_viewport_dim;
const max_viewport_pixels = page_mod.max_viewport_pixels;
const ua_stylesheet = ua_stylesheet_mod.ua_stylesheet;
const NodePaintExtra = page_mod.NodePaintExtra;
const resolveEffectiveColorScheme = style_map.resolveEffectiveColorScheme;
const mapComputedStyle = style_map.mapComputedStyle;
const appendNodeMeta = box_tree.appendNodeMeta;
const BuildCtx = box_tree.BuildCtx;

pub const max_stylesheets: usize = 64;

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
        .doc = try html_mod.parse(allocator, html, .{}),
        .tree = layout_mod.LayoutTree.init(allocator, vp_w, vp_h),
        .display_list = layout_mod.DisplayList.init(allocator),
        .render_list = stacking.RenderDisplayList.init(allocator),
        .text_arena = std.heap.ArenaAllocator.init(allocator),
    };
    errdefer page.deinit();

    var css_arena = std.heap.ArenaAllocator.init(allocator);
    defer css_arena.deinit();
    const ca = css_arena.allocator();

    if (options.font_bytes) |fb| {
        page.font = font_mod.Font.parse(fb) catch null;
    }

    // 1. Parse UA, external, and inline <style> stylesheets.
    const css_limits: css_mod.Limits = .{};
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
        while (child != html_mod.tree.none) {
            const cn = page.doc.get(child);
            if (cn.kind == .text) try buf.appendSlice(ca, cn.text);
            child = cn.next_sibling;
        }
        if (buf.items.len > 0) {
            try appendStylesheet(allocator, &parsed_sheets, buf.items, .author, css_limits);
        }
    }

    var sources = try allocator.alloc(css_mod.cascade.StyleSheetSource, parsed_sheets.items.len);
    defer allocator.free(sources);
    for (parsed_sheets.items, 0..) |*ps, i| {
        sources[i] = .{ .sheet = &ps.sheet, .origin = ps.origin };
    }

    // 2. Build flat css_mod.Element table for selector matching.
    const dom_count = page.doc.nodes.items.len;
    const dom_to_elem = try ca.alloc(?usize, dom_count);
    @memset(dom_to_elem, null);

    var elem_to_dom: std.ArrayList(html_mod.tree.NodeId) = .empty;
    defer elem_to_dom.deinit(allocator);

    for (page.doc.nodes.items, 0..) |n, i| {
        if (n.kind == .element) {
            dom_to_elem[i] = elem_to_dom.items.len;
            try elem_to_dom.append(allocator, @intCast(i));
        }
    }

    const elem_count = elem_to_dom.items.len;
    const css_elems = try ca.alloc(css_mod.Element, elem_count);

    for (elem_to_dom.items, 0..) |dom_id, ei| {
        const dn = page.doc.get(dom_id);
        const css_attrs = try ca.alloc(css_mod.Attribute, dn.attrs.len);
        var id_attr: ?[]const u8 = null;
        var classes_list: std.ArrayList([]const u8) = .empty;
        var state: css_mod.ElementState = .{};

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

        const parent_ei: ?usize = if (dn.parent != html_mod.tree.none) dom_to_elem[dn.parent] else null;
        var prev_ei: ?usize = null;
        var p_cur = dn.prev_sibling;
        while (p_cur != html_mod.tree.none) {
            if (dom_to_elem[p_cur]) |pei| {
                prev_ei = pei;
                break;
            }
            p_cur = page.doc.get(p_cur).prev_sibling;
        }
        var next_ei: ?usize = null;
        var n_cur = dn.next_sibling;
        while (n_cur != html_mod.tree.none) {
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
    const computed = try allocator.alloc(?css_mod.ComputedStyle, elem_count);
    @memset(computed, null);
    defer {
        for (computed) |*opt| {
            if (opt.*) |*cs| cs.deinit();
        }
        allocator.free(computed);
    }

    const media_ctx: css_mod.MediaContext = .{
        .viewport_width = vp_w,
        .viewport_height = vp_h,
        .color_scheme = options.color_scheme,
    };

    for (elem_to_dom.items, 0..) |dom_id, ei| {
        const parent_style: ?*const css_mod.ComputedStyle = if (css_elems[ei].parent) |pei|
            if (computed[pei]) |*ps| ps else null
        else
            null;
        const inline_style = page.doc.getAttr(dom_id, "style");
        computed[ei] = css_mod.cascade.computeElementStyle(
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
            else => css_mod.ComputedStyle.init(allocator),
        };
    }

    // 4. Build layout_mod.LayoutTree from body (or root document).
    const body_dom: html_mod.tree.NodeId = if (page.doc.body_id != html_mod.tree.none)
        page.doc.body_id
    else if (page.doc.html_id != html_mod.tree.none)
        page.doc.html_id
    else
        page.doc.root;

    var root_style: layout_mod.LayoutStyle = .{
        .display = .block,
        .width = .{ .px = vp_w },
        .min_height = .{ .px = vp_h },
        .background_color = options.background,
    };
    var root_extra: NodePaintExtra = .{ .color_scheme = options.color_scheme };
    if (page.doc.html_id != html_mod.tree.none and page.doc.html_id != body_dom and page.doc.html_id < dom_count) {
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
    while (child != html_mod.tree.none) {
        try ctx.buildSubtree(child, root_layout_id, root_style, root_extra, 0);
        child = page.doc.get(child).next_sibling;
    }

    // 5. Run layout & emit DisplayList + stacking-ordered RenderDisplayList.
    const fb_measurer: layout_mod.FallbackMeasurer = .{ .advance_ratio = 0.6 };
    const measurer: layout_mod.TextMeasurer = if (page.font) |*f|
        layout_mod.fontV1Measurer(font_mod.Font, font_mod.measureText, f)
    else
        fb_measurer.measurer();

    try layout_mod.layoutTree(&page.tree, measurer);
    try layout_mod.buildDisplayList(&page.tree, &page.display_list);
    try page.rebuildRenderList();

    return page;
}

const ParsedSheet = struct {
    sheet: css_mod.StyleSheet,
    origin: css_mod.Origin,
};

fn appendStylesheet(
    allocator: std.mem.Allocator,
    sheets: *std.ArrayList(ParsedSheet),
    css_text: []const u8,
    origin: css_mod.Origin,
    limits: css_mod.Limits,
) RenderError!void {
    const sh = css_mod.parser.parseStylesheet(allocator, css_text, limits) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return,
    };
    errdefer {
        var mut_sh = sh;
        mut_sh.deinit();
    }
    try sheets.append(allocator, .{ .sheet = sh, .origin = origin });
}

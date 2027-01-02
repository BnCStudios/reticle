const std = @import("std");
const html_mod = @import("html");
const css_mod = @import("css");
const layout_mod = @import("layout");
const stacking = @import("stacking.zig");
const page_frames = @import("page_frames.zig");
const page_mod = @import("page.zig");
const text_direction = @import("text_direction.zig");
const ua_stylesheet_mod = @import("ua_stylesheet.zig");
const style_map = @import("style_map.zig");
const box_tree = @import("box_tree.zig");
const table_look = @import("table_look.zig");
const viewport = @import("viewport.zig");
const control_state = @import("control_state.zig");
const text_field = @import("text_field.zig");
const flat_tree = @import("flat_tree.zig");

const RenderOptions = page_mod.RenderOptions;
const RenderError = page_mod.RenderError;
const PageContext = page_mod.PageContext;
const max_viewport_dim = page_mod.max_viewport_dim;
const max_viewport_pixels = page_mod.max_viewport_pixels;
const ua_stylesheet = ua_stylesheet_mod.ua_stylesheet;
const NodePaintExtra = page_mod.NodePaintExtra;
const resolveEffectiveColorScheme = style_map.resolveEffectiveColorScheme;
const appendNodeMeta = box_tree.appendNodeMeta;
const BuildCtx = box_tree.BuildCtx;

pub fn buildPage(
    allocator: std.mem.Allocator,
    html: []const u8,
    options: RenderOptions,
) RenderError!PageContext {
    try checkViewport(options);
    var limits: html_mod.Limits = .{
        // Shadow trees count for the depth of the document like anything else.
        .max_shadow_depth = (html_mod.Limits{}).max_depth,
        // Live node IDs and script-built selects can make copies larger than on load.
        .soft_stop_clones = true,
    };
    const doc = html_mod.parse(allocator, html, limits) catch |err| blk: {
        // Earlier copies may have used slots needed by nodes later in the input.
        // Retry once without copies, keeping the same limit on the document.
        if (err != error.TooManyNodes or std.ascii.findIgnoreCase(html, "<selectedcontent") == null) return err;
        limits.max_clone_bytes = 0;
        break :blk try html_mod.parse(allocator, html, limits);
    };
    return buildPageFrom(allocator, doc, options);
}

/// The body says which way the lines of the document run, and those of the root element with them.
fn takeWritingMode(page: *PageContext) void {
    const nodes = page.tree.nodes.items;
    var from: ?layout_mod.NodeId = null;
    var html: ?layout_mod.NodeId = null;
    for (page.layout_to_dom.items, 0..) |dom_id, i| {
        if (i == 0) continue;
        if (dom_id == page.doc.html_id) html = @intCast(i);
        if (dom_id == page.doc.html_id or dom_id == page.doc.body_id) from = @intCast(i);
        if (dom_id == page.doc.body_id) break;
        // The body comes right after the head, which has no boxes.
        if (i > 2) break;
    }
    const writing = nodes[from orelse return].style.writing;
    if (html) |id| nodes[id].style.writing = writing;
    const root = &nodes[0].style;
    root.writing = writing;
    if (writing.isVertical()) {
        root.min_width = root.width;
        root.height = root.min_height;
        root.width = .auto;
        root.min_height = .auto;
    }
    if (writing != layout_mod.Frame.page) page.tree.has_frames = true;
}

const PseudoStyles = @import("box_tree.zig").PseudoStyles;

fn checkViewport(options: RenderOptions) RenderError!void {
    if (options.viewport_width == 0 or options.viewport_height == 0 or
        options.viewport_width > max_viewport_dim or options.viewport_height > max_viewport_dim)
    {
        return error.InvalidViewport;
    }
    const vp_pixels: u64 = @as(u64, options.viewport_width) * @as(u64, options.viewport_height);
    if (vp_pixels > max_viewport_pixels) return error.InvalidViewport;
}

/// The element that an element is in when the page is shown.
fn elementAround(page: *const PageContext, dom_to_elem: []const ?usize, id: html_mod.tree.NodeId) ?usize {
    const around = page.parentOf(id);
    return if (around == html_mod.tree.none) null else dom_to_elem[around];
}

/// Takes `document` over, also when it fails. Its `html_id` may be any root element.
pub fn buildPageFrom(allocator: std.mem.Allocator, document: html_mod.Document, options: RenderOptions) RenderError!PageContext {
    checkViewport(options) catch |err| {
        var unused = document;
        unused.deinit();
        return err;
    };
    const vp_w: f32 = @floatFromInt(options.viewport_width);
    const vp_h: f32 = @floatFromInt(options.viewport_height);

    var page = PageContext{
        .allocator = allocator,
        .doc = document,
        .tree = layout_mod.LayoutTree.init(allocator, vp_w, vp_h),
        .display_list = layout_mod.DisplayList.init(allocator),
        .render_list = stacking.RenderDisplayList.init(allocator),
        .text_arena = std.heap.ArenaAllocator.init(allocator),
        .fonts = options.fonts,
        .loader = if (options.pictures) |pictures| pictures.loader else null,
        .font_serial = if (options.fonts) |fonts| fonts.serial else 0,
    };
    errdefer page.deinit();
    page.flat = try .of(page.text_arena.allocator(), &page.doc, options.filled_slot);
    page.own_boxes = try page.text_arena.allocator().alloc(layout_mod.NodeId, page.doc.nodes.items.len);
    @memset(page.own_boxes, layout_mod.invalid_node);

    var css_arena = std.heap.ArenaAllocator.init(allocator);
    defer css_arena.deinit();
    const ca = css_arena.allocator();

    // 1. The browser's own, external, and inline <style> style sheets.
    var own_cache = css_mod.StyleCache.init(allocator);
    defer own_cache.deinit();
    var sources: std.ArrayList(css_mod.StyleCache.Source) = .empty;
    try sources.append(ca, .{ .text = ua_stylesheet, .origin = .user_agent });
    for (options.external_stylesheets) |text| {
        try sources.append(ca, .{ .text = text });
    }
    for (options.author_sheets) |sheet| {
        try sources.append(ca, .{ .sheet = sheet });
    }
    var shadow_sources: std.AutoHashMapUnmanaged(html_mod.tree.NodeId, std.ArrayList(css_mod.StyleCache.Source)) = .empty;
    for (page.flat.roots) |root| {
        var own: std.ArrayList(css_mod.StyleCache.Source) = .empty;
        if (options.shadow_sheets) |known| for (known.of(&page.doc, page.doc.get(root).shadow_host)) |sheet| {
            try own.append(ca, .{ .sheet = sheet });
        };
        try shadow_sources.put(ca, root, own);
    }
    for (page.doc.nodes.items, 0..) |node, id| {
        if (!options.reads_style_elements) break;
        if (!std.mem.eql(u8, node.htmlTag(), "style")) continue;
        var buf: std.ArrayList(u8) = .empty;
        var child = node.first_child;
        while (child != html_mod.tree.none) {
            const cn = page.doc.get(child);
            if (cn.kind == .text) try buf.appendSlice(ca, cn.text);
            child = cn.next_sibling;
        }
        if (buf.items.len == 0) continue;
        const root = flat_tree.rootOf(&page.doc, @intCast(id));
        const list = if (root == page.doc.root) &sources else shadow_sources.getPtr(root) orelse continue;
        try list.append(ca, .{ .text = buf.items });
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
    var legends: css_mod.Ability.Legends = .{ .arena = ca };

    for (elem_to_dom.items, 0..) |dom_id, ei| {
        const dn = page.doc.get(dom_id);
        const css_attrs = try ca.alloc(css_mod.Attribute, dn.attrs.len);
        var id_attr: ?[]const u8 = null;
        var classes_list: std.ArrayList([]const u8) = .empty;
        var state: css_mod.ElementState = .{ .ability = try control_state.abilityOf(&page.doc, dom_id, &legends) };

        const own_namespaces = page.doc.namespaces.get(dom_id);
        for (dn.attrs, 0..) |a, ai| {
            css_attrs[ai] = .{ .name = a.name, .value = a.value };
            if (own_namespaces) |own| {
                css_attrs[ai].namespace = own.attributes[ai];
                if (own.attributes[ai].len > 0) {
                    if (std.mem.indexOfScalar(u8, a.name, ':')) |colon| css_attrs[ai].name = a.name[colon + 1 ..];
                    continue;
                }
            }
            if (std.mem.eql(u8, a.name, "id")) {
                id_attr = a.value;
            } else if (std.mem.eql(u8, a.name, "class")) {
                var tok = std.mem.tokenizeAny(u8, a.value, " \t\r\n");
                while (tok.next()) |cls| {
                    try classes_list.append(ca, cls);
                }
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
            .direction = text_direction.of(text_direction.DocumentView{ .doc = &page.doc }, dom_id),
            .namespace = if (own_namespaces) |own| own.element else switch (dn.namespace) {
                .html => css_mod.selector.html_namespace,
                .svg => "http://www.w3.org/2000/svg",
                .mathml => "http://www.w3.org/1998/Math/MathML",
                .other => "",
            },
            .has_exact_names = page.doc.has_exact_names,
            .is_document_element = dom_id == page.doc.html_id,
            .parent = parent_ei,
            .shadow_host = if (parent_ei == null and shadow_sources.contains(dn.parent)) dom_to_elem[page.doc.get(dn.parent).shadow_host] else null,
            .prev_sibling = prev_ei,
            .next_sibling = next_ei,
        };
    }

    try css_mod.selector.numberSiblings(ca, css_elems);

    // 3. The styles, each after that of the element which it is in when the page is shown.
    const media_ctx: css_mod.MediaContext = .{
        .viewport_width = vp_w,
        .viewport_height = vp_h,
        .color_scheme = options.color_scheme,
        .reduced_motion = options.reduced_motion,
        .medium = options.medium,
        .fonts = @import("font_units.zig").of(options.fonts),
    };
    const style_cache = options.style_cache orelse &own_cache;
    const styles = try style_cache.begin(sources.items, media_ctx, .{});
    var has_pseudos = styles.cascade.pseudo_elements.count() > 0;
    var trees: std.AutoHashMapUnmanaged(html_mod.tree.NodeId, *const css_mod.StyleSet.Tree) = .empty;
    for (page.flat.roots) |root| {
        const tree = try style_cache.treeOf(shadow_sources.get(root).?.items);
        has_pseudos = has_pseudos or tree.cascade.pseudo_elements.count() > 0;
        try trees.put(ca, root, tree);
    }
    const scopes = try ca.alloc(css_mod.StyleSet.Scope, if (trees.count() > 0) elem_count else 0);
    const computed = try ca.alloc(?*const css_mod.StyleSet.Shared, elem_count);
    @memset(computed, null);
    const ancestors = try ca.alloc(css_mod.AncestorFilter, elem_count);
    const pseudos = try ca.alloc(PseudoStyles, if (has_pseudos) elem_count else 0);
    var missing: std.ArrayList(usize) = .empty;
    for (0..elem_count) |start| {
        // The parser may put an element under one that it made later.
        var cursor: ?usize = start;
        while (cursor) |i| : (cursor = elementAround(&page, dom_to_elem, elem_to_dom.items[i])) {
            if (computed[i] != null) break;
            try missing.append(ca, i);
        }
        while (missing.pop()) |i| {
            const dom_id = elem_to_dom.items[i];
            // The parent of what is in a slot is around that slot, so it has its style.
            const parent = css_elems[i].parent;
            ancestors[i] = if (parent) |p| ancestors[p].below(css_elems[p]) else .{};
            const scope: css_mod.StyleSet.Scope = if (scopes.len == 0) .{} else .{
                .tree = if (parent) |p| scopes[p].tree else trees.get(page.doc.get(dom_id).parent),
                .own = trees.get(page.doc.get(dom_id).shadow_root),
            };
            if (scopes.len > 0) scopes[i] = scope;
            computed[i] = try styles.styleIn(
                scope,
                css_elems,
                i,
                &ancestors[i],
                options.styleOf(&page.doc, dom_id),
                if (elementAround(&page, dom_to_elem, dom_id)) |around| computed[around].? else null,
            );
            if (pseudos.len > 0) for (std.enums.values(css_mod.PseudoElement)) |which| {
                pseudos[i].set(which, try styles.pseudoStyleIn(scope, css_elems, i, which, &ancestors[i], computed[i].?));
            };
        }
    }

    // 4. Build the layout tree: the viewport, and the root element in it.
    const html_dom = page.doc.html_id;
    var root_extra: NodePaintExtra = .{ .color_scheme = options.color_scheme };
    if (html_dom < dom_count) {
        if (dom_to_elem[html_dom]) |ei| {
            if (computed[ei]) |shared| {
                const cs = &shared.style;
                root_extra.color_scheme = resolveEffectiveColorScheme(cs.get("color-scheme"), options.color_scheme, options.color_scheme);
            }
        }
    }
    const root_style: layout_mod.LayoutStyle = .{
        .display = .block,
        .width = .{ .px = vp_w },
        .min_height = .{ .px = vp_h },
    };
    try page.tree.nodes.ensureTotalCapacity(allocator, dom_count + 1);
    try page.node_extras.ensureTotalCapacity(allocator, dom_count + 1);
    const root_layout_id = try page.tree.addNode(.document, root_style);
    try appendNodeMeta(&page, page.doc.root, root_extra);

    var ctx = BuildCtx{
        .page = &page,
        .dom_to_elem = dom_to_elem,
        .computed = computed,
        .pseudos = pseudos,
        .counters = .{ .arena = ca },
        .arena = ca,
        .options = options,
        .vp_w = vp_w,
        .vp_h = vp_h,
    };
    if (html_dom != html_mod.tree.none) {
        try ctx.buildSubtree(html_dom, root_layout_id, root_style, root_extra, 0);
    } else {
        var child = page.doc.get(page.doc.root).first_child;
        while (child != html_mod.tree.none) : (child = page.doc.get(child).next_sibling) {
            try ctx.buildSubtree(child, root_layout_id, root_style, root_extra, 0);
        }
    }
    try @import("inline_split.zig").normalize(&page, ca);
    viewport.takeFromRoot(&page);
    takeWritingMode(&page);
    try table_look.prepare(&page, ca);
    try page_frames.add(&page, options);

    // 5. Run layout & emit DisplayList + stacking-ordered RenderDisplayList.
    if (options.fonts) |fonts| fonts.out_of_memory = false;
    try layout_mod.layoutTree(&page.tree, page.textMeasurer());
    try text_field.layoutFields(&page);
    if (options.fonts) |fonts| try fonts.checkMemory();
    try layout_mod.buildDisplayList(&page.tree, &page.display_list);
    try page.rebuildRenderList();

    return page;
}

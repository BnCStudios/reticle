const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const dom_none = dom_runtime_mod.none;

pub const max_style_sheets: usize = 64;
pub const max_container_ancestors: usize = 64;

pub fn evalMatchMedia(
    allocator: std.mem.Allocator,
    query: []const u8,
    media_ctx: css_mod.MediaContext,
) !bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const mq = try css_mod.parser.parseMediaQuery(arena.allocator(), query);
    return mq.matches(media_ctx);
}

/// Whether the policies of the page allowed each `<style>` that has text.
pub const StyleDecisions = std.AutoHashMapUnmanaged(NodeId, bool);

/// Whether the CSS of a `<style>` applies. Without decisions there is no policy.
pub fn styleApplies(decisions: ?*const StyleDecisions, id: NodeId) bool {
    const known = decisions orelse return true;
    return known.get(id) orelse false;
}

fn collectStyleTextsFromSubtree(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    root_id: NodeId,
    decisions: ?*const StyleDecisions,
    out: *std.ArrayList([]u8),
    depth: usize,
) !void {
    if (depth > dom.limits.max_depth or out.items.len >= max_style_sheets) return;
    const n = dom.get(root_id) orelse return;
    if (n.kind == .element and std.ascii.eqlIgnoreCase(n.tag, "style")) {
        if (!styleApplies(decisions, root_id)) return;
        const txt = try dom.getChildText(allocator, root_id);
        errdefer allocator.free(txt);
        try out.append(allocator, txt);
        return;
    }
    var child = n.first_child;
    while (child != dom_none) {
        try collectStyleTextsFromSubtree(allocator, dom, child, decisions, out, depth + 1);
        const cn = dom.get(child) orelse break;
        child = cn.next_sibling;
    }
}

fn enclosingShadowRoot(dom: *const Dom, node_id: NodeId) ?NodeId {
    var cur = node_id;
    var hops: usize = 0;
    while (cur != dom_none and hops <= dom.limits.max_depth) : (hops += 1) {
        const n = dom.get(cur) orelse return null;
        if (n.isShadowRoot()) return cur;
        cur = n.parent;
    }
    return null;
}

/// Computes the full `css_mod.ComputedStyle` for `target_id` in `dom` using
/// `css_mod.cascade.computeElementStyleWithContainers`, resolving ancestor
/// `@container` contexts, `@scope` / `:scope` rules, Color 4 values, and
/// `MediaContext.color_scheme` (`light-dark()`, `prefers-color-scheme`).
pub fn computeElementStyleForDom(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    target_id: NodeId,
    decisions: ?*const StyleDecisions,
    external_stylesheets: []const []const u8,
    media_ctx: css_mod.MediaContext,
    limits: css_mod.Limits,
) !css_mod.ComputedStyle {
    const target_node = dom.get(target_id) orelse return error.InvalidNode;
    if (target_node.kind != .element) return error.InvalidNode;

    // 1. Collect stylesheets from document (or enclosing shadow root) + externals.
    var style_texts: std.ArrayList([]u8) = .empty;
    defer {
        for (style_texts.items) |t| allocator.free(t);
        style_texts.deinit(allocator);
    }

    if (enclosingShadowRoot(dom, target_id)) |sr_id| {
        try collectStyleTextsFromSubtree(allocator, dom, sr_id, decisions, &style_texts, 0);
    } else if (dom.root != dom_none) {
        try collectStyleTextsFromSubtree(allocator, dom, dom.root, decisions, &style_texts, 0);
    }

    var parsed_sheets: std.ArrayList(css_mod.StyleSheet) = .empty;
    defer {
        for (parsed_sheets.items) |*s| s.deinit();
        parsed_sheets.deinit(allocator);
    }

    for (external_stylesheets) |css_text| {
        if (parsed_sheets.items.len >= max_style_sheets) break;
        var sheet = css_mod.parser.parseStylesheet(allocator, css_text, limits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        errdefer sheet.deinit();
        try parsed_sheets.append(allocator, sheet);
    }
    for (style_texts.items) |css_text| {
        if (parsed_sheets.items.len >= max_style_sheets) break;
        var sheet = css_mod.parser.parseStylesheet(allocator, css_text, limits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        errdefer sheet.deinit();
        try parsed_sheets.append(allocator, sheet);
    }

    const sources = try allocator.alloc(css_mod.cascade.StyleSheetSource, parsed_sheets.items.len);
    defer allocator.free(sources);
    for (parsed_sheets.items, 0..) |*s, i| {
        sources[i] = .{ .sheet = s, .origin = .author };
    }

    // 2. Project DOM element nodes into `css_mod.Element` slice.
    var scratch_arena = std.heap.ArenaAllocator.init(allocator);
    defer scratch_arena.deinit();
    const sa = scratch_arena.allocator();

    const node_count = dom.nodes.items.len;
    const dom_to_elem = try sa.alloc(?usize, node_count);
    @memset(dom_to_elem, null);

    var elem_to_dom: std.ArrayList(NodeId) = .empty;
    defer elem_to_dom.deinit(allocator);

    for (dom.nodes.items, 0..) |n, i| {
        if (n.kind == .element) {
            dom_to_elem[i] = elem_to_dom.items.len;
            try elem_to_dom.append(allocator, @intCast(i));
        }
    }

    const target_ei = dom_to_elem[target_id] orelse return error.InvalidNode;
    const css_elems = try sa.alloc(css_mod.Element, elem_to_dom.items.len);

    for (elem_to_dom.items, 0..) |did, ei| {
        const dn = dom.get(did).?;
        const css_attrs = try sa.alloc(css_mod.Attribute, dn.attrs.items.len);
        var id_attr: ?[]const u8 = null;
        var classes_list: std.ArrayList([]const u8) = .empty;
        var state: css_mod.ElementState = .{
            .hover = dn.hover,
            .focus = dn.focus,
        };

        for (dn.attrs.items, 0..) |a, ai| {
            css_attrs[ai] = .{ .name = a.name, .value = a.value };
            if (std.mem.eql(u8, a.name, "id")) {
                id_attr = a.value;
            } else if (std.mem.eql(u8, a.name, "class")) {
                var tok = std.mem.tokenizeAny(u8, a.value, " \t\r\n");
                while (tok.next()) |cls| {
                    try classes_list.append(sa, cls);
                }
            } else if (std.mem.eql(u8, a.name, "disabled")) {
                state.disabled = true;
            } else if (std.mem.eql(u8, a.name, "checked")) {
                state.checked = true;
            }
        }

        const parent_ei: ?usize = if (dn.parent != dom_none and dn.parent < node_count)
            dom_to_elem[dn.parent]
        else
            null;

        var prev_ei: ?usize = null;
        var p_cur = dn.prev_sibling;
        while (p_cur != dom_none and p_cur < node_count) {
            if (dom_to_elem[p_cur]) |pei| {
                prev_ei = pei;
                break;
            }
            const pn = dom.get(p_cur) orelse break;
            p_cur = pn.prev_sibling;
        }

        var next_ei: ?usize = null;
        var n_cur = dn.next_sibling;
        while (n_cur != dom_none and n_cur < node_count) {
            if (dom_to_elem[n_cur]) |nei| {
                next_ei = nei;
                break;
            }
            const nn = dom.get(n_cur) orelse break;
            n_cur = nn.next_sibling;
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

    // 3. Build ancestor chain (root -> ... -> target_ei).
    var chain: std.ArrayList(usize) = .empty;
    defer chain.deinit(allocator);
    {
        var cur: ?usize = target_ei;
        var hops: usize = 0;
        while (cur) |ci| {
            if (hops > dom.limits.max_depth) break;
            try chain.append(allocator, ci);
            cur = css_elems[ci].parent;
            hops += 1;
        }
        std.mem.reverse(usize, chain.items);
    }

    // 4. Evaluate styles top-down along the ancestor chain, accumulating
    //    nearest-first ancestor ContainerContext entries for `@container`.
    var ancestor_styles: std.ArrayList(css_mod.ComputedStyle) = .empty;
    defer {
        for (ancestor_styles.items) |*cs| cs.deinit();
        ancestor_styles.deinit(allocator);
    }

    var containers_top_down: std.ArrayList(css_mod.ContainerContext) = .empty;
    defer containers_top_down.deinit(allocator);

    var containers_nearest: std.ArrayList(css_mod.ContainerContext) = .empty;
    defer containers_nearest.deinit(allocator);

    var inherited_block_w: f32 = media_ctx.viewport_width;

    for (chain.items, 0..) |ei, pos| {
        const did = elem_to_dom.items[ei];
        const inline_style = dom.getAttribute(did, "style");
        const parent_style: ?*const css_mod.ComputedStyle = if (pos > 0)
            &ancestor_styles.items[pos - 1]
        else
            null;

        // Build nearest-first container slice for this element's ancestors.
        containers_nearest.clearRetainingCapacity();
        var ci: usize = containers_top_down.items.len;
        while (ci > 0) {
            ci -= 1;
            try containers_nearest.append(allocator, containers_top_down.items[ci]);
        }

        var style = try css_mod.cascade.computeElementStyleWithContainers(
            allocator,
            css_elems,
            ei,
            sources,
            inline_style,
            parent_style,
            media_ctx,
            containers_nearest.items,
            limits,
        );
        errdefer style.deinit();

        const is_target = (pos + 1 == chain.items.len);
        if (is_target) {
            return style;
        }

        // Resolve width/height for container queries established by this ancestor.
        const lctx = css_mod.LengthContext{
            .em_px = 16.0,
            .rem_px = 16.0,
            .viewport_width = media_ctx.viewport_width,
            .viewport_height = media_ctx.viewport_height,
            .percent_base = inherited_block_w,
        };
        const resolved_w: f32 = style.getLengthPx("width", lctx) orelse inherited_block_w;
        const resolved_h: f32 = style.getLengthPx("height", .{
            .em_px = 16.0,
            .rem_px = 16.0,
            .viewport_width = media_ctx.viewport_width,
            .viewport_height = media_ctx.viewport_height,
            .percent_base = media_ctx.viewport_height,
        }) orelse 0.0;
        inherited_block_w = resolved_w;

        if (style.get("container-type")) |ct_raw| {
            const ctype = css_mod.parseContainerType(ct_raw) orelse .normal;
            if (ctype != .normal and containers_top_down.items.len < max_container_ancestors) {
                const cname_raw = style.get("container-name");
                const cname: ?[]const u8 = if (cname_raw) |cn|
                    if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, cn, " \t\r\n"), "none") or cn.len == 0) null else cn
                else
                    null;
                try containers_top_down.append(allocator, .{
                    .name = cname,
                    .container_type = ctype,
                    .inline_size = resolved_w,
                    .block_size = resolved_h,
                });
            }
        }

        try ancestor_styles.append(allocator, style);
    }

    return error.InvalidNode;
}

pub fn isColorProperty(prop: []const u8) bool {
    const color_props = [_][]const u8{
        "color",
        "background-color",
        "border-color",
        "border-top-color",
        "border-right-color",
        "border-bottom-color",
        "border-left-color",
        "outline-color",
        "text-decoration-color",
        "caret-color",
        "accent-color",
    };
    for (color_props) |cp| {
        if (std.ascii.eqlIgnoreCase(prop, cp)) return true;
    }
    return false;
}

pub fn formatColorAlloc(allocator: std.mem.Allocator, c: css_mod.Color) ![]u8 {
    if (c.a == 255) {
        return std.fmt.allocPrint(allocator, "rgb({d}, {d}, {d})", .{ c.r, c.g, c.b });
    }
    const alpha_pct: f32 = @as(f32, @floatFromInt(c.a)) / 255.0;
    return std.fmt.allocPrint(allocator, "rgba({d}, {d}, {d}, {d:.3})", .{ c.r, c.g, c.b, alpha_pct });
}

/// Formats a computed CSS property value for `getComputedStyle`, resolving
/// Color 4 (`oklch`, `oklab`, `color-mix`, etc.) and `light-dark()` against
/// `scheme` into canonical `rgb(...)`/`rgba(...)` strings.
pub fn formatComputedPropertyAlloc(
    allocator: std.mem.Allocator,
    cs: *const css_mod.ComputedStyle,
    prop_name: []const u8,
    scheme: css_mod.ColorScheme,
) ![]u8 {
    if (isColorProperty(prop_name)) {
        if (cs.getColorForScheme(prop_name, scheme)) |cv| {
            switch (cv) {
                .rgba => |rgba| return formatColorAlloc(allocator, rgba),
                .current_color => {
                    if (!std.ascii.eqlIgnoreCase(prop_name, "color")) {
                        if (cs.getColorForScheme("color", scheme)) |cur| {
                            switch (cur) {
                                .rgba => |rgba| return formatColorAlloc(allocator, rgba),
                                else => {},
                            }
                        }
                    }
                },
                else => {},
            }
        }
    }
    if (cs.get(prop_name)) |raw| {
        return allocator.dupe(u8, raw);
    }
    return allocator.dupe(u8, "");
}

/// Converts a camelCase JS style property name (e.g. `backgroundColor`) into
/// kebab-case CSS property name (`background-color`). Leaves `--custom` intact.
pub fn camelToKebab(buf: []u8, name: []const u8) []const u8 {
    if (std.mem.startsWith(u8, name, "--")) {
        const len = @min(name.len, buf.len);
        @memcpy(buf[0..len], name[0..len]);
        return buf[0..len];
    }
    var out_len: usize = 0;
    for (name) |c| {
        if (std.ascii.isUpper(c)) {
            if (out_len + 2 > buf.len) break;
            buf[out_len] = '-';
            buf[out_len + 1] = std.ascii.toLower(c);
            out_len += 2;
        } else {
            if (out_len + 1 > buf.len) break;
            buf[out_len] = c;
            out_len += 1;
        }
    }
    return buf[0..out_len];
}

/// Converts a kebab-case CSS property name (e.g. `background-color`) into
/// camelCase JS property name (`backgroundColor`). Leaves `--custom` intact.
pub fn kebabToCamel(buf: []u8, name: []const u8) []const u8 {
    if (std.mem.startsWith(u8, name, "--")) {
        const len = @min(name.len, buf.len);
        @memcpy(buf[0..len], name[0..len]);
        return buf[0..len];
    }
    var out_len: usize = 0;
    var upper_next = false;
    for (name) |c| {
        if (c == '-') {
            upper_next = true;
            continue;
        }
        if (out_len >= buf.len) break;
        buf[out_len] = if (upper_next) std.ascii.toUpper(c) else c;
        upper_next = false;
        out_len += 1;
    }
    return buf[0..out_len];
}

//! HTML5 fragment parsing, spec serialization, Declarative Shadow DOM
//! projection, CSS container/scope/color-scheme cascade resolution, and
//! media query evaluation for `zig-browser-engine-v2`.

const std = @import("std");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");

const Dom = dom_runtime_v2.Dom;
const NodeId = dom_runtime_v2.NodeId;
const dom_none = dom_runtime_v2.none;

pub const max_style_sheets: usize = 64;
pub const max_container_ancestors: usize = 64;

pub const InsertPosition = enum {
    beforebegin,
    afterbegin,
    beforeend,
    afterend,
};

pub const ModernError = error{
    OutOfMemory,
    InvalidNode,
    InvalidPosition,
    NoModificationAllowedError,
    HierarchyRequestError,
    NodeLimitExceeded,
    AttrLimitExceeded,
    OutputTooLarge,
    MaxDepthExceeded,
    InputTooLarge,
    DepthLimitExceeded,
    TokenLimitExceeded,
    EntityLimitExceeded,
    BufferTooLarge,
};

fn mapHtmlShadowMode(mode: ?html_v2.ShadowRootMode) dom_runtime_v2.shadow.ShadowMode {
    return if (mode) |m| switch (m) {
        .open => .open,
        .closed => .closed,
    } else .open;
}

fn mapDomShadowMode(mode: dom_runtime_v2.shadow.ShadowMode) html_v2.ShadowRootMode {
    return switch (mode) {
        .open => .open,
        .closed => .closed,
    };
}

/// Converts a parsed `html_v2.Document` (from `html_v2.parse` or
/// `html_v2.StreamParser.finish`) directly into a live `dom_runtime_v2.Dom`,
/// preserving Declarative Shadow DOM metadata and enforcing DOM limits.
pub fn domFromParsedHtml(
    allocator: std.mem.Allocator,
    parsed: *const html_v2.Document,
    limits: dom_runtime_v2.Limits,
) !Dom {
    var dom = Dom{
        .allocator = allocator,
        .limits = limits,
    };
    errdefer dom.deinit();

    if (parsed.nodes.items.len > limits.max_nodes) return error.NodeLimitExceeded;
    try dom.nodes.ensureTotalCapacity(allocator, parsed.nodes.items.len);

    for (parsed.nodes.items) |src| {
        var n = dom_runtime_v2.dom.Node{
            .kind = switch (src.kind) {
                .document, .document_fragment, .shadow_root => .document,
                .doctype => .doctype,
                .element => .element,
                .text => .text,
                .comment => .comment,
            },
            .is_document_fragment = src.kind == .document_fragment,
            .is_shadow_root = src.kind == .shadow_root,
            .shadow_mode = mapHtmlShadowMode(src.shadow_mode),
            .shadow_host = src.shadow_host,
            .shadow_root = src.shadow_root,
            .shadow_delegates_focus = src.shadow_delegates_focus,
            .shadow_clonable = src.shadow_clonable,
            .shadow_serializable = src.shadow_serializable,
            .parent = src.parent,
            .first_child = src.first_child,
            .last_child = src.last_child,
            .prev_sibling = src.prev_sibling,
            .next_sibling = src.next_sibling,
        };
        errdefer n.deinit(allocator);

        if (src.tag.len > 0) {
            n.tag = try allocator.dupe(u8, src.tag);
        }
        if (src.text.len > 0) {
            n.text = try allocator.dupe(u8, src.text);
        }
        if (src.attrs.len > limits.max_attrs_per_node) return error.AttrLimitExceeded;
        for (src.attrs) |sa| {
            const name = try allocator.dupe(u8, sa.name);
            errdefer allocator.free(name);
            const val = try allocator.dupe(u8, sa.value);
            errdefer allocator.free(val);
            try n.attrs.append(allocator, .{ .name = name, .value = val });
        }
        try dom.nodes.append(allocator, n);
    }

    dom.root = parsed.root;
    dom.html_id = parsed.html_id;
    dom.head_id = parsed.head_id;
    dom.body_id = parsed.body_id;
    return dom;
}

fn containsNodeId(haystack: []const NodeId, needle: NodeId) bool {
    for (haystack) |id| {
        if (id == needle) return true;
    }
    return false;
}

fn projectNodeRec(
    dom: *const Dom,
    out: *html_v2.Document,
    src_id: NodeId,
    extra_shadow_roots: []const NodeId,
    depth: usize,
    max_depth: usize,
    max_nodes: usize,
) (error{ OutOfMemory, MaxDepthExceeded, NodeLimitExceeded })!html_v2.tree.NodeId {
    if (depth > max_depth) return error.MaxDepthExceeded;
    if (out.nodes.items.len >= max_nodes) return error.NodeLimitExceeded;

    const src = dom.get(src_id) orelse return html_v2.tree.none;
    const aa = out.arena.allocator();

    const kind: html_v2.tree.NodeKind = if (src.isShadowRoot())
        .shadow_root
    else if (src.isDocumentFragment())
        .document_fragment
    else switch (src.kind) {
        .document => .document,
        .doctype => .doctype,
        .element => .element,
        .text => .text,
        .comment => .comment,
    };

    const attrs = try aa.alloc(html_v2.tokenizer.Attribute, src.attrs.items.len);
    for (src.attrs.items, 0..) |a, i| {
        attrs[i] = .{
            .name = try aa.dupe(u8, a.name),
            .value = try aa.dupe(u8, a.value),
        };
    }

    const new_id: html_v2.tree.NodeId = @intCast(out.nodes.items.len);
    try out.nodes.append(aa, .{
        .kind = kind,
        .tag = if (src.tag.len > 0) try aa.dupe(u8, src.tag) else "",
        .attrs = attrs,
        .text = if (src.text.len > 0) try aa.dupe(u8, src.text) else "",
        .shadow_mode = if (kind == .shadow_root) mapDomShadowMode(src.shadow_mode) else null,
        .shadow_delegates_focus = src.shadow_delegates_focus,
        .shadow_clonable = src.shadow_clonable,
        .shadow_serializable = src.shadow_serializable or containsNodeId(extra_shadow_roots, src_id),
    });

    // Project attached shadow root if present.
    if (src.shadow_root != dom_none) {
        const sr_new = try projectNodeRec(
            dom,
            out,
            src.shadow_root,
            extra_shadow_roots,
            depth + 1,
            max_depth,
            max_nodes,
        );
        if (sr_new != html_v2.tree.none) {
            out.nodes.items[new_id].shadow_root = sr_new;
            out.nodes.items[sr_new].shadow_host = new_id;
        }
    }

    // Project child list preserving sibling order.
    var child = src.first_child;
    var prev_new: html_v2.tree.NodeId = html_v2.tree.none;
    while (child != dom_none) {
        const child_new = try projectNodeRec(
            dom,
            out,
            child,
            extra_shadow_roots,
            depth + 1,
            max_depth,
            max_nodes,
        );
        if (child_new != html_v2.tree.none) {
            out.nodes.items[child_new].parent = new_id;
            if (prev_new == html_v2.tree.none) {
                out.nodes.items[new_id].first_child = child_new;
            } else {
                out.nodes.items[prev_new].next_sibling = child_new;
                out.nodes.items[child_new].prev_sibling = prev_new;
            }
            out.nodes.items[new_id].last_child = child_new;
            prev_new = child_new;
        }
        const cn = dom.get(child) orelse break;
        child = cn.next_sibling;
    }

    return new_id;
}

/// Serializes the inner HTML of `node_id` using `html_v2.serializeInnerHtml`.
/// When `opts.serializable_shadow_roots` is true, shadow roots marked
/// `shadow_serializable` (or listed in `extra_shadow_roots`) are emitted as
/// Declarative Shadow DOM `<template shadowrootmode="...">` elements.
pub fn serializeInnerHtmlAlloc(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    node_id: NodeId,
    opts: html_v2.SerializeOptions,
    extra_shadow_roots: []const NodeId,
) ![]u8 {
    if (dom.get(node_id) == null) return error.InvalidNode;

    var doc = html_v2.Document{
        .arena = std.heap.ArenaAllocator.init(allocator),
    };
    defer doc.deinit();

    const projected_root = try projectNodeRec(
        dom,
        &doc,
        node_id,
        extra_shadow_roots,
        0,
        @min(opts.max_depth, dom.limits.max_depth),
        dom.limits.max_nodes,
    );
    doc.root = projected_root;

    var effective_opts = opts;
    if (extra_shadow_roots.len > 0) {
        effective_opts.serializable_shadow_roots = true;
    }
    return html_v2.serializeInnerHtml(allocator, &doc, projected_root, effective_opts);
}

/// Serializes `node_id` including its own start/end tags using `html_v2.serializeHtml`.
pub fn serializeOuterHtmlAlloc(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    node_id: NodeId,
    opts: html_v2.SerializeOptions,
) ![]u8 {
    if (dom.get(node_id) == null) return error.InvalidNode;

    var doc = html_v2.Document{
        .arena = std.heap.ArenaAllocator.init(allocator),
    };
    defer doc.deinit();

    const projected_root = try projectNodeRec(
        dom,
        &doc,
        node_id,
        &.{},
        0,
        @min(opts.max_depth, dom.limits.max_depth),
        dom.limits.max_nodes,
    );
    doc.root = projected_root;

    return html_v2.serializeHtml(allocator, &doc, projected_root, opts);
}

fn importParsedNodeDetached(
    dom: *Dom,
    parsed: *const html_v2.Document,
    src_id: html_v2.tree.NodeId,
    depth: usize,
) !NodeId {
    if (depth > dom.limits.max_depth) return error.HierarchyRequestError;
    const src = parsed.get(src_id);

    const new_id: NodeId = switch (src.kind) {
        .element => blk: {
            const eid = try dom.createElement(src.tag);
            for (src.attrs) |sa| {
                try dom.setAttribute(eid, sa.name, sa.value);
            }
            if (src.shadow_root != html_v2.tree.none) {
                const sr_src = parsed.get(src.shadow_root);
                const sr_id = try dom.attachShadow(eid, mapHtmlShadowMode(sr_src.shadow_mode));
                if (dom.getMut(sr_id)) |sr_mut| {
                    sr_mut.shadow_delegates_focus = sr_src.shadow_delegates_focus;
                    sr_mut.shadow_clonable = sr_src.shadow_clonable;
                    sr_mut.shadow_serializable = sr_src.shadow_serializable;
                }
                var sr_child = sr_src.first_child;
                while (sr_child != html_v2.tree.none) {
                    const imported_sr_child = try importParsedNodeDetached(dom, parsed, sr_child, depth + 1);
                    try dom.appendChild(sr_id, imported_sr_child);
                    sr_child = parsed.get(sr_child).next_sibling;
                }
            }
            break :blk eid;
        },
        .text => try dom.createTextNode(src.text),
        .comment => try dom.createComment(src.text),
        .document, .document_fragment, .shadow_root, .doctype => try dom.createDocumentFragment(),
    };

    var child = src.first_child;
    while (child != html_v2.tree.none) {
        const imported_child = try importParsedNodeDetached(dom, parsed, child, depth + 1);
        try dom.appendChild(new_id, imported_child);
        child = parsed.get(child).next_sibling;
    }
    return new_id;
}

fn fragmentRootId(parsed: *const html_v2.Document) html_v2.tree.NodeId {
    // `html_v2.parseFragment` returns a Document whose root's children are the
    // parsed fragment nodes (or wraps in a root html element when needed).
    if (parsed.root != html_v2.tree.none) {
        const root_node = parsed.get(parsed.root);
        if (root_node.kind == .document_fragment or root_node.kind == .document) {
            return parsed.root;
        }
    }
    return parsed.root;
}

/// Replaces all children of `node_id` by parsing `html_fragment` with
/// `html_v2.parseFragment` using `node_id`'s tag name as `FragmentContext`.
pub fn setInnerHtmlWithFragment(
    allocator: std.mem.Allocator,
    dom: *Dom,
    node_id: NodeId,
    html_fragment: []const u8,
) !void {
    const target = dom.get(node_id) orelse return error.InvalidNode;
    const ctx_tag: []const u8 = if (target.kind == .element and target.tag.len > 0)
        target.tag
    else if (target.isShadowRoot() and target.shadow_host != dom_none)
        if (dom.get(target.shadow_host)) |h| (if (h.tag.len > 0) h.tag else "div") else "div"
    else
        "div";

    var parsed = try html_v2.parseFragment(
        allocator,
        html_fragment,
        .{ .tag = ctx_tag },
        dom.limits.htmlLimits(),
    );
    defer parsed.deinit();

    // Remove existing children cleanly.
    while (true) {
        const cur = dom.get(node_id) orelse return error.InvalidNode;
        if (cur.first_child == dom_none) break;
        _ = try dom.removeChild(node_id, cur.first_child);
    }

    const froot = fragmentRootId(&parsed);
    var child = parsed.get(froot).first_child;
    while (child != html_v2.tree.none) {
        const imported = try importParsedNodeDetached(dom, &parsed, child, 0);
        try dom.appendChild(node_id, imported);
        child = parsed.get(child).next_sibling;
    }
    dom.markDirty();
}

/// Replaces `node_id` in its parent by parsing `html_fragment` with
/// `html_v2.parseFragment` using the parent element's tag as `FragmentContext`.
pub fn setOuterHtmlWithFragment(
    allocator: std.mem.Allocator,
    dom: *Dom,
    node_id: NodeId,
    html_fragment: []const u8,
) !void {
    const target = dom.get(node_id) orelse return error.InvalidNode;
    const parent_id = target.parent;
    if (parent_id == dom_none) return error.NoModificationAllowedError;
    const parent = dom.get(parent_id) orelse return error.NoModificationAllowedError;
    if (parent.kind == .document and !parent.isDocumentFragment() and !parent.isShadowRoot()) {
        return error.NoModificationAllowedError;
    }

    const ctx_tag: []const u8 = if (parent.kind == .element and parent.tag.len > 0)
        parent.tag
    else
        "div";

    var parsed = try html_v2.parseFragment(
        allocator,
        html_fragment,
        .{ .tag = ctx_tag },
        dom.limits.htmlLimits(),
    );
    defer parsed.deinit();

    const froot = fragmentRootId(&parsed);
    var child = parsed.get(froot).first_child;
    while (child != html_v2.tree.none) {
        const imported = try importParsedNodeDetached(dom, &parsed, child, 0);
        try dom.insertBefore(parent_id, imported, node_id);
        child = parsed.get(child).next_sibling;
    }
    _ = try dom.removeChild(parent_id, node_id);
    dom.markDirty();
}

pub fn parseInsertPosition(raw: []const u8) ?InsertPosition {
    if (std.ascii.eqlIgnoreCase(raw, "beforebegin")) return .beforebegin;
    if (std.ascii.eqlIgnoreCase(raw, "afterbegin")) return .afterbegin;
    if (std.ascii.eqlIgnoreCase(raw, "beforeend")) return .beforeend;
    if (std.ascii.eqlIgnoreCase(raw, "afterend")) return .afterend;
    return null;
}

/// WHATWG `Element.insertAdjacentHTML(position, text)` backed by `html_v2.parseFragment`.
pub fn insertAdjacentHtmlWithFragment(
    allocator: std.mem.Allocator,
    dom: *Dom,
    target_id: NodeId,
    position_raw: []const u8,
    html_fragment: []const u8,
) !void {
    const pos = parseInsertPosition(position_raw) orelse return error.InvalidPosition;
    const target = dom.get(target_id) orelse return error.InvalidNode;

    const parent_id: NodeId = switch (pos) {
        .beforebegin, .afterend => blk: {
            if (target.parent == dom_none) return error.NoModificationAllowedError;
            break :blk target.parent;
        },
        .afterbegin, .beforeend => target_id,
    };

    const ctx_node = dom.get(parent_id) orelse return error.NoModificationAllowedError;
    const ctx_tag: []const u8 = if (ctx_node.kind == .element and ctx_node.tag.len > 0)
        ctx_node.tag
    else
        "div";

    var parsed = try html_v2.parseFragment(
        allocator,
        html_fragment,
        .{ .tag = ctx_tag },
        dom.limits.htmlLimits(),
    );
    defer parsed.deinit();

    const ref_child: NodeId = switch (pos) {
        .beforebegin => target_id,
        .afterend => target.next_sibling,
        .afterbegin => target.first_child,
        .beforeend => dom_none,
    };

    const froot = fragmentRootId(&parsed);
    var child = parsed.get(froot).first_child;
    while (child != html_v2.tree.none) {
        const imported = try importParsedNodeDetached(dom, &parsed, child, 0);
        if (ref_child == dom_none) {
            try dom.appendChild(parent_id, imported);
        } else {
            try dom.insertBefore(parent_id, imported, ref_child);
        }
        child = parsed.get(child).next_sibling;
    }
    dom.markDirty();
}

// =========================================================================
// CSS cascade resolution (`@container`, `@scope`, Color 4, `light-dark()`)
// and `matchMedia`
// =========================================================================

pub fn evalMatchMedia(
    allocator: std.mem.Allocator,
    query: []const u8,
    media_ctx: css_v2.MediaContext,
) !bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const mq = try css_v2.parser.parseMediaQuery(arena.allocator(), query);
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

/// Computes the full `css_v2.ComputedStyle` for `target_id` in `dom` using
/// `css_v2.cascade.computeElementStyleWithContainers`, resolving ancestor
/// `@container` contexts, `@scope` / `:scope` rules, Color 4 values, and
/// `MediaContext.color_scheme` (`light-dark()`, `prefers-color-scheme`).
pub fn computeElementStyleForDom(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    target_id: NodeId,
    decisions: ?*const StyleDecisions,
    external_stylesheets: []const []const u8,
    media_ctx: css_v2.MediaContext,
    limits: css_v2.Limits,
) !css_v2.ComputedStyle {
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

    var parsed_sheets: std.ArrayList(css_v2.StyleSheet) = .empty;
    defer {
        for (parsed_sheets.items) |*s| s.deinit();
        parsed_sheets.deinit(allocator);
    }

    for (external_stylesheets) |css_text| {
        if (parsed_sheets.items.len >= max_style_sheets) break;
        var sheet = css_v2.parser.parseStylesheet(allocator, css_text, limits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        errdefer sheet.deinit();
        try parsed_sheets.append(allocator, sheet);
    }
    for (style_texts.items) |css_text| {
        if (parsed_sheets.items.len >= max_style_sheets) break;
        var sheet = css_v2.parser.parseStylesheet(allocator, css_text, limits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        errdefer sheet.deinit();
        try parsed_sheets.append(allocator, sheet);
    }

    const sources = try allocator.alloc(css_v2.cascade.StyleSheetSource, parsed_sheets.items.len);
    defer allocator.free(sources);
    for (parsed_sheets.items, 0..) |*s, i| {
        sources[i] = .{ .sheet = s, .origin = .author };
    }

    // 2. Project DOM element nodes into `css_v2.Element` slice.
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
    const css_elems = try sa.alloc(css_v2.Element, elem_to_dom.items.len);

    for (elem_to_dom.items, 0..) |did, ei| {
        const dn = dom.get(did).?;
        const css_attrs = try sa.alloc(css_v2.Attribute, dn.attrs.items.len);
        var id_attr: ?[]const u8 = null;
        var classes_list: std.ArrayList([]const u8) = .empty;
        var state: css_v2.ElementState = .{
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
    var ancestor_styles: std.ArrayList(css_v2.ComputedStyle) = .empty;
    defer {
        for (ancestor_styles.items) |*cs| cs.deinit();
        ancestor_styles.deinit(allocator);
    }

    var containers_top_down: std.ArrayList(css_v2.ContainerContext) = .empty;
    defer containers_top_down.deinit(allocator);

    var containers_nearest: std.ArrayList(css_v2.ContainerContext) = .empty;
    defer containers_nearest.deinit(allocator);

    var inherited_block_w: f32 = media_ctx.viewport_width;

    for (chain.items, 0..) |ei, pos| {
        const did = elem_to_dom.items[ei];
        const inline_style = dom.getAttribute(did, "style");
        const parent_style: ?*const css_v2.ComputedStyle = if (pos > 0)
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

        var style = try css_v2.cascade.computeElementStyleWithContainers(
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
        const lctx = css_v2.LengthContext{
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
            const ctype = css_v2.parseContainerType(ct_raw) orelse .normal;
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

pub fn formatColorAlloc(allocator: std.mem.Allocator, c: css_v2.Color) ![]u8 {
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
    cs: *const css_v2.ComputedStyle,
    prop_name: []const u8,
    scheme: css_v2.ColorScheme,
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

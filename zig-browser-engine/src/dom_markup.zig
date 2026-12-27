const std = @import("std");
const html_mod = @import("html");
const dom_runtime_mod = @import("dom_runtime");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const dom_none = dom_runtime_mod.none;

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

fn mapHtmlShadowMode(mode: ?html_mod.ShadowRootMode) dom_runtime_mod.shadow.ShadowMode {
    return if (mode) |m| switch (m) {
        .open => .open,
        .closed => .closed,
    } else .open;
}

fn mapDomShadowMode(mode: dom_runtime_mod.shadow.ShadowMode) html_mod.ShadowRootMode {
    return switch (mode) {
        .open => .open,
        .closed => .closed,
    };
}

/// What the markup for a node may do where the node is. Only `setHTMLUnsafe` makes shadow roots.
fn limitsAt(dom: *const Dom, id: NodeId, shadow_roots: bool) html_mod.Limits {
    var limits = dom.limits.htmlLimits();
    limits.scripting = !dom.isInert(id);
    limits.shadow_roots = shadow_roots;
    return limits;
}

/// The element that markup for the inside of `id` is parsed as if it was in.
fn contextOf(dom: *const Dom, id: NodeId) html_mod.tree.FragmentContext {
    const n = dom.get(id) orelse return .{ .tag = "body" };
    if (n.isShadowRoot()) return contextOf(dom, n.shadow_host);
    if (n.kind != .element) return .{ .tag = "body" };
    const local = dom_runtime_mod.names.localName(n);
    const namespace = dom_runtime_mod.names.namespaceOf(n) orelse return .{ .tag = "div" };
    if (std.mem.eql(u8, namespace, dom_runtime_mod.names.svg)) return .{ .tag = local, .namespace = .svg };
    if (std.mem.eql(u8, namespace, dom_runtime_mod.names.mathml)) return .{ .tag = local, .namespace = .mathml, .encoding = dom.getAttribute(id, "encoding") };
    return .{ .tag = local };
}

/// Converts a parsed `html_mod.Document` (from `html_mod.parse` or
/// `html_mod.StreamParser.finish`) directly into a live `dom_runtime_mod.Dom`,
/// preserving Declarative Shadow DOM metadata and enforcing DOM limits.
pub fn domFromParsedHtml(
    allocator: std.mem.Allocator,
    parsed: *const html_mod.Document,
    limits: dom_runtime_mod.Limits,
) !Dom {
    var dom = Dom{
        .allocator = allocator,
        .limits = limits,
    };
    errdefer dom.deinit();

    if (parsed.nodes.items.len > limits.max_nodes) return error.NodeLimitExceeded;

    for (parsed.nodes.items) |src| {
        var n = dom_runtime_mod.dom.Node{
            .kind = switch (src.kind) {
                .document, .document_fragment, .shadow_root => .document,
                .doctype => .doctype,
                .element => .element,
                .text => .text,
                .comment => .comment,
                .processing_instruction => .processing_instruction,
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
        if (namespaceUri(src.namespace)) |uri| n.namespace = try allocator.dupe(u8, uri);
        if (src.attrs.len > limits.max_attrs_per_node) return error.AttrLimitExceeded;
        for (src.attrs) |sa| {
            const uri = if (src.namespace == .html) null else dom_runtime_mod.names.ofForeignAttribute(sa.name);
            const own = try dom_runtime_mod.dom.Attr.init(allocator, sa.name, sa.value, uri);
            errdefer own.deinit(allocator);
            try n.attrs.append(allocator, own);
        }
        dom_runtime_mod.scripts.noteParsed(&n);
        _ = try dom.nodes.add(allocator, n);
    }

    dom.root = parsed.root;
    dom.html_id = parsed.html_id;
    dom.head_id = parsed.head_id;
    dom.body_id = parsed.body_id;
    try dom_runtime_mod.documents.takeParsedContents(&dom, parsed);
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
    out: *html_mod.Document,
    src_id: NodeId,
    extra_shadow_roots: []const NodeId,
    depth: usize,
    max_depth: usize,
    max_nodes: usize,
) (error{ OutOfMemory, MaxDepthExceeded, NodeLimitExceeded })!html_mod.tree.NodeId {
    if (depth > max_depth) return error.MaxDepthExceeded;
    if (out.nodes.items.len >= max_nodes) return error.NodeLimitExceeded;

    const src = dom.get(src_id) orelse return html_mod.tree.none;
    const aa = out.arena.allocator();

    const kind: html_mod.tree.NodeKind = if (src.isShadowRoot())
        .shadow_root
    else if (src.isDocumentFragment())
        .document_fragment
    else switch (src.kind) {
        .document => .document,
        .doctype => .doctype,
        .element => .element,
        .text => .text,
        .comment => .comment,
        .processing_instruction => .processing_instruction,
    };

    const attrs = try aa.alloc(html_mod.tokenizer.Attribute, src.attrs.items.len);
    for (src.attrs.items, 0..) |a, i| {
        const prefix, const rest = dom_runtime_mod.names.inMarkup(a);
        attrs[i] = .{
            .name = if (prefix) |text| try std.mem.concat(aa, u8, &.{ text, ":", rest }) else try aa.dupe(u8, rest),
            .value = try aa.dupe(u8, a.value),
        };
    }

    const new_id: html_mod.tree.NodeId = @intCast(out.nodes.items.len);
    try out.nodes.append(aa, .{
        .kind = kind,
        .namespace = if (src.kind != .element or dom_runtime_mod.names.isHtml(src)) .html else .svg,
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
        if (sr_new != html_mod.tree.none) {
            out.nodes.items[new_id].shadow_root = sr_new;
            out.nodes.items[sr_new].shadow_host = new_id;
        }
    }

    if (src.content != dom_none) {
        const content = try projectNodeRec(dom, out, src.content, extra_shadow_roots, depth + 1, max_depth, max_nodes);
        out.nodes.items[new_id].template_content = content;
    }

    // Project child list preserving sibling order.
    var child = src.first_child;
    var prev_new: html_mod.tree.NodeId = html_mod.tree.none;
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
        if (child_new != html_mod.tree.none) {
            out.nodes.items[child_new].parent = new_id;
            if (prev_new == html_mod.tree.none) {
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

/// Serializes the inner HTML of `node_id` using `html_mod.serializeInnerHtml`.
/// When `opts.serializable_shadow_roots` is true, shadow roots marked
/// `shadow_serializable` (or listed in `extra_shadow_roots`) are emitted as
/// Declarative Shadow DOM `<template shadowrootmode="...">` elements.
pub fn serializeInnerHtmlAlloc(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    node_id: NodeId,
    opts: html_mod.SerializeOptions,
    extra_shadow_roots: []const NodeId,
) ![]u8 {
    if (dom.get(node_id) == null) return error.InvalidNode;

    var doc = html_mod.Document{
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
    return html_mod.serializeInnerHtml(allocator, &doc, projected_root, effective_opts);
}

/// Serializes `node_id` including its own start/end tags using `html_mod.serializeHtml`.
pub fn serializeOuterHtmlAlloc(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    node_id: NodeId,
    opts: html_mod.SerializeOptions,
) ![]u8 {
    if (dom.get(node_id) == null) return error.InvalidNode;

    var doc = html_mod.Document{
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

    return html_mod.serializeHtml(allocator, &doc, projected_root, opts);
}

/// Null for HTML.
fn namespaceUri(namespace: html_mod.Namespace) ?[]const u8 {
    return switch (namespace) {
        .html => null,
        .svg => dom_runtime_mod.names.svg,
        .mathml => dom_runtime_mod.names.mathml,
    };
}

fn importParsedNodeDetached(
    dom: *Dom,
    parsed: *const html_mod.Document,
    src_id: html_mod.tree.NodeId,
    depth: usize,
) !NodeId {
    if (depth > dom.limits.max_depth) return error.HierarchyRequestError;
    const src = parsed.get(src_id);

    const new_id: NodeId = switch (src.kind) {
        .element => blk: {
            const eid = if (namespaceUri(src.namespace)) |uri|
                try dom.createElementNs(uri, src.tag)
            else
                try dom.createElement(src.tag);
            // To the parser a colon is a letter as any other.
            dom.getMut(eid).?.prefix_len = 0;
            for (src.attrs) |sa| {
                const uri = if (src.namespace == .html) null else dom_runtime_mod.names.ofForeignAttribute(sa.name);
                try dom.setAttributeNs(eid, uri, sa.name, sa.value);
            }
            // They are there all at once, so none of them has corrected what another one said.
            dom.getMut(eid).?.form_state.forgetValue(dom.allocator);
            dom_runtime_mod.scripts.notePasted(dom.getMut(eid).?);
            if (src.shadow_root != html_mod.tree.none) {
                const sr_src = parsed.get(src.shadow_root);
                const sr_id = try dom.attachShadow(eid, mapHtmlShadowMode(sr_src.shadow_mode));
                if (dom.getMut(sr_id)) |sr_mut| {
                    sr_mut.shadow_delegates_focus = sr_src.shadow_delegates_focus;
                    sr_mut.shadow_clonable = sr_src.shadow_clonable;
                    sr_mut.shadow_serializable = sr_src.shadow_serializable;
                }
                var sr_child = sr_src.first_child;
                while (sr_child != html_mod.tree.none) {
                    const imported_sr_child = try importParsedNodeDetached(dom, parsed, sr_child, depth + 1);
                    try dom.appendChild(sr_id, imported_sr_child);
                    sr_child = parsed.get(sr_child).next_sibling;
                }
            }
            if (src.template_content != html_mod.tree.none) {
                const content = dom.get(eid).?.content;
                var inner = parsed.get(src.template_content).first_child;
                while (inner != html_mod.tree.none) : (inner = parsed.get(inner).next_sibling) {
                    try dom.appendChild(content, try importParsedNodeDetached(dom, parsed, inner, depth + 1));
                }
            }
            break :blk eid;
        },
        .text => try dom.createTextNode(src.text),
        .comment => try dom.createComment(src.text),
        .processing_instruction => try dom.createProcessingInstruction(src.tag, src.text),
        .doctype => try dom.createDoctype(src.text),
        .document, .document_fragment, .shadow_root => try dom.createDocumentFragment(),
    };

    var child = src.first_child;
    while (child != html_mod.tree.none) {
        const imported_child = try importParsedNodeDetached(dom, parsed, child, depth + 1);
        try dom.appendChild(new_id, imported_child);
        child = parsed.get(child).next_sibling;
    }
    return new_id;
}

/// Fills a new document with what `text` says as a whole page. No script runs there.
pub fn parseInto(dom: *Dom, document: NodeId, text: []const u8, shadow_roots: bool) !void {
    var parsed = try html_mod.parse(dom.allocator, text, limitsAt(dom, document, shadow_roots));
    defer parsed.deinit();
    var child = parsed.get(parsed.root).first_child;
    while (child != html_mod.tree.none) : (child = parsed.get(child).next_sibling) {
        try dom.appendChild(document, try importParsedNodeDetached(dom, &parsed, child, 0));
    }
}

fn fragmentRootId(parsed: *const html_mod.Document) html_mod.tree.NodeId {
    // `html_mod.parseFragment` returns a Document whose root's children are the
    // parsed fragment nodes (or wraps in a root html element when needed).
    if (parsed.root != html_mod.tree.none) {
        const root_node = parsed.get(parsed.root);
        if (root_node.kind == .document_fragment or root_node.kind == .document) {
            return parsed.root;
        }
    }
    return parsed.root;
}

/// Replaces what is in `element_id`, or in the content of a template, by `html_fragment` as it is
/// parsed there.
pub fn setInnerHtmlWithFragment(
    allocator: std.mem.Allocator,
    dom: *Dom,
    element_id: NodeId,
    html_fragment: []const u8,
    shadow_roots: bool,
) !void {
    const target = dom.get(element_id) orelse return error.InvalidNode;
    const node_id = if (target.content != dom_none) target.content else element_id;

    var parsed = try html_mod.parseFragment(
        allocator,
        html_fragment,
        contextOf(dom, element_id),
        limitsAt(dom, element_id, shadow_roots),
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
    while (child != html_mod.tree.none) {
        const imported = try importParsedNodeDetached(dom, &parsed, child, 0);
        try dom.appendChild(node_id, imported);
        child = parsed.get(child).next_sibling;
    }
    dom.markDirty();
}

/// Replaces `node_id` in its parent by parsing `html_fragment` with
/// `html_mod.parseFragment` using the parent element's tag as `FragmentContext`.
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

    var parsed = try html_mod.parseFragment(
        allocator,
        html_fragment,
        contextOf(dom, parent_id),
        limitsAt(dom, parent_id, false),
    );
    defer parsed.deinit();

    const froot = fragmentRootId(&parsed);
    var child = parsed.get(froot).first_child;
    while (child != html_mod.tree.none) {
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

/// WHATWG `Element.insertAdjacentHTML(position, text)` backed by `html_mod.parseFragment`.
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

    var parsed = try html_mod.parseFragment(
        allocator,
        html_fragment,
        contextOf(dom, parent_id),
        limitsAt(dom, parent_id, false),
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
    while (child != html_mod.tree.none) {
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

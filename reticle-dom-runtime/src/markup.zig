const std = @import("std");
const html_mod = @import("html");
const shadow = @import("shadow.zig");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");
const node_store = @import("node_store.zig");
const node_position = @import("node_position.zig");
const changed_files = @import("changed_files.zig");
const changed_scripts = @import("changed_scripts.zig");
const changed_styles = @import("changed_styles.zig");
const custom_elements = @import("custom_elements.zig");
const text_content = @import("text_content.zig");
const mutation_notify = @import("mutation_notify.zig");
const focus_mod = @import("focus.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;
const InsertPosition = node_mod.InsertPosition;
const Node = node_mod.Node;
const rollbackNodes = node_store.rollbackNodes;
const validateInsertChildDepth = node_position.validateInsertChildDepth;
const noteStyleChange = changed_styles.noteStyleChange;
const noteInsertedStyles = changed_styles.noteInsertedStyles;
const collectDirectChildren = text_content.collectDirectChildren;
const removeAllChildren = text_content.removeAllChildren;
const notifyChildList = mutation_notify.notifyChildList;
const revalidateFocus = focus_mod.revalidateFocus;

fn appendEscapedText(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}

fn appendEscapedAttr(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '"' => try out.appendSlice(allocator, "&quot;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}

pub fn mapHtmlShadowMode(mode: ?html_mod.tree.ShadowRootMode) shadow.ShadowMode {
    return switch (mode orelse .open) {
        .open => .open,
        .closed => .closed,
    };
}

/// The element and document in which to parse markup for the inside of `id`.
pub fn fragmentContext(self: *const Dom, id: NodeId) html_mod.tree.FragmentContext {
    const n = self.get(id) orelse return .{ .tag = "body" };
    if (n.isShadowRoot()) return fragmentContext(self, n.shadow_host);
    const mode = self.nodes.at(self.documentOf(id)).document_mode;
    if (n.kind != .element) return .{ .tag = "body", .mode = mode };
    const namespace = names.namespaceOf(n) orelse return .{ .tag = "div", .mode = mode };
    var context: html_mod.tree.FragmentContext = .{ .tag = names.localName(n), .mode = mode };
    if (std.mem.eql(u8, namespace, names.svg)) context.namespace = .svg;
    if (std.mem.eql(u8, namespace, names.mathml)) {
        context.namespace = .mathml;
        context.encoding = self.getAttribute(id, "encoding");
    }
    return context;
}

pub fn insertAdjacentHTML(
    self: *Dom,
    target_id: NodeId,
    position: InsertPosition,
    html_fragment: []const u8,
) !void {
    const target = self.get(target_id) orelse return error.InvalidNode;
    if (target.kind != .element) return error.InvalidNode;

    const dest_parent: NodeId = switch (position) {
        .beforebegin, .afterend => blk: {
            const pid = target.parent;
            if (pid == none) return error.HierarchyRequestError;
            const p = self.get(pid) orelse return error.HierarchyRequestError;
            if (p.kind == .document and !p.is_document_fragment) return error.HierarchyRequestError;
            break :blk pid;
        },
        .afterbegin, .beforeend => target_id,
    };
    const ref_child: NodeId = switch (position) {
        .beforebegin => target_id,
        .afterbegin => target.first_child,
        .beforeend => none,
        .afterend => target.next_sibling,
    };

    var parsed = try html_mod.parseFragment(self.allocator, html_fragment, self.fragmentContext(dest_parent), self.limits.htmlLimits());
    defer parsed.deinit();

    var imported = try importChildren(self, &parsed, parsed.root, dest_parent);
    defer imported.deinit(self.allocator);
    if (imported.items.len == 0) return;

    // Splice imported nodes atomically before ref_child in dest_parent.
    const prev_sib: NodeId = if (ref_child != none)
        self.get(ref_child).?.prev_sibling
    else
        self.get(dest_parent).?.last_child;

    const first_imp = imported.items[0];
    const last_imp = imported.items[imported.items.len - 1];

    for (imported.items, 0..) |nid, idx| {
        const mn = self.getMut(nid).?;
        mn.parent = dest_parent;
        mn.prev_sibling = if (idx == 0) prev_sib else imported.items[idx - 1];
        mn.next_sibling = if (idx + 1 < imported.items.len) imported.items[idx + 1] else ref_child;
    }

    if (prev_sib != none) {
        self.getMut(prev_sib).?.next_sibling = first_imp;
    } else {
        self.getMut(dest_parent).?.first_child = first_imp;
    }
    if (ref_child != none) {
        self.getMut(ref_child).?.prev_sibling = last_imp;
    } else {
        self.getMut(dest_parent).?.last_child = last_imp;
    }

    revalidateFocus(self);
    self.markDirty();
    noteStyleChange(self, dest_parent);
    for (imported.items) |nid| noteInsertedStyles(self, nid);
    try notifyChildList(self, dest_parent, imported.items, &.{}, prev_sib, ref_child);
}

/// Where the markup of an element is: in the content of a template, or in itself.
fn insideOf(self: *const Dom, id: NodeId) NodeId {
    const content = self.nodes.at(id).content;
    return if (content != none) content else id;
}

pub fn getInnerHTML(self: *const Dom, allocator: std.mem.Allocator, id: NodeId) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (self.get(id) == null) return error.InvalidNode;
    const n = self.nodes.at(insideOf(self, id));
    var child = n.first_child;
    while (child != none) {
        try serializeNode(self, child, allocator, &out, 0);
        child = self.nodes.at(child).next_sibling;
    }
    return out.toOwnedSlice(allocator);
}

fn serializeNode(
    self: *const Dom,
    id: NodeId,
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    depth: usize,
) !void {
    if (depth > self.limits.max_depth) return;
    const n = self.get(id) orelse return;
    switch (n.kind) {
        .text => try appendEscapedText(allocator, out, n.text),
        .comment => {
            try out.appendSlice(allocator, "<!--");
            try out.appendSlice(allocator, n.text);
            try out.appendSlice(allocator, "-->");
        },
        .processing_instruction => for ([_][]const u8{ "<?", n.tag, " ", n.text, "?>" }) |part| try out.appendSlice(allocator, part),
        .element => {
            try out.append(allocator, '<');
            for (names.qualifiedParts(n)) |part| try out.appendSlice(allocator, part);
            for (n.attrs.items) |a| {
                try out.append(allocator, ' ');
                const prefix, const rest = names.inMarkup(a);
                if (prefix) |text| {
                    try out.appendSlice(allocator, text);
                    try out.append(allocator, ':');
                }
                try out.appendSlice(allocator, rest);
                try out.appendSlice(allocator, "=\"");
                try appendEscapedAttr(allocator, out, a.value);
                try out.append(allocator, '"');
            }
            try out.append(allocator, '>');
            if (!html_mod.tree.isVoidElement(n.tag)) {
                var child = self.nodes.at(insideOf(self, id)).first_child;
                while (child != none) {
                    try serializeNode(self, child, allocator, out, depth + 1);
                    child = self.nodes.at(child).next_sibling;
                }
                try out.appendSlice(allocator, "</");
                for (names.qualifiedParts(n)) |part| try out.appendSlice(allocator, part);
                try out.append(allocator, '>');
            }
        },
        .document, .doctype => {},
    }
}

pub fn setInnerHTML(self: *Dom, target: NodeId, html_fragment: []const u8) !void {
    if (self.get(target) == null) return error.InvalidNode;
    const id = insideOf(self, target);
    const n = self.nodes.at(id);
    if (n.kind != .element and n.kind != .document) return error.HierarchyRequestError;

    var parsed = try html_mod.parseFragment(self.allocator, html_fragment, self.fragmentContext(target), self.limits.htmlLimits());
    defer parsed.deinit();

    var removed_list: std.ArrayList(NodeId) = .empty;
    defer removed_list.deinit(self.allocator);
    if (self.nodes.observers.items.len > 0) {
        try collectDirectChildren(self, id, &removed_list);
    }
    var added_list = try importChildren(self, &parsed, parsed.root, id);
    defer added_list.deinit(self.allocator);

    removeAllChildren(self, id);
    for (added_list.items, 0..) |added, i| {
        const node = self.getMut(added).?;
        node.parent = id;
        node.prev_sibling = if (i == 0) none else added_list.items[i - 1];
        node.next_sibling = if (i + 1 < added_list.items.len) added_list.items[i + 1] else none;
    }
    if (added_list.items.len > 0) {
        const parent = self.getMut(id).?;
        parent.first_child = added_list.items[0];
        parent.last_child = added_list.items[added_list.items.len - 1];
    }
    revalidateFocus(self);
    self.markDirty();
    noteStyleChange(self, id);
    for (added_list.items) |added| noteInsertedStyles(self, added);
    // One record for the whole replacement.
    if (removed_list.items.len > 0 or added_list.items.len > 0) {
        try notifyChildList(self, id, added_list.items, removed_list.items, none, none);
    }
}

/// Copies the children of `src_parent` into nodes without a parent that fit under `dest_parent`.
/// The document keeps none of them if that fails.
fn importChildren(self: *Dom, parsed: *const html_mod.Document, src_parent: html_mod.tree.NodeId, dest_parent: NodeId) !std.ArrayList(NodeId) {
    const made = self.nodes.made;
    errdefer rollbackNodes(self, made);
    var imported: std.ArrayList(NodeId) = .empty;
    errdefer imported.deinit(self.allocator);
    var child = parsed.get(src_parent).first_child;
    while (child != html_mod.tree.none) : (child = parsed.get(child).next_sibling) {
        const id = try importSubtreeDetached(self, parsed, child, 0);
        try validateInsertChildDepth(self, dest_parent, id);
        try documents.adopt(self, id, documents.documentOf(self, dest_parent));
        try imported.append(self.allocator, id);
    }
    var added = self.nodes.iteratorFrom(made);
    while (added.next()) |entry| if (self.hasAttribute(entry.id, "style")) changed_styles.noteStyleAttribute(self, entry.id);
    changed_files.noteMade(self, made);
    try custom_elements.noteMade(self, made);
    return imported;
}

fn importSubtreeDetached(self: *Dom, parsed: *const html_mod.Document, src_id: html_mod.tree.NodeId, depth: usize) !NodeId {
    if (depth > self.limits.max_depth) return error.HierarchyRequestError;
    const src = parsed.get(src_id);

    var n = Node{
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
        .shadow_declarative = src.kind == .shadow_root,
        .shadow_mode = mapHtmlShadowMode(src.shadow_mode),
        .shadow_delegates_focus = src.shadow_delegates_focus,
        .shadow_clonable = src.shadow_clonable,
        .shadow_serializable = src.shadow_serializable,
    };
    var transferred = false;
    errdefer if (!transferred) n.deinit(self.allocator);

    if (src.tag.len > 0) n.tag = try self.allocator.dupe(u8, src.tag);
    if (src.text.len > 0) n.text = try self.allocator.dupe(u8, src.text);
    if (src.namespace != .html) n.namespace = try self.allocator.dupe(u8, if (src.namespace == .svg) names.svg else names.mathml);
    if (src.attrs.len > self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
    for (src.attrs) |sa| {
        self.nodes.used_names.note(sa.name, sa.value);
        const own = try node_mod.Attr.init(self.allocator, sa.name, sa.value, if (src.namespace == .html) null else names.ofForeignAttribute(sa.name));
        errdefer own.deinit(self.allocator);
        try n.attrs.append(self.allocator, own);
    }

    changed_scripts.notePasted(&n);
    try custom_elements.noteParsed(self, &n);
    const new_id = try node_store.addElement(self, n);
    transferred = true;

    if (src.kind == .element and src.shadow_root != html_mod.tree.none) {
        const sr_new = try importSubtreeDetached(self, parsed, src.shadow_root, depth + 1);
        self.getMut(new_id).?.shadow_root = sr_new;
        self.getMut(sr_new).?.shadow_host = new_id;
    }

    try importInto(self, parsed, src.first_child, new_id, depth + 1);
    if (src.template_content != html_mod.tree.none) {
        const content = self.nodes.at(new_id).content;
        if (content != none) try importInto(self, parsed, parsed.get(src.template_content).first_child, content, depth + 1);
    }
    return new_id;
}

/// Copies a node and those after it into one that has no children yet.
fn importInto(self: *Dom, parsed: *const html_mod.Document, first: html_mod.tree.NodeId, parent: NodeId, depth: usize) anyerror!void {
    var child = first;
    while (child != html_mod.tree.none) : (child = parsed.get(child).next_sibling) {
        const id = try importSubtreeDetached(self, parsed, child, depth);
        try documents.adopt(self, id, documents.documentOf(self, parent));
        const p = self.nodes.at(parent);
        const last = p.last_child;
        if (last != none) self.nodes.at(last).next_sibling = id else p.first_child = id;
        p.last_child = id;
        const n = self.nodes.at(id);
        n.parent = parent;
        n.prev_sibling = last;
    }
}

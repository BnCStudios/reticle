const std = @import("std");
const dom_rt = @import("dom_runtime");
const layout_mod = @import("layout");
const render_mod = @import("render");
const json_rpc = @import("json_rpc.zig");
const input = @import("input.zig");

pub const max_ax_nodes: usize = 4_096;

pub const RectLookup = struct {
    page: ?*const render_mod.PageContext,
    doc: *const dom_rt.Dom,

    fn bounds(page: *const render_mod.PageContext, id: layout_mod.NodeId) ?layout_mod.Rect {
        _ = page.tree.getNode(id) orelse return null;
        return render_mod.client_rects.bounds(page, id, .document) catch null;
    }

    pub fn rectForDomNode(self: RectLookup, dom_id: dom_rt.NodeId) ?layout_mod.Rect {
        const page = self.page orelse return null;
        const n = self.doc.get(dom_id) orelse return null;
        if (n.kind != .element) return null;

        // The engine numbers the elements, so it knows the box of each.
        if (page.boxes.count() > 0) {
            return bounds(page, page.boxes.get(dom_id) orelse return null);
        }

        // Match by `id` attribute first if present.
        if (self.doc.getAttribute(dom_id, "id")) |elem_id| {
            if (elem_id.len > 0) {
                if (page.findLayoutNodeById(elem_id)) |li| {
                    return bounds(page, li);
                }
            }
        }

        // Fallback: match by nth element index in document order.
        const target_ord = elementOrderIndex(self.doc, dom_id) orelse return null;
        var seen_ord: usize = 0;
        for (page.doc.nodes.items, 0..) |pn, p_dom_idx| {
            if (pn.kind != .element) continue;
            if (seen_ord == target_ord) {
                return bounds(page, page.ownBox(@intCast(p_dom_idx)) orelse return null);
            }
            seen_ord += 1;
        }
        return null;
    }
};

pub fn elementOrderIndex(doc: *const dom_rt.Dom, target_id: dom_rt.NodeId) ?usize {
    if (doc.root == dom_rt.none) return null;
    var counter: usize = 0;
    return findElemOrdRec(doc, doc.root, target_id, &counter, 0);
}

fn findElemOrdRec(
    doc: *const dom_rt.Dom,
    cur: dom_rt.NodeId,
    target_id: dom_rt.NodeId,
    counter: *usize,
    depth: usize,
) ?usize {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(cur) orelse return null;
    if (n.kind == .element) {
        if (cur == target_id) return counter.*;
        counter.* += 1;
    }
    var child = n.first_child;
    while (child != dom_rt.none) {
        if (findElemOrdRec(doc, child, target_id, counter, depth + 1)) |found| return found;
        child = doc.nodes.at(child).next_sibling;
    }
    return null;
}

/// Serializes `{ "nodes": [ ... ] }` for CDP `Accessibility.getFullAXTree`. Clients call node 0 `first_node`.
pub fn buildFullAXTreeJson(
    allocator: std.mem.Allocator,
    doc: *const dom_rt.Dom,
    page: ?*const render_mod.PageContext,
    focused_node: ?dom_rt.NodeId,
    first_node: u64,
) ![]u8 {
    var w = json_rpc.JsonWriter.init(allocator);
    errdefer w.deinit();

    const lookup = RectLookup{ .page = page, .doc = doc };
    var count: usize = 0;
    var first = true;

    try w.raw("{\"nodes\":[");
    if (doc.root != dom_rt.none) {
        try emitAXSubtree(allocator, doc, doc.root, lookup, focused_node, first_node, &w, &count, &first, 0);
    }
    try w.raw("]}");
    return w.toOwnedSlice();
}

fn emitAXSubtree(
    allocator: std.mem.Allocator,
    doc: *const dom_rt.Dom,
    id: dom_rt.NodeId,
    lookup: RectLookup,
    focused_node: ?dom_rt.NodeId,
    first_node: u64,
    w: *json_rpc.JsonWriter,
    count: *usize,
    first: *bool,
    depth: usize,
) !void {
    if (depth > doc.limits.max_depth or count.* >= max_ax_nodes) return;
    const n = doc.get(id) orelse return;
    if (isIgnoredNode(doc, id, n)) return;

    if (!first.*) try w.byte(',');
    first.* = false;
    count.* += 1;

    const role = computeRole(doc, id, n);
    const focusable = isFocusable(doc, id, n);
    const focused = focused_node != null and focused_node.? == id;

    const name_owned = try computeAccessibleName(allocator, doc, id, n);
    defer allocator.free(name_owned);

    const value_owned = try computeAccessibleValue(allocator, doc, id, n);
    defer if (value_owned) |v| allocator.free(v);

    // Collect non-ignored direct child IDs.
    var child_ids: std.ArrayList(dom_rt.NodeId) = .empty;
    defer child_ids.deinit(allocator);
    var ch = n.first_child;
    while (ch != dom_rt.none) {
        const cn = doc.get(ch) orelse break;
        if (!isIgnoredNode(doc, ch, cn)) {
            try child_ids.append(allocator, ch);
        }
        ch = cn.next_sibling;
    }

    try w.raw("{\"nodeId\":\"");
    try w.int(first_node + id);
    try w.raw("\",\"backendDOMNodeId\":");
    try w.int(first_node + id);
    try w.raw(",\"ignored\":false,\"role\":{\"type\":\"role\",\"value\":");
    try w.string(role);
    try w.raw("},\"name\":{\"type\":\"computedString\",\"value\":");
    try w.string(name_owned);
    try w.byte('}');

    if (value_owned) |val| {
        try w.raw(",\"value\":{\"type\":\"string\",\"value\":");
        try w.string(val);
        try w.byte('}');
    }

    try w.raw(",\"focusable\":");
    try w.boolean(focusable);
    if (focused) {
        try w.raw(",\"focused\":true");
    }

    if (n.kind == .element and dom_rt.forms.isDisabled(doc, id)) {
        try w.raw(",\"disabled\":true");
    }

    if (n.kind == .element and std.mem.eql(u8, n.tag, "input")) {
        const t = doc.getAttribute(id, "type") orelse "text";
        if (std.ascii.eqlIgnoreCase(t, "checkbox") or std.ascii.eqlIgnoreCase(t, "radio")) {
            try w.raw(",\"checked\":");
            try w.boolean(dom_rt.forms.isChecked(doc, id));
        }
    }

    if (lookup.rectForDomNode(id)) |rect| {
        try w.raw(",\"boundingBox\":{\"x\":");
        try w.float(rect.x);
        try w.raw(",\"y\":");
        try w.float(rect.y);
        try w.raw(",\"width\":");
        try w.float(rect.w);
        try w.raw(",\"height\":");
        try w.float(rect.h);
        try w.byte('}');
    }

    try w.raw(",\"childIds\":[");
    for (child_ids.items, 0..) |cid, idx| {
        if (idx > 0) try w.byte(',');
        try w.byte('"');
        try w.int(first_node + cid);
        try w.byte('"');
    }
    try w.raw("]}");

    for (child_ids.items) |cid| {
        try emitAXSubtree(allocator, doc, cid, lookup, focused_node, first_node, w, count, first, depth + 1);
    }
}

/// Whether the markup alone leaves a node and all in it out of the tree.
pub fn isIgnoredNode(doc: *const dom_rt.Dom, id: dom_rt.NodeId, n: *const dom_rt.Node) bool {
    switch (n.kind) {
        .doctype, .comment, .processing_instruction => return true,
        .text => {
            const trimmed = std.mem.trim(u8, n.text, " \t\r\n");
            return trimmed.len == 0;
        },
        .element => {
            if (doc.getAttribute(id, "aria-hidden")) |ah| {
                if (std.ascii.eqlIgnoreCase(ah, "true")) return true;
            }
            if (doc.hasAttribute(id, "hidden")) return true;
            return std.mem.eql(u8, n.tag, "head") or
                std.mem.eql(u8, n.tag, "style") or
                std.mem.eql(u8, n.tag, "script") or
                std.mem.eql(u8, n.tag, "meta") or
                std.mem.eql(u8, n.tag, "link") or
                std.mem.eql(u8, n.tag, "title") or
                std.mem.eql(u8, n.tag, "noscript") or
                std.mem.eql(u8, n.tag, "template");
        },
        .document => return false,
    }
}

pub fn computeRole(doc: *const dom_rt.Dom, id: dom_rt.NodeId, n: *const dom_rt.Node) []const u8 {
    return switch (n.kind) {
        .document => "RootWebArea",
        .text => "StaticText",
        .element => blk: {
            if (doc.getAttribute(id, "role")) |r| {
                // The later ones are for browsers that do not know the first.
                var roles = std.mem.tokenizeAny(u8, r, " \t\r\n\x0c");
                if (roles.next()) |first| break :blk first;
            }
            if (std.mem.eql(u8, n.tag, "a")) break :blk if (doc.hasAttribute(id, "href")) "link" else "generic";
            if (std.mem.eql(u8, n.tag, "button")) break :blk "button";
            if (std.mem.eql(u8, n.tag, "input")) {
                const t = doc.getAttribute(id, "type") orelse "text";
                if (std.ascii.eqlIgnoreCase(t, "checkbox")) break :blk "checkbox";
                if (std.ascii.eqlIgnoreCase(t, "radio")) break :blk "radio";
                for ([_][]const u8{ "submit", "button", "reset", "image", "file" }) |kind| if (std.ascii.eqlIgnoreCase(t, kind)) break :blk "button";
                if (std.ascii.eqlIgnoreCase(t, "number")) break :blk "spinbutton";
                if (std.ascii.eqlIgnoreCase(t, "search")) break :blk "searchbox";
                if (std.ascii.eqlIgnoreCase(t, "range")) break :blk "slider";
                break :blk "textbox";
            }
            if (std.mem.eql(u8, n.tag, "textarea")) break :blk "textbox";
            if (std.mem.eql(u8, n.tag, "select")) break :blk if (doc.hasAttribute(id, "multiple")) "listbox" else "combobox";
            if (std.mem.eql(u8, n.tag, "option")) break :blk "option";
            if (std.mem.eql(u8, n.tag, "h1") or std.mem.eql(u8, n.tag, "h2") or
                std.mem.eql(u8, n.tag, "h3") or std.mem.eql(u8, n.tag, "h4") or
                std.mem.eql(u8, n.tag, "h5") or std.mem.eql(u8, n.tag, "h6")) break :blk "heading";
            if (std.mem.eql(u8, n.tag, "nav")) break :blk "navigation";
            if (std.mem.eql(u8, n.tag, "main")) break :blk "main";
            if (std.mem.eql(u8, n.tag, "header")) break :blk "banner";
            if (std.mem.eql(u8, n.tag, "footer")) break :blk "contentinfo";
            if (std.mem.eql(u8, n.tag, "aside")) break :blk "complementary";
            if (std.mem.eql(u8, n.tag, "ul") or std.mem.eql(u8, n.tag, "ol")) break :blk "list";
            if (std.mem.eql(u8, n.tag, "li")) break :blk "listitem";
            if (std.mem.eql(u8, n.tag, "img")) break :blk "image";
            if (std.mem.eql(u8, n.tag, "form")) break :blk "form";
            if (std.mem.eql(u8, n.tag, "p")) break :blk "paragraph";
            if (std.mem.eql(u8, n.tag, "table")) break :blk "table";
            if (std.mem.eql(u8, n.tag, "tr")) break :blk "row";
            if (std.mem.eql(u8, n.tag, "td")) break :blk "cell";
            if (std.mem.eql(u8, n.tag, "th")) break :blk "columnheader";
            break :blk "generic";
        },
        .doctype, .comment, .processing_instruction => "none",
    };
}

fn isFocusable(doc: *const dom_rt.Dom, id: dom_rt.NodeId, n: *const dom_rt.Node) bool {
    if (n.kind != .element) return false;
    if (dom_rt.forms.isDisabled(doc, id)) return false;
    if (doc.hasAttribute(id, "tabindex")) return true;
    if (std.mem.eql(u8, n.tag, "a") and doc.hasAttribute(id, "href")) return true;
    return std.mem.eql(u8, n.tag, "button") or
        std.mem.eql(u8, n.tag, "input") or
        std.mem.eql(u8, n.tag, "select") or
        std.mem.eql(u8, n.tag, "textarea");
}

pub fn computeAccessibleName(allocator: std.mem.Allocator, doc: *const dom_rt.Dom, id: dom_rt.NodeId, n: *const dom_rt.Node) ![]u8 {
    switch (n.kind) {
        .text => {
            const trimmed = std.mem.trim(u8, n.text, " \t\r\n");
            return allocator.dupe(u8, trimmed);
        },
        .document => {
            // Use <title> text if present.
            const titles = try doc.getElementsByTagName(allocator, "title");
            defer allocator.free(titles);
            if (titles.len > 0) {
                return doc.getTextContent(allocator, titles[0]);
            }
            return allocator.dupe(u8, "");
        },
        .element => {
            if (doc.getAttribute(id, "aria-label")) |v| {
                if (v.len > 0) return allocator.dupe(u8, v);
            }
            if (doc.getAttribute(id, "alt")) |v| {
                if (v.len > 0) return allocator.dupe(u8, v);
            }
            if (doc.getAttribute(id, "title")) |v| {
                if (v.len > 0) return allocator.dupe(u8, v);
            }
            if (doc.getAttribute(id, "placeholder")) |v| {
                if (v.len > 0) return allocator.dupe(u8, v);
            }
            if (std.mem.eql(u8, n.tag, "button") or std.mem.eql(u8, n.tag, "a") or
                std.mem.eql(u8, n.tag, "h1") or std.mem.eql(u8, n.tag, "h2") or
                std.mem.eql(u8, n.tag, "h3") or std.mem.eql(u8, n.tag, "h4") or
                std.mem.eql(u8, n.tag, "h5") or std.mem.eql(u8, n.tag, "h6") or
                std.mem.eql(u8, n.tag, "label") or std.mem.eql(u8, n.tag, "option"))
            {
                const raw = try doc.getTextContent(allocator, id);
                defer allocator.free(raw);
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                return allocator.dupe(u8, trimmed);
            }
            return allocator.dupe(u8, "");
        },
        .doctype, .comment, .processing_instruction => return allocator.dupe(u8, ""),
    }
}

fn computeAccessibleValue(allocator: std.mem.Allocator, doc: *const dom_rt.Dom, id: dom_rt.NodeId, n: *const dom_rt.Node) !?[]u8 {
    if (n.kind != .element) return null;
    if (std.mem.eql(u8, n.tag, "input") or std.mem.eql(u8, n.tag, "textarea") or std.mem.eql(u8, n.tag, "select")) {
        const val = try dom_rt.forms.getValue(doc, allocator, id);
        if (!std.mem.eql(u8, n.tag, "input") or
            !std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "text", "password")) return val;
        defer allocator.free(val);
        // Like the screen, the tree never says what was typed. Chrome counts UTF-16 units here.
        const bullets = try allocator.alloc([3]u8, input.utf16Length(val));
        @memset(bullets, "\u{2022}".*);
        return std.mem.sliceAsBytes(bullets);
    }
    return null;
}

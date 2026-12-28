const std = @import("std");
const html_mod = @import("html");
const layout_mod = @import("layout");
const render_mod = @import("render");
const devtools_mod = @import("devtools");
const dom_runtime_mod = @import("dom_runtime");

const json_rpc = devtools_mod.json_rpc;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const known_nodes = @import("known_nodes.zig");

pub fn handleDomGetDocument(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const depth_param = json_rpc.getIntParam(params, "depth") orelse 2;
    const max_depth: usize = if (depth_param < 0)
        st.dom.limits.max_depth
    else
        @intCast(@min(depth_param, @as(i64, @intCast(st.dom.limits.max_depth))));

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"root\":");
    if (st.dom.root != none) {
        try writeDomNodeJson(&st.dom, &w, st.dom.root, 0, max_depth, .known);
    } else {
        try w.nullVal();
    }
    try w.byte('}');
    const answer = try json_rpc.formatResponse(allocator, req_id, w.buf.items);
    errdefer allocator.free(answer);
    try known_nodes.begin(st, max_depth);
    return answer;
}

pub const Numbers = enum { known, unknown };

/// Chrome gives a node a `nodeId` only once the client has asked for the document. With `.unknown` it
/// is 0.
pub fn writeDomNodeJson(doc: *const Dom, w: *json_rpc.JsonWriter, id: NodeId, depth: usize, max_depth: usize, numbers: Numbers) !void {
    const n = doc.get(id) orelse {
        try w.nullVal();
        return;
    };

    const node_type = n.nodeType();

    try w.raw("{\"nodeId\":");
    try w.int(if (numbers == .known) id else 0);
    try w.raw(",\"backendNodeId\":");
    try w.int(id);
    try w.raw(",\"nodeType\":");
    try w.int(node_type);
    try w.raw(",\"nodeName\":");
    switch (n.kind) {
        .document => try w.string("#document"),
        .text => try w.string(if (n.is_cdata) "#cdata-section" else "#text"),
        .processing_instruction => try w.string(n.tag),
        .comment => try w.string("#comment"),
        .doctype => try w.string("html"),
        .element => {
            var upper_buf: [64]u8 = undefined;
            const nlen = @min(n.tag.len, upper_buf.len);
            for (n.tag[0..nlen], 0..) |c, i| upper_buf[i] = std.ascii.toUpper(c);
            try w.string(upper_buf[0..nlen]);
        },
    }
    try w.raw(",\"localName\":");
    try w.string(if (n.kind == .element) n.tag else "");
    try w.raw(",\"nodeValue\":");
    try w.string(if (n.isCharacterData()) n.text else "");

    var child_count: usize = 0;
    var ch = n.first_child;
    while (ch != none) : (ch = doc.nodes.at(ch).next_sibling) {
        child_count += 1;
    }
    try w.raw(",\"childNodeCount\":");
    try w.int(child_count);

    if (n.kind == .element) {
        try w.raw(",\"attributes\":[");
        for (n.attrs.items, 0..) |a, idx| {
            if (idx > 0) try w.byte(',');
            try w.string(a.name);
            try w.byte(',');
            try w.string(a.value);
        }
        try w.byte(']');
    }

    if (depth < max_depth and child_count > 0) {
        try w.raw(",\"children\":[");
        var first = true;
        ch = n.first_child;
        while (ch != none) : (ch = doc.nodes.at(ch).next_sibling) {
            if (!first) try w.byte(',');
            first = false;
            try writeDomNodeJson(doc, w, ch, depth + 1, max_depth, numbers);
        }
        try w.byte(']');
    }
    try w.byte('}');
}

fn resolveSubtreeNodeId(doc: *const Dom, params: ?std.json.ObjectMap) ?NodeId {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse return doc.root;
    const nid = std.math.cast(NodeId, nid_i) orelse return null;
    if (doc.get(nid) == null) return null;
    return nid;
}

pub fn handleDomQuerySelector(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const scope = resolveSubtreeNodeId(&st.dom, params) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const sel = json_rpc.getStringParam(params, "selector") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
    };

    const all = st.dom.querySelectorAll(allocator, sel) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
    };
    defer allocator.free(all);

    var found: NodeId = 0;
    for (all) |cand| {
        if (scope == st.dom.root or (cand != scope and st.dom.isAncestor(scope, cand))) {
            found = cand;
            break;
        }
    }
    if (found != 0) try known_nodes.introduce(st, found);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"nodeId\":");
    try w.int(found);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn handleDomQuerySelectorAll(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const scope = resolveSubtreeNodeId(&st.dom, params) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const sel = json_rpc.getStringParam(params, "selector") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
    };

    const all = st.dom.querySelectorAll(allocator, sel) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
    };
    defer allocator.free(all);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"nodeIds\":[");
    var first = true;
    for (all) |cand| {
        if (scope == st.dom.root or (cand != scope and st.dom.isAncestor(scope, cand))) {
            if (!first) try w.byte(',');
            first = false;
            try known_nodes.introduce(st, cand);
            try w.int(cand);
        }
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn handleDomGetOuterHTML(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid = resolveSubtreeNodeId(&st.dom, params) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const n = st.dom.get(nid).?;

    var html_out: std.ArrayList(u8) = .empty;
    defer html_out.deinit(allocator);

    if (n.kind == .document) {
        const inner = try st.dom.getInnerHTML(allocator, nid);
        defer allocator.free(inner);
        try html_out.appendSlice(allocator, inner);
    } else if (n.kind == .text) {
        try appendEscapedText(allocator, &html_out, n.text);
    } else if (n.kind == .element) {
        try html_out.append(allocator, '<');
        for (dom_runtime_mod.names.qualifiedParts(n)) |part| try html_out.appendSlice(allocator, part);
        for (n.attrs.items) |a| {
            try html_out.append(allocator, ' ');
            try html_out.appendSlice(allocator, a.name);
            try html_out.appendSlice(allocator, "=\"");
            try appendEscapedAttr(allocator, &html_out, a.value);
            try html_out.append(allocator, '"');
        }
        try html_out.append(allocator, '>');
        if (!html_mod.tree.isVoidElement(n.tag)) {
            const inner = try st.dom.getInnerHTML(allocator, nid);
            defer allocator.free(inner);
            try html_out.appendSlice(allocator, inner);
            try html_out.appendSlice(allocator, "</");
            for (dom_runtime_mod.names.qualifiedParts(n)) |part| try html_out.appendSlice(allocator, part);
            try html_out.append(allocator, '>');
        }
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"outerHTML\":");
    try w.string(html_out.items);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn handleDomSetAttributeValue(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    const name = json_rpc.getStringParam(params, "name") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing name");
    };
    const value = json_rpc.getStringParam(params, "value") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing value");
    };
    const nid = std.math.cast(NodeId, nid_i) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    st.dom.setAttribute(nid, name, value) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Failed to set attribute");
    };
    st.layout_dirty = true;
    try st.bridge.documentChanged(.undefined);
    st.devtools.known_nodes.clear(st.devtools.allocator);
    try st.devtools.events.push("DOM.documentUpdated", "{}");
    return json_rpc.formatResponse(allocator, req_id, "{}");
}

/// Finds the layout box of a live element through the node id that `serializeDomForRender`
/// stamps on it. Matching by `id` attribute would return the wrong box for duplicate ids.
pub fn findLayoutNodeForDom(page: *const render_mod.PageContext, dom_id: NodeId) ?layout_mod.NodeId {
    var buf: [16]u8 = undefined;
    const want = std.fmt.bufPrint(&buf, "{d}", .{dom_id}) catch return null;
    for (page.layout_to_dom.items, 0..) |render_id, li| {
        if (render_id == html_mod.tree.none) continue;
        const stamp = page.doc.getAttr(render_id, "data-zbe-nid") orelse continue;
        if (std.mem.eql(u8, stamp, want)) return @intCast(li);
    }
    return null;
}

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

const std = @import("std");
const html_v2 = @import("html_v2");
const layout_v2 = @import("layout_v2");
const render_v2 = @import("render_v2");
const devtools_v2 = @import("devtools_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");
const bridge_mod = @import("../bridge.zig");
const runtime_mod = @import("runtime.zig");

const json_rpc = devtools_v2.json_rpc;
const Dom = dom_runtime_v2.Dom;
const NodeId = dom_runtime_v2.NodeId;
const none = dom_runtime_v2.none;
const writeRemoteObject = runtime_mod.writeRemoteObject;

pub fn handleDomGetDocument(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    try st.bridge.syncWrappersToDom();
    const depth_param = json_rpc.getIntParam(params, "depth") orelse -1;
    const max_depth: usize = if (depth_param < 0)
        st.dom.limits.max_depth
    else
        @intCast(@min(depth_param, @as(i64, @intCast(st.dom.limits.max_depth))));

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"root\":");
    if (st.dom.root != none) {
        try writeDomNodeJson(&st.dom, &w, st.dom.root, 0, max_depth);
    } else {
        try w.nullVal();
    }
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn writeDomNodeJson(doc: *const Dom, w: *json_rpc.JsonWriter, id: NodeId, depth: usize, max_depth: usize) !void {
    const n = doc.get(id) orelse {
        try w.nullVal();
        return;
    };

    const node_type: u8 = switch (n.kind) {
        .element => 1,
        .text => 3,
        .comment => 8,
        .document => 9,
        .doctype => 10,
    };

    try w.raw("{\"nodeId\":");
    try w.int(id);
    try w.raw(",\"backendNodeId\":");
    try w.int(id);
    try w.raw(",\"nodeType\":");
    try w.int(node_type);
    try w.raw(",\"nodeName\":");
    switch (n.kind) {
        .document => try w.string("#document"),
        .text => try w.string("#text"),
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
    try w.string(if (n.kind == .text or n.kind == .comment) n.text else "");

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

    var child_count: usize = 0;
    var ch = n.first_child;
    while (ch != none) : (ch = doc.nodes.items[ch].next_sibling) {
        child_count += 1;
    }
    try w.raw(",\"childNodeCount\":");
    try w.int(child_count);

    if (depth < max_depth and child_count > 0) {
        try w.raw(",\"children\":[");
        var first = true;
        ch = n.first_child;
        while (ch != none) : (ch = doc.nodes.items[ch].next_sibling) {
            if (!first) try w.byte(',');
            first = false;
            try writeDomNodeJson(doc, w, ch, depth + 1, max_depth);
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
    try st.bridge.syncWrappersToDom();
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
    try st.bridge.syncWrappersToDom();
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
    try st.bridge.syncWrappersToDom();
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
        try html_out.appendSlice(allocator, n.tag);
        for (n.attrs.items) |a| {
            try html_out.append(allocator, ' ');
            try html_out.appendSlice(allocator, a.name);
            try html_out.appendSlice(allocator, "=\"");
            try appendEscapedAttr(allocator, &html_out, a.value);
            try html_out.append(allocator, '"');
        }
        try html_out.append(allocator, '>');
        if (!html_v2.tree.isVoidElement(n.tag)) {
            const inner = try st.dom.getInnerHTML(allocator, nid);
            defer allocator.free(inner);
            try html_out.appendSlice(allocator, inner);
            try html_out.appendSlice(allocator, "</");
            try html_out.appendSlice(allocator, n.tag);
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
    try st.bridge.refreshAllWrappers();
    try st.devtools.events.push("DOM.documentUpdated", "{}");
    return json_rpc.formatResponse(allocator, req_id, "{}");
}

pub fn handleDomGetBoxModel(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    const nid = std.math.cast(NodeId, nid_i) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    if (st.dom.get(nid) == null) {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
    }

    const page = try engine.ensureLayout();
    const li = findLayoutNodeForDom(page, nid) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
    };
    const ln = page.tree.getNode(li) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
    };

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"model\":{\"content\":");
    try writeQuad(&w, ln.geom.content);
    try w.raw(",\"padding\":");
    try writeQuad(&w, ln.geom.padding);
    try w.raw(",\"border\":");
    try writeQuad(&w, ln.geom.border);
    try w.raw(",\"margin\":");
    try writeQuad(&w, ln.geom.margin);
    try w.raw(",\"width\":");
    try w.int(@as(i64, @intFromFloat(@round(ln.geom.border.w))));
    try w.raw(",\"height\":");
    try w.int(@as(i64, @intFromFloat(@round(ln.geom.border.h))));
    try w.raw("}}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

/// Finds the layout box of a live element through the node id that `serializeDomForRender`
/// stamps on it. Matching by `id` attribute would return the wrong box for duplicate ids.
pub fn findLayoutNodeForDom(page: *const render_v2.PageContext, dom_id: NodeId) ?layout_v2.NodeId {
    var buf: [16]u8 = undefined;
    const want = std.fmt.bufPrint(&buf, "{d}", .{dom_id}) catch return null;
    for (page.layout_to_dom.items, 0..) |render_id, li| {
        if (render_id == html_v2.tree.none) continue;
        const stamp = page.doc.getAttr(render_id, "data-zbe-nid") orelse continue;
        if (std.mem.eql(u8, stamp, want)) return @intCast(li);
    }
    return null;
}

fn writeQuad(w: *json_rpc.JsonWriter, r: layout_v2.Rect) !void {
    try w.byte('[');
    try w.float(r.x);
    try w.byte(',');
    try w.float(r.y);
    try w.byte(',');
    try w.float(r.right());
    try w.byte(',');
    try w.float(r.y);
    try w.byte(',');
    try w.float(r.right());
    try w.byte(',');
    try w.float(r.bottom());
    try w.byte(',');
    try w.float(r.x);
    try w.byte(',');
    try w.float(r.bottom());
    try w.byte(']');
}

pub fn handleDomResolveNode(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    const nid = std.math.cast(NodeId, nid_i) orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    if (st.dom.get(nid) == null) {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
    }
    const wrapped = try st.bridge.wrapNode(nid);
    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"object\":");
    try writeRemoteObject(st, &w, wrapped, false);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn handleDomFocus(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const nid: NodeId = if (json_rpc.getStringParam(params, "objectId")) |oid| blk: {
        const val = st.devtools.lookupRemoteObject(oid) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown objectId");
        };
        break :blk bridge_mod.extractNodeId(val) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Object is not a node");
        };
    } else blk: {
        const nid_i = json_rpc.getIntParam(params, "nodeId") orelse json_rpc.getIntParam(params, "backendNodeId") orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
        };
        break :blk std.math.cast(NodeId, nid_i) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
        };
    };
    const focused = engine.focusNode(nid) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    if (!focused) {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, "Element is not focusable");
    }
    return json_rpc.formatResponse(allocator, req_id, "{}");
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

const std = @import("std");
const html_mod = @import("html");
const layout_mod = @import("layout");
const dom_rt = @import("dom_runtime");
const json_rpc = @import("json_rpc.zig");
const session = @import("session.zig");
const session_layout = @import("session_layout.zig");

const DevToolsSession = session.DevToolsSession;
const ensureLayout = session_layout.ensureLayout;
const findLayoutNodeForDom = session_layout.findLayoutNodeForDom;

pub fn handleDomGetDocument(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const depth_param = json_rpc.getIntParam(params, "depth") orelse -1;
    const max_depth: usize = if (depth_param < 0) self.doc.limits.max_depth else @intCast(@min(depth_param, @as(i64, @intCast(self.doc.limits.max_depth))));

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try w.raw("{\"root\":");
    if (self.doc.root != dom_rt.none) {
        try writeDomNodeJson(self, &w, self.doc.root, 0, max_depth);
    } else {
        try w.raw("null");
    }
    try w.byte('}');
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

fn writeDomNodeJson(self: *const DevToolsSession, w: *json_rpc.JsonWriter, id: dom_rt.NodeId, depth: usize, max_depth: usize) !void {
    const n = self.doc.get(id) orelse {
        try w.nullVal();
        return;
    };

    const node_type = n.nodeType();

    try w.raw("{\"nodeId\":");
    try w.int(id);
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
    while (ch != dom_rt.none) : (ch = self.doc.nodes.at(ch).next_sibling) {
        child_count += 1;
    }
    try w.raw(",\"childNodeCount\":");
    try w.int(child_count);

    if (depth < max_depth and child_count > 0) {
        try w.raw(",\"children\":[");
        var first = true;
        ch = n.first_child;
        while (ch != dom_rt.none) : (ch = self.doc.nodes.at(ch).next_sibling) {
            if (!first) try w.byte(',');
            first = false;
            try writeDomNodeJson(self, w, ch, depth + 1, max_depth);
        }
        try w.byte(']');
    }
    try w.byte('}');
}

fn resolveSubtreeNodeId(self: *const DevToolsSession, params: ?std.json.ObjectMap) ?dom_rt.NodeId {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse return self.doc.root;
    if (nid_i < 0 or nid_i > std.math.maxInt(dom_rt.NodeId)) return null;
    const nid: dom_rt.NodeId = @intCast(nid_i);
    if (self.doc.get(nid) == null) return null;
    return nid;
}

pub fn handleDomQuerySelector(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const scope = resolveSubtreeNodeId(self, params) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const sel = json_rpc.getStringParam(params, "selector") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
    };

    const all = self.doc.querySelectorAll(self.allocator, sel) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
    };
    defer self.allocator.free(all);

    var found: dom_rt.NodeId = 0;
    for (all) |cand| {
        if (scope == self.doc.root or (cand != scope and self.doc.isAncestor(scope, cand))) {
            found = cand;
            break;
        }
    }

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try w.raw("{\"nodeId\":");
    try w.int(found);
    try w.byte('}');
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

pub fn handleDomQuerySelectorAll(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const scope = resolveSubtreeNodeId(self, params) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const sel = json_rpc.getStringParam(params, "selector") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing selector");
    };

    const all = self.doc.querySelectorAll(self.allocator, sel) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid CSS selector");
    };
    defer self.allocator.free(all);

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try w.raw("{\"nodeIds\":[");
    var first = true;
    for (all) |cand| {
        if (scope == self.doc.root or (cand != scope and self.doc.isAncestor(scope, cand))) {
            if (!first) try w.byte(',');
            first = false;
            try w.int(cand);
        }
    }
    try w.raw("]}");
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

pub fn handleDomGetOuterHTML(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const nid = resolveSubtreeNodeId(self, params) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const n = self.doc.get(nid).?;

    var html_out: std.ArrayList(u8) = .empty;
    defer html_out.deinit(self.allocator);

    if (n.kind == .document) {
        const inner = try self.doc.getInnerHTML(self.allocator, nid);
        defer self.allocator.free(inner);
        try html_out.appendSlice(self.allocator, inner);
    } else if (n.kind == .text) {
        try html_out.appendSlice(self.allocator, n.text);
    } else if (n.kind == .element) {
        try html_out.append(self.allocator, '<');
        for (dom_rt.names.qualifiedParts(n)) |part| try html_out.appendSlice(self.allocator, part);
        for (n.attrs.items) |a| {
            try html_out.append(self.allocator, ' ');
            try html_out.appendSlice(self.allocator, a.name);
            try html_out.appendSlice(self.allocator, "=\"");
            try html_out.appendSlice(self.allocator, a.value);
            try html_out.append(self.allocator, '"');
        }
        try html_out.append(self.allocator, '>');
        if (!html_mod.tree.isVoidElement(n.tag)) {
            const inner = try self.doc.getInnerHTML(self.allocator, nid);
            defer self.allocator.free(inner);
            try html_out.appendSlice(self.allocator, inner);
            try html_out.appendSlice(self.allocator, "</");
            for (dom_rt.names.qualifiedParts(n)) |part| try html_out.appendSlice(self.allocator, part);
            try html_out.append(self.allocator, '>');
        }
    }

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try w.raw("{\"outerHTML\":");
    try w.string(html_out.items);
    try w.byte('}');
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

pub fn handleDomSetAttributeValue(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    const name = json_rpc.getStringParam(params, "name") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing name");
    };
    const value = json_rpc.getStringParam(params, "value") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing value");
    };
    if (nid_i < 0 or nid_i > std.math.maxInt(dom_rt.NodeId)) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    }
    const nid: dom_rt.NodeId = @intCast(nid_i);
    self.doc.setAttribute(nid, name, value) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Failed to set attribute");
    };
    self.invalidateLayout();
    try self.events.push("DOM.documentUpdated", "{}");
    return json_rpc.formatResponse(self.allocator, req_id, "{}");
}

pub fn handleDomGetBoxModel(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    if (nid_i < 0 or nid_i > std.math.maxInt(dom_rt.NodeId)) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    }
    const nid: dom_rt.NodeId = @intCast(nid_i);
    if (self.doc.get(nid) == null) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
    }

    const page = try ensureLayout(self);
    const li = findLayoutNodeForDom(self, page, nid) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
    };
    const ln = page.tree.getNode(li) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Could not compute box model");
    };

    var w = json_rpc.JsonWriter.init(self.allocator);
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
    try w.int(std.math.lossyCast(i64, @round(ln.geom.border.w)));
    try w.raw(",\"height\":");
    try w.int(std.math.lossyCast(i64, @round(ln.geom.border.h)));
    try w.raw("}}");
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

fn writeQuad(w: *json_rpc.JsonWriter, r: layout_mod.Rect) !void {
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

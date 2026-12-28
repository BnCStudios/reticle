const std = @import("std");
const css_mod = @import("css");
const dom_rt = @import("dom_runtime");
const json_rpc = @import("json_rpc.zig");
const session = @import("session.zig");

const DevToolsSession = session.DevToolsSession;

const ua_css =
    \\html, body, div, header, nav, main, section, article, aside, footer, ul, ol, li, p, h1, h2, h3, h4, h5, h6, form, figure, blockquote, pre { display: block; }
    \\head, style, script, meta, link, title, noscript, template { display: none; }
    \\body { margin: 0; color: #111111; font-size: 16px; }
    \\h1 { font-size: 32px; margin-top: 12px; margin-bottom: 12px; }
    \\h2 { font-size: 24px; margin-top: 10px; margin-bottom: 10px; }
    \\h3 { font-size: 18px; margin-top: 8px; margin-bottom: 8px; }
    \\p { margin-top: 8px; margin-bottom: 8px; }
    \\span, a, strong, b, em, i, code, small, label { display: inline; }
    \\a { color: #1a56db; }
    \\img, svg { display: inline-block; }
    \\input, button, select, textarea { display: inline-block; box-sizing: border-box; font-size: 14px; }
;

fn collectDomElements(
    doc: *const dom_rt.Dom,
    cur: dom_rt.NodeId,
    aa: std.mem.Allocator,
    out_ids: *std.ArrayList(dom_rt.NodeId),
    node_to_elem: dom_rt.NodeTable.PerNode(?usize),
    depth: usize,
) !void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    if (n.kind == .element) {
        node_to_elem.ptr(cur).* = out_ids.items.len;
        try out_ids.append(aa, cur);
    }
    var ch = n.first_child;
    while (ch != dom_rt.none) : (ch = doc.nodes.at(ch).next_sibling) {
        try collectDomElements(doc, ch, aa, out_ids, node_to_elem, depth + 1);
    }
}

const CssContext = struct {
    arena: std.heap.ArenaAllocator,
    sheets: std.ArrayList(css_mod.StyleSheet),
    origins: std.ArrayList(css_mod.Origin),
    elems: []css_mod.Element,
    node_to_elem: dom_rt.NodeTable.PerNode(?usize),

    fn deinit(self: *CssContext) void {
        for (self.sheets.items) |*s| s.deinit();
        self.arena.deinit();
    }
};

fn buildCssContext(self: *const DevToolsSession) !CssContext {
    var arena = std.heap.ArenaAllocator.init(self.allocator);
    errdefer arena.deinit();
    const aa = arena.allocator();

    var sheets: std.ArrayList(css_mod.StyleSheet) = .empty;
    errdefer for (sheets.items) |*s| s.deinit();
    var origins: std.ArrayList(css_mod.Origin) = .empty;

    const ua_sheet = try css_mod.parser.parseStylesheet(self.allocator, ua_css, .{});
    try sheets.append(aa, ua_sheet);
    try origins.append(aa, .user_agent);

    const style_nodes = try self.doc.getElementsByTagName(aa, "style");
    for (style_nodes) |sid| {
        if (sheets.items.len >= self.limits.max_stylesheets) break;
        const text = try self.doc.getTextContent(aa, sid);
        if (text.len > 0) {
            const sh = try css_mod.parser.parseStylesheet(self.allocator, text, .{});
            try sheets.append(aa, sh);
            try origins.append(aa, .author);
        }
    }

    var elem_ids: std.ArrayList(dom_rt.NodeId) = .empty;
    const node_to_elem = try self.doc.nodes.perNode(?usize, aa, null);
    if (self.doc.root != dom_rt.none) {
        try collectDomElements(&self.doc, self.doc.root, aa, &elem_ids, node_to_elem, 0);
    }

    const css_elems = try aa.alloc(css_mod.Element, elem_ids.items.len);
    for (elem_ids.items, 0..) |nid, ei| {
        const node = self.doc.nodes.at(nid);
        const attrs = try aa.alloc(css_mod.Attribute, node.attrs.items.len);
        for (node.attrs.items, 0..) |a, ai| {
            attrs[ai] = .{ .name = a.localName(), .namespace = a.uri() orelse "", .value = a.value };
        }
        var cls: std.ArrayList([]const u8) = .empty;
        if (self.doc.getAttribute(nid, "class")) |raw_cls| {
            var it = std.mem.tokenizeAny(u8, raw_cls, " \t\r\n");
            while (it.next()) |tok| try cls.append(aa, tok);
        }
        const parent_ei: ?usize = node_to_elem.get(node.parent) orelse null;
        var prev_ei: ?usize = null;
        var ps = node.prev_sibling;
        while (ps != dom_rt.none) : (ps = self.doc.nodes.at(ps).prev_sibling) {
            if (self.doc.nodes.at(ps).kind == .element) {
                prev_ei = node_to_elem.ptr(ps).*;
                break;
            }
        }
        var next_ei: ?usize = null;
        var ns = node.next_sibling;
        while (ns != dom_rt.none) : (ns = self.doc.nodes.at(ns).next_sibling) {
            if (self.doc.nodes.at(ns).kind == .element) {
                next_ei = node_to_elem.ptr(ns).*;
                break;
            }
        }
        css_elems[ei] = .{
            .tag = node.tag,
            .namespace = dom_rt.names.namespaceOf(node) orelse "",
            .has_exact_names = node.in_xml,
            .is_document_element = self.doc.isDocument(node.parent),
            .id = self.doc.getAttribute(nid, "id"),
            .classes = cls.items,
            .attrs = attrs,
            .state = .{
                .hover = node.hover,
                .focus = node.focus,
                .disabled = dom_rt.forms.isDisabled(&self.doc, nid),
                .checked = dom_rt.forms.isChecked(&self.doc, nid),
            },
            .parent = parent_ei,
            .prev_sibling = prev_ei,
            .next_sibling = next_ei,
        };
    }

    return .{
        .arena = arena,
        .sheets = sheets,
        .origins = origins,
        .elems = css_elems,
        .node_to_elem = node_to_elem,
    };
}

pub fn handleCssGetComputedStyle(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    if (nid_i < 0 or nid_i > std.math.maxInt(dom_rt.NodeId)) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    }
    const nid: dom_rt.NodeId = @intCast(nid_i);
    const n = self.doc.get(nid) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
    };
    if (n.kind != .element) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Node is not an element");
    }

    var ctx = try buildCssContext(self);
    defer ctx.deinit();
    const aa = ctx.arena.allocator();

    const eidx = (ctx.node_to_elem.get(nid) orelse null) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Element not in document");
    };

    const sources = try aa.alloc(css_mod.cascade.StyleSheetSource, ctx.sheets.items.len);
    for (ctx.sheets.items, 0..) |*s, i| {
        sources[i] = .{ .sheet = s, .origin = ctx.origins.items[i] };
    }

    const media_ctx = css_mod.MediaContext{
        .viewport_width = @floatFromInt(self.viewport_width),
        .viewport_height = @floatFromInt(self.viewport_height),
        .color_scheme = .light,
    };

    var style = try css_mod.cascade.computeElementStyle(
        self.allocator,
        ctx.elems,
        eidx,
        sources,
        self.doc.getAttribute(nid, "style"),
        null,
        media_ctx,
        .{},
    );
    defer style.deinit();

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try w.raw("{\"computedStyle\":[");
    var first = true;
    var it = style.properties.iterator();
    while (it.next()) |kv| {
        if (!first) try w.byte(',');
        first = false;
        try w.raw("{\"name\":");
        try w.string(kv.key_ptr.*);
        try w.raw(",\"value\":");
        try w.string(kv.value_ptr.*);
        try w.byte('}');
    }
    try w.raw("]}");
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

pub fn handleCssGetMatchedStyles(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    if (nid_i < 0 or nid_i > std.math.maxInt(dom_rt.NodeId)) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    }
    const nid: dom_rt.NodeId = @intCast(nid_i);
    const n = self.doc.get(nid) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown nodeId");
    };
    if (n.kind != .element) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Node is not an element");
    }

    var ctx = try buildCssContext(self);
    defer ctx.deinit();
    const aa = ctx.arena.allocator();

    const eidx = (ctx.node_to_elem.get(nid) orelse null) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Element not in document");
    };

    const media_ctx = css_mod.MediaContext{
        .viewport_width = @floatFromInt(self.viewport_width),
        .viewport_height = @floatFromInt(self.viewport_height),
        .color_scheme = .light,
    };

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();
    try w.raw("{\"inlineStyle\":{\"cssProperties\":[");
    if (self.doc.getAttribute(nid, "style")) |inline_raw| {
        const decls = try css_mod.parser.parseInlineDeclarations(aa, inline_raw, .{});
        for (decls, 0..) |d, di| {
            if (di > 0) try w.byte(',');
            try w.raw("{\"name\":");
            try w.string(d.property);
            try w.raw(",\"value\":");
            try w.string(d.value);
            try w.byte('}');
        }
    }
    try w.raw("]},\"matchedCSSRules\":[");

    var first_rule = true;
    for (ctx.sheets.items, 0..) |*sheet, si| {
        const origin_str = if (ctx.origins.items[si] == .user_agent) "user-agent" else "regular";
        for (sheet.rules) |rule| {
            if (!rule.matchesMedia(media_ctx)) continue;
            var matched_sel: ?[]const u8 = null;
            for (rule.selectors) |sel_str| {
                const parsed_sel = css_mod.selector.parseSelector(aa, sel_str, 4) catch continue;
                if (css_mod.selector.matches(parsed_sel, ctx.elems, eidx)) {
                    matched_sel = sel_str;
                    break;
                }
            }
            if (matched_sel) |ms| {
                if (!first_rule) try w.byte(',');
                first_rule = false;
                try w.raw("{\"rule\":{\"origin\":");
                try w.string(origin_str);
                try w.raw(",\"selectorList\":{\"text\":");
                try w.string(ms);
                try w.raw("},\"style\":{\"cssProperties\":[");
                for (rule.declarations, 0..) |d, di| {
                    if (di > 0) try w.byte(',');
                    try w.raw("{\"name\":");
                    try w.string(d.property);
                    try w.raw(",\"value\":");
                    try w.string(d.value);
                    try w.byte('}');
                }
                try w.raw("]}}}");
            }
        }
    }
    try w.raw("]}");
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

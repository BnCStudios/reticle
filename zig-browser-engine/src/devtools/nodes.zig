//! What a client asks of one node, which it names by a handle or a number.

const std = @import("std");
const devtools_mod = @import("devtools");
const dom_runtime_mod = @import("dom_runtime");
const layout_mod = @import("layout");
const render_mod = @import("render");
const box_metrics = @import("../bridge/box_metrics.zig");
const host_fn = @import("../bridge/host_fn.zig");
const viewport_api = @import("../bridge/viewport_api.zig");
const contexts = @import("contexts.zig");
const dom = @import("dom.zig");
const mirror = @import("mirror.zig");
const Request = @import("request.zig").Request;
const runtime = @import("runtime.zig");

const Writer = devtools_mod.json_rpc.JsonWriter;
const NodeId = dom_runtime_mod.NodeId;
const Rect = layout_mod.Rect;
const client_rects = render_mod.client_rects;

const Named = union(enum) { node: NodeId, wrong: []const u8 };

fn nodeOf(it: Request) Named {
    if (it.string("objectId")) |id| return switch (it.engine.state.devtools.findRemoteObject(id)) {
        .value => |val| if (host_fn.extractNodeId(val)) |node| .{ .node = node } else .{ .wrong = "Object id doesn't reference a Node" },
        .missing => |why| .{ .wrong = why },
    };
    const number = it.int("nodeId") orelse it.int("backendNodeId") orelse
        return .{ .wrong = "Either nodeId, backendNodeId or objectId must be specified" };
    const node = std.math.cast(NodeId, number) orelse return .{ .wrong = "Could not find node with given id" };
    return if (it.engine.state.dom.get(node) == null) .{ .wrong = "Could not find node with given id" } else .{ .node = node };
}

pub fn describe(it: Request) ![]u8 {
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const st = it.engine.state;
    const asked = it.int("depth") orelse 0;
    const deepest: i64 = @intCast(st.dom.limits.max_depth);
    var w: Writer = .init(it.allocator);
    defer w.deinit();
    try w.raw("{\"node\":");
    try dom.writeDomNodeJson(&st.dom, &w, node, 0, @intCast(if (asked < 0) deepest else @min(asked, deepest)), .unknown);
    if (node == st.dom.root) {
        // Members of a document go before the end of the object.
        w.buf.items.len -= 1;
        for ([_][]const u8{ "documentURL", "baseURL" }) |name| {
            try w.byte(',');
            try w.fieldName(name);
            try w.string(st.current_url);
        }
        try w.raw(if (viewport_api.isQuirky(&st.dom)) ",\"xmlVersion\":\"\",\"compatibilityMode\":\"QuirksMode\"}" else ",\"xmlVersion\":\"\",\"compatibilityMode\":\"NoQuirksMode\"}");
    }
    try w.byte('}');
    return devtools_mod.json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

pub fn resolve(it: Request) ![]u8 {
    if (!contexts.isKnown(it, "executionContextId")) return it.refuse("Node with given id does not belong to the document");
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const wrapped = try it.engine.state.bridge.wrapNode(node);
    var w: Writer = .init(it.allocator);
    defer w.deinit();
    try w.raw("{\"object\":");
    mirror.write(it.engine, &w, wrapped, .handle) catch |err| return runtime.refusal(it, err);
    try w.byte('}');
    return devtools_mod.json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

/// Where the viewport shows the boxes of a node.
pub fn getContentQuads(it: Request) ![]u8 {
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const page = try it.engine.ensureLayout();
    const box = page.boxes.get(node) orelse return it.refuse("Could not compute content quads.");
    const rects = try client_rects.ofBox(it.allocator, page, box, .viewport);
    defer it.allocator.free(rects);
    if (rects.len == 0) return it.refuse("Could not compute content quads.");
    var w: Writer = .init(it.allocator);
    defer w.deinit();
    try w.raw("{\"quads\":[");
    for (rects, 0..) |rect, i| {
        if (i > 0) try w.byte(',');
        try writeQuad(&w, rect);
    }
    try w.raw("]}");
    return devtools_mod.json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

pub fn getBoxModel(it: Request) ![]u8 {
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const page = try it.engine.ensureLayout();
    const box = page.boxes.get(node) orelse return it.refuse("Could not compute box model.");
    const geom = page.tree.nodes.items[box].geom;
    var w: Writer = .init(it.allocator);
    defer w.deinit();
    try w.raw("{\"model\":{");
    inline for (.{ "content", "padding", "border", "margin" }) |name| {
        try w.fieldName(name);
        try writeQuad(&w, client_rects.shown(page, box, @field(geom, name)));
        try w.byte(',');
    }
    try w.raw("\"width\":");
    try w.number(@round(geom.border.w));
    try w.raw(",\"height\":");
    try w.number(@round(geom.border.h));
    try w.raw("}}");
    return devtools_mod.json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

/// Four corners, clockwise from the top left one.
fn writeQuad(w: *Writer, r: Rect) !void {
    for ([8]f32{ r.x, r.y, r.right(), r.y, r.right(), r.bottom(), r.x, r.bottom() }, 0..) |at, i| {
        try w.byte(if (i == 0) '[' else ',');
        try w.number(if (std.math.isFinite(at)) at else 0);
    }
    try w.byte(']');
}

pub fn scrollIntoView(it: Request) ![]u8 {
    if (it.params) |params| if (params.get("rect") != null) return it.refuse("Only a whole node can be scrolled into view");
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const st = it.engine.state;
    if (!st.dom.isConnected(node)) return it.refuse("Node is detached from document");
    st.js.resetInstructionCount();
    if (!(box_metrics.scrollToShow(&st.bridge, node, @splat(.if_needed)) catch |err| return runtime.refusal(it, err)))
        return it.refuse("Node does not have a layout object");
    return it.done();
}

pub fn focus(it: Request) ![]u8 {
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const has_focused = it.engine.focusNode(node) catch |err| return runtime.refusal(it, err);
    return if (has_focused) it.done() else it.refuse("Element is not focusable");
}

pub fn setFiles(it: Request) ![]u8 {
    return it.refuse("File inputs cannot be filled yet");
}

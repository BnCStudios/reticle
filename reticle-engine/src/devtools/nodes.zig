//! What a client asks of one node, which it names by a handle or a number.

const std = @import("std");
const devtools_mod = @import("devtools");
const dom_runtime_mod = @import("dom_runtime");
const layout_mod = @import("layout");
const render_mod = @import("render");
const box_metrics = @import("../bridge/box_metrics.zig");
const bridge_frames = @import("../bridge/frames.zig");
const host_fn = @import("../bridge/host_fn.zig");
const viewport_api = @import("../bridge/viewport_api.zig");
const contexts = @import("contexts.zig");
const dom = @import("dom.zig");
const EngineState = @import("../engine/state.zig").EngineState;
const frames = @import("frames.zig");
const known_nodes = @import("known_nodes.zig");
const mirror = @import("mirror.zig");
const Request = @import("request.zig").Request;
const runtime = @import("runtime.zig");

const Writer = devtools_mod.json_rpc.JsonWriter;
const NodeId = dom_runtime_mod.NodeId;
const Rect = layout_mod.Rect;
const client_rects = render_mod.client_rects;

pub const Named = union(enum) { node: NodeId, wrong: []const u8 };

/// The node that the parameters name.
pub fn nodeOf(it: Request) Named {
    if (it.string("objectId")) |id| return switch (it.engine.state.devtools.findRemoteObject(id)) {
        .value => |val| if (host_fn.extractNodeId(val)) |node| .{ .node = node } else .{ .wrong = "Object id doesn't reference a Node" },
        .missing => |why| .{ .wrong = why },
    };
    const number = it.int("nodeId") orelse it.int("backendNodeId") orelse
        return .{ .wrong = "Either nodeId, backendNodeId or objectId must be specified" };
    const node = it.engine.state.devtools.nodeAt(number) orelse return .{ .wrong = "Could not find node with given id" };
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
    try dom.writeDomNodeJson(&st.dom, &w, node, 0, @intCast(if (asked < 0) deepest else @min(asked, deepest)), st.devtools.first_node, .unknown);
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
    try writeFrame(st, &w, node);
    try w.byte('}');
    return devtools_mod.json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

/// The element of a frame has the name of that and its document, and the root element of a document the
/// name of the frame that shows it. The object of the node ends `w`.
fn writeFrame(st: *EngineState, w: *Writer, node: NodeId) !void {
    const own = st.bridge.at(node);
    const shown = bridge_frames.of(own, node);
    if (shown == null) {
        const n = own.dom.get(node).?;
        if (n.kind != .element or n.parent != own.dom.root) return;
    }
    const number = if (shown) |frame| frame.number else EngineState.of(own).place.frame;
    const name = try std.json.Stringify.valueAlloc(w.allocator, frames.nameOf(st.devtools, number), .{});
    defer w.allocator.free(name);
    w.buf.items.len -= 1;
    try w.raw(",\"frameId\":");
    try w.raw(name);
    if (shown) |frame| if (frame.window) |window| {
        try w.raw(",\"contentDocument\":");
        try dom.writeDomNodeJson(window.dom, w, window.dom.root, 0, 0, st.devtools.first_node, .unknown);
    };
    try w.byte('}');
}

/// `DOM.getFrameOwner`.
pub fn getFrameOwner(it: Request) ![]u8 {
    const st = it.engine.state;
    const name = it.string("frameId") orelse return it.invalid("frameId: a string is required");
    const number = frames.numberIn(st, name) orelse return it.refuse("Frame with the given id was not found.");
    for (st.page.bridge.shared.bridges.items) |bridge| {
        if (bridge.dom.is_closed) continue;
        for (bridge.frames.items) |*frame| if (frame.number == number) {
            try known_nodes.introduce(st, frame.element);
            const element = st.devtools.numberOf(frame.element);
            return it.answer(.{ .backendNodeId = element, .nodeId = element });
        };
    }
    return it.refuse("Frame with the given id was not found.");
}

pub fn resolve(it: Request) ![]u8 {
    const context = contexts.find(it, "executionContextId") orelse return it.refuse("Node with given id does not belong to the document");
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const wrapped = try context.wrapNode(node);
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
    const n = &page.tree.nodes.items[box];
    var geom = n.geom;
    if (n.next_fragment != layout_mod.invalid_node) {
        geom.border = try client_rects.bounds(page, box, .document);
        geom.padding = geom.border.inset(n.style.border);
        geom.content = geom.padding.inset(n.style.padding);
        geom.margin = geom.border.expand(n.style.margin);
    }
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
    const part: ?Rect = if (it.params) |params| if (params.get("rect")) |given|
        rectOf(given) orelse return it.invalid("rect: four numbers are required")
    else
        null else null;
    const node = switch (nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const st = it.engine.state;
    if (!st.dom.isConnected(node)) return it.refuse("Node is detached from document");
    st.js.resetInstructionCount();
    if (!(box_metrics.scrollToShow(&st.bridge, node, part, @splat(.if_needed)) catch |err| return runtime.refusal(it, err)))
        return it.refuse("Node does not have a layout object");
    return it.done();
}

fn rectOf(given: std.json.Value) ?Rect {
    if (given != .object) return null;
    var rect: Rect = undefined;
    inline for (.{ .{ "x", "x" }, .{ "y", "y" }, .{ "width", "w" }, .{ "height", "h" } }) |side| {
        const asked: f64 = switch (given.object.get(side[0]) orelse return null) {
            .integer => |n| @floatFromInt(n),
            .float => |n| n,
            else => return null,
        };
        // Farther than any page goes, and still a number after sums.
        if (!(@abs(asked) <= 1e9)) return null;
        @field(rect, side[1]) = @floatCast(asked);
    }
    return rect;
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

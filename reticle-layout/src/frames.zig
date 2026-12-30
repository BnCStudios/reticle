//! Boxes whose lines run another way than those around them. While the content of a box is laid out,
//! its children are described in the box's own frame, and the box itself in that of its parent. What
//! is out of flow, and everything before and after layout, is described as it is on the page.

const std = @import("std");
const baseline = @import("baseline.zig");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const float_context = @import("float_context.zig");
const flow = @import("flow.zig");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");
const writing_mode = @import("writing_mode.zig");

const FloatContext = float_context.FloatContext;
const Frame = writing_mode.Frame;
const LayoutError = box.LayoutError;
const LayoutNode = tree_mod.LayoutNode;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const Rect = box.Rect;
const TextMeasurer = text_measure.TextMeasurer;

/// The frame of the content of a box in the frame `around`.
pub fn ownFrame(n: *const LayoutNode, around: Frame) Frame {
    if (n.kind == .text or n.kind == .image) return around;
    return switch (n.style.display) {
        .none, .inline_flow, .table_row_group, .table_header_group, .table_footer_group, .table_row, .table_column, .table_column_group => around,
        else => n.style.writing,
    };
}

/// Whether the lines of a box in flow run across those of its parent.
pub fn isTurned(n: *const LayoutNode) bool {
    return ownFrame(n, n.style.frame).isTurnedFrom(n.style.frame);
}

/// Whether the lines in a box follow each other like those of its parent.
pub fn sharesLines(n: *const LayoutNode) bool {
    return ownFrame(n, n.style.frame).sharesBlockAxis(n.style.frame);
}

/// The frame of the content of a box that is described as on the page.
pub fn frameIn(tree: *const LayoutTree, id: NodeId) Frame {
    var cur = id;
    while (cur < tree.nodes.items.len) : (cur = tree.nodes.items[cur].parent) {
        const n = &tree.nodes.items[cur];
        // What does not say one itself goes with whatever is around it.
        const some = ownFrame(n, .page);
        if (some.same(ownFrame(n, .{ .rtl = true }))) return some;
    }
    return .page;
}

fn isOutOfFlow(s: *const style_mod.LayoutStyle) bool {
    return s.position == .absolute or s.position == .fixed;
}

/// Settles what another writing mode than that of the parent means for a box itself.
pub fn prepare(tree: *LayoutTree, id: NodeId, around: Frame, depth: usize) void {
    if (depth > box.max_depth) return;
    const n = &tree.nodes.items[id];
    if (n.kind == .element and n.style.writing.mode != around.mode) switch (n.style.display) {
        .inline_flow => n.style.display = .inline_block,
        .block => n.style.flow_root = true,
        else => {},
    };
    const own = ownFrame(n, around);
    for (n.children.items) |child| prepare(tree, child, own, depth + 1);
}

pub fn restate(n: *LayoutNode, to: Frame) void {
    if (n.style.frame.isTurnedFrom(to)) {
        n.natural.is_turned = !n.natural.is_turned;
        std.mem.swap(?f32, &n.definite_width, &n.definite_height);
    }
    writing_mode.restate(&n.style, to);
}

/// Describes what is in flow in `id` in the frames that it is laid out in.
pub fn enter(tree: *LayoutTree, id: NodeId, own: Frame, depth: usize) void {
    if (depth > box.max_depth) return;
    for (tree.nodes.items[id].children.items) |child| {
        const n = &tree.nodes.items[child];
        if (isOutOfFlow(&n.style)) continue;
        restate(n, own);
        enter(tree, child, ownFrame(n, own), depth + 1);
    }
}

/// Undoes `enter`.
pub fn leave(tree: *LayoutTree, id: NodeId, depth: usize) void {
    if (depth > box.max_depth) return;
    for (tree.nodes.items[id].children.items) |child| {
        const n = &tree.nodes.items[child];
        if (isOutOfFlow(&n.style)) continue;
        restate(n, .page);
        leave(tree, child, depth + 1);
    }
}

/// Finds how much room boxes take whose lines run across those around them, which only layout tells.
/// They have the viewport for their lines.
pub fn measureTurned(tree: *LayoutTree, id: NodeId, measurer: TextMeasurer, depth: usize) LayoutError!void {
    if (depth > box.max_depth) return;
    for (0..tree.nodes.items[id].children.items.len) |i| {
        const child = tree.nodes.items[id].children.items[i];
        const s = &tree.nodes.items[child].style;
        if (isOutOfFlow(s) or s.display == .none) continue;
        try measureTurned(tree, child, measurer, depth + 1);
        if (!isTurned(&tree.nodes.items[child])) continue;
        try flow.layoutNode(tree, child, 0, 0, style_mod.indefinite, style_mod.indefinite, measurer, depth + 1);
        const n = &tree.nodes.items[child];
        const turned = tree.turned.getPtr(child) orelse continue;
        turned.width = n.geom.content.w;
        turned.asked = null;
    }
}

/// The width of the content box of a turned box, whose lines may be as long as its height.
pub fn turnedWidth(tree: *const LayoutTree, id: NodeId, heights: content_width.Heights, measurer: TextMeasurer, depth: usize) LayoutError!f32 {
    const n = &tree.nodes.items[id];
    const known: content_width.Heights = .{ .basis = heights.basis, .given = heights.own(&n.style) };
    const turned = tree.turnedOf(id);
    if (known.given == null and !std.math.isFinite(known.basis)) return turned.width;
    if (turned.asked) |last| if (std.meta.eql(last.heights, known)) return last.width;
    const working = tree.working orelse return turned.width;
    if (working.relayouts_left == 0) return turned.width;
    working.relayouts_left -= 1;
    const out = &working.nodes.items[id];
    const given = [2]?f32{ out.definite_width, out.definite_height };
    out.definite_width = null;
    out.definite_height = known.given;
    try flow.layoutNode(working, id, out.geom.margin.x, out.geom.margin.y, style_mod.indefinite, known.basis, measurer, depth);
    out.definite_width, out.definite_height = given;
    if (working.turned.getPtr(id)) |t| t.asked = .{ .heights = known, .width = out.geom.content.w };
    return out.geom.content.w;
}

/// The least and the most length that the lines of a turned box want, which is a height in its parent.
pub fn lineLengths(tree: *LayoutTree, id: NodeId, measurer: TextMeasurer, depth: usize) LayoutError!content_width.Widths {
    const n = &tree.nodes.items[id];
    const outer = n.style.frame;
    restate(n, ownFrame(n, outer));
    defer restate(n, outer);
    return content_width.contentWidths(tree, id, .{ .basis = style_mod.indefinite }, measurer, depth);
}

/// Lays out a box whose content has the frame `own`, and says where everything is in that of its parent.
pub fn layoutTurned(
    tree: *LayoutTree,
    id: NodeId,
    own: Frame,
    around: Rect,
    measurer: TextMeasurer,
    depth: usize,
    floats: ?*FloatContext,
) LayoutError!void {
    const outer = tree.nodes.items[id].style.frame;
    if (outer.sharesBlockAxis(own) and !tree.nodes.items[id].style.establishesBfc(tree.root == id)) {
        return layoutMirrored(tree, id, own, around, measurer, depth, floats);
    }

    const n = &tree.nodes.items[id];
    const has_given_height = n.definite_height != null;
    const turned = outer.isTurnedFrom(own);
    restate(n, own);
    var w = around.w;
    var h = around.h;
    if (turned) {
        w = if (std.math.isFinite(around.h)) around.h else tree.viewportWidth(own);
        h = around.w;
        // Lines that run across those of the parent are only as long as they need to be. A share of a
        // length that nobody knows is none.
        const basis = around.h;
        const s = &n.style;
        const is_unknown = s.width.resolve(basis) == null and !s.width.isIntrinsic();
        if (n.definite_width == null and s.display != .table and (is_unknown or !std.math.isFinite(basis))) {
            const own_size = s.padding.horiz() + s.border.horiz();
            const available = @max(0, w - s.margin.horiz() - own_size);
            const widths = try content_width.contentWidths(tree, id, .{ .basis = h, .given = n.definite_height, .across = basis }, measurer, depth);
            const wanted = if (s.width.resolveIntrinsic(basis, available, widths.min_w, widths.max_w)) |v|
                (if (s.width.isIntrinsic()) v else sizing.contentSizeFromSpecified(s.*, v, null).w.?)
            else
                @min(@max(widths.min_w, available), widths.max_w);
            n.definite_width = sizing.clampAxisWithIntrinsic(wanted, s.min_width, s.max_width, basis, available, widths.min_w, widths.max_w, s.box_sizing, own_size);
        }
    }
    const given_height = n.definite_height;
    // The viewport stands in for a length that nobody knows, but is not what a share is a share of.
    const wanted_width = n.style.width;
    if (turned and !std.math.isFinite(around.h) and wanted_width.isRelative()) n.style.width = .auto;
    try flow.layoutNodeWithFloats(tree, id, 0, 0, w, h, measurer, depth, null);

    const out = &tree.nodes.items[id];
    out.style.width = wanted_width;
    if (given_height) |height| {
        const c = out.geom.content;
        tree.syncBoxes(id, .{ .x = c.x, .y = c.y, .w = c.w, .h = height });
    }
    const noted = try tree.turned.getOrPutValue(tree.allocator, id, .{});
    noted.value_ptr.ascent = baseline.between(&out.geom, false);
    noted.value_ptr.descent = baseline.between(&out.geom, true);
    noted.value_ptr.least = out.content_height;
    move(tree, id, own, outer, depth);
    restate(out, outer);
    tree.syncBoxes(id, out.geom.content);
    tree.shiftSubtree(id, around.x - out.geom.margin.x, around.y - out.geom.margin.y, depth);
    out.margin_top = .of(out.style.margin.top);
    out.margin_bottom = .of(out.style.margin.bottom);
    out.collapses_through = false;
    out.has_given_height = has_given_height;
    if (turned) out.content_height = out.geom.content.h;
    if (!outer.sharesBlockAxis(own)) {
        out.geom.baseline = out.geom.content.h;
        out.geom.has_baseline = false;
    }
}

/// The same for a box that shares floats and margins with its parent, and only starts its lines at
/// the other side. The box is put where the parent has it, so that it finds the floats beside it.
fn layoutMirrored(
    tree: *LayoutTree,
    id: NodeId,
    own: Frame,
    around: Rect,
    measurer: TextMeasurer,
    depth: usize,
    floats: ?*FloatContext,
) LayoutError!void {
    const n = &tree.nodes.items[id];
    const outer = n.style.frame;
    const width = n.definite_width orelse
        try content_width.resolveNodeContentWidth(tree, id, around.w, .{ .basis = around.h, .given = n.definite_height }, measurer, depth);
    const s = &n.style;
    const place = writing_mode.between(outer, own, .{
        .x = around.x + s.margin.left,
        .y = around.y,
        .w = width + s.padding.horiz() + s.border.horiz(),
    });
    restate(n, own);
    n.definite_width = width;
    if (floats) |f| mirrorFloats(tree, f, outer, own);
    try flow.layoutNodeWithFloats(tree, id, place.x - n.style.margin.left, around.y, around.w, around.h, measurer, depth, floats);
    if (floats) |f| mirrorFloats(tree, f, own, outer);

    const out = &tree.nodes.items[id];
    move(tree, id, own, outer, depth);
    restate(out, outer);
    tree.syncBoxes(id, out.geom.content);
}

/// Once the budget is spent, availableSpan uses only the two bottoms.
fn mirrorFloats(tree: *LayoutTree, floats: *FloatContext, from: Frame, to: Frame) void {
    if (tree.float_checks_left < floats.floats.items.len) {
        tree.float_checks_left = 0;
        std.mem.swap(f32, &floats.left_bottom, &floats.right_bottom);
        return;
    }
    tree.float_checks_left -= floats.floats.items.len;
    floats.mirror(from, to);
}

/// Takes the places of a box and of all in it from one frame to another.
pub fn move(tree: *LayoutTree, id: NodeId, from: Frame, to: Frame, depth: usize) void {
    if (depth > box.max_depth or from.same(to)) return;
    const n = &tree.nodes.items[id];
    const g = &n.geom;
    inline for (.{ "content", "padding", "border", "margin" }) |name| {
        @field(g, name) = writing_mode.between(from, to, @field(g, name));
    }
    const turns = from.isTurnedFrom(to);
    var cur = n.first_run;
    while (cur) |at| {
        const run = &tree.line_runs.items[at];
        const rect = writing_mode.between(from, to, .{ .x = run.x, .y = run.y, .w = run.width, .h = run.height });
        const base: Rect = if (run.stands) .{ .x = run.baseline } else .{ .y = run.baseline };
        if (turns) run.stands = !run.stands;
        const moved = writing_mode.between(from, to, base);
        run.baseline = if (run.stands) moved.x else moved.y;
        run.x = rect.x;
        run.y = rect.y;
        run.width = rect.w;
        run.height = rect.h;
        cur = run.next;
    }
    for (n.children.items) |child| move(tree, child, from, to, depth + 1);
}

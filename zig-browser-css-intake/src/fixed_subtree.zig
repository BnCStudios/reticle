//! Bounded staging of an out-of-flow fixed subtree. Indices are local to
//! this packet. Caller must independently certify containing block, complete
//! computed-style scope, rootless flow, and the ancestor stacking context.
const std = @import("std");
const layout = @import("layout");
const positioned = @import("positioned.zig");

pub const Topology = struct {
    /// Viewport-fixed children may not silently inherit an ancestor's
    /// transform, containing block, clipping or scrolling state.
    viewport_containing_block: bool,
    /// This packet is painted atomically in its original stacking context.
    /// A flat global positive z-order cannot stand in for this proof.
    atomic_original_paint_group: bool,
};

pub fn stage(
    allocator: std.mem.Allocator,
    blocks: []const layout.Block,
    placements: []const positioned.Placement,
    topology: Topology,
    options: layout.Options,
    out_boxes: []layout.Box,
    out_lines: []layout.Line,
) !layout.Result {
    if (!topology.viewport_containing_block or !topology.atomic_original_paint_group or
        blocks.len < 2 or blocks.len > 64 or placements.len != blocks.len or
        out_boxes.len < blocks.len or out_lines.len > 2048 or
        options.outer != 0 or options.gap != 0 or options.padding != 0)
        return error.UnsupportedFixedSubtree;
    const fixed = placements[0];
    const root_box = blocks[0];
    if (fixed.position != .fixed or fixed.parent != null or fixed.static_position_parent != null or
        fixed.sticky_port != .visible or fixed.level == null or fixed.level.? <= 0 or
        try positioned.used(fixed.left, options.width) != @as(?i64, 0) or
        try positioned.used(fixed.right, options.width) != @as(?i64, 0) or
        try positioned.used(fixed.top, options.height) != @as(?i64, 0) or
        try positioned.used(fixed.bottom, options.height) != null or
        !std.meta.eql(try fixed.absoluteMargins(options.width), layout.Margins{}) or
        fixed.auto_left or fixed.auto_right or fixed.auto_top or fixed.auto_bottom or
        root_box.flow_parent != null or root_box.admitted_flex_owner != null or root_box.flex_item or
        root_box.text.len != 0 or root_box.columns != null or root_box.grid_template != null or
        root_box.content_width != null or root_box.relative_width != null or root_box.fractional_width != null or
        root_box.intrinsic_width != null or root_box.aspect_ratio != null or root_box.stretch.any() or
        root_box.min_width != null or root_box.max_width != null or root_box.content_height != null or
        root_box.relative_height != null or root_box.min_height != null or root_box.max_height != null)
        return error.UnsupportedFixedSubtree;
    for (blocks, placements, 0..) |block, placement, i| {
        if (block.kind != .text or block.floating != null or block.columns != null or block.rtl_containing)
            return error.UnsupportedFixedSubtree;
        if (i == 0) continue;
        if ((placement.position != .static and placement.position != .relative) or
            (placement.position == .relative and
                (placement.top != null or placement.right != null or placement.bottom != null or placement.left != null)) or
            placement.parent != null or placement.static_position_parent != null or
            placement.level != null or placement.sticky_port != .visible)
            return error.UnsupportedFixedSubtree;
        const owner = block.flow_parent orelse block.admitted_flex_owner orelse return error.UnsupportedFixedSubtree;
        if (owner >= i) return error.UnsupportedFixedSubtree;
        if (block.flow_parent) |j| if (j >= i) return error.UnsupportedFixedSubtree;
        if (block.admitted_flex_owner) |j| if (j >= i) return error.UnsupportedFixedSubtree;
    }

    // The fixed root establishes an independent formatting context; no
    // child margin may collapse into the original page or beyond this root.
    var local_blocks: [64]layout.Block = undefined;
    @memcpy(local_blocks[0..blocks.len], blocks);
    const containing: layout.Rect = .{ .x = 0, .y = options.scroll_y, .width = options.width, .height = options.height };
    local_blocks[0] = try positioned.sizeAbsolute(root_box, 0, containing, .{ .before = 0, .after = 0 }, .{ .before = 0, .after = null }, false, true, .{});
    local_blocks[0].flow_root = true;
    var local = options;
    local.scroll_y = 0;
    local.margin_collapse = .{};
    local.containing_height = null; // auto-sized fixed content is indefinite on the block axis
    const boxes = try allocator.alloc(layout.Box, blocks.len);
    defer allocator.free(boxes);
    const lines = try allocator.alloc(layout.Line, out_lines.len);
    defer allocator.free(lines);
    const result = try layout.layout(local_blocks[0..blocks.len], local, boxes, lines);
    if (result.boxes_written != blocks.len or boxes[0].rect.width != options.width or
        boxes[0].rect.x != 0 or boxes[0].rect.y != 0 or boxes[0].rect.height == 0 or
        boxes[0].rect.height > options.height)
        return error.UnsupportedFixedSubtree;
    const root_v = boxes[0].precise orelse layout.VerticalGeometry.fromRect(boxes[0].rect);
    for (boxes) |*box| {
        const vertical = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
        const right = if (box.horizontal) |x| @as(u64, x.x_px64) + x.width_px64
            else (@as(u64, box.rect.x) + box.rect.width) * layout.subpixels_per_px;
        if (box.actionable or box.continuations != null or box.visible_text_overflow or
            right > @as(u64, options.width) * layout.subpixels_per_px or
            @as(u64, vertical.y_64) + vertical.height_64 > root_v.height_64)
            return error.UnsupportedFixedSubtree;
        try positioned.shift(box, lines, 0, options.scroll_y, options);
    }
    @memcpy(out_boxes[0..result.boxes_written], boxes);
    @memcpy(out_lines[0..result.lines_written], lines[0..result.lines_written]);
    // This is a local formatting-space result. Caller must not fold its
    // block height into the normal document's root scrollable extent.
    return result;
}

const viewport: Topology = .{ .viewport_containing_block = true, .atomic_original_paint_group = true };
const opt: layout.Options = .{ .width = 1280, .height = 800, .outer = 0, .padding = 0, .gap = 0, .scroll_y = 128 };
const fixture_fixed: positioned.Placement = .{ .position = .fixed, .level = 10, .left = .{ .px = 0 }, .right = .{ .px = 0 }, .top = .{ .px = 0 } };
const example = [_]layout.Block{
    .{ .id = 1, .text = "", .border_edges = .{ .bottom = 1 } },
    .{ .id = 2, .text = "", .flow_parent = 0, .content_height = 56, .flex_row = .{} },
    .{ .id = 3, .text = "", .admitted_flex_owner = 1, .flex_item = true, .content_width = 32, .content_height = 24 },
};
test "viewport fixed owner stages its real flex child and auto block height" {
    var boxes: [3]layout.Box = undefined;
    var lines: [1]layout.Line = undefined;
    const r = try stage(std.testing.allocator, &example, &.{ fixture_fixed, .{}, .{} }, viewport, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 3), r.boxes_written);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 128, .width = 1280, .height = 57 }, boxes[0].rect);
    try std.testing.expectEqual(@as(u32, 0), boxes[0].visible.?.y);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 128, .width = 1280, .height = 56 }, boxes[1].rect);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 128, .width = 32, .height = 24 }, boxes[2].rect);
}
test "invalid ownership, containing block or stacking authority cannot publish a partial stage" {
    var boxes: [3]layout.Box = undefined;
    var lines: [1]layout.Line = undefined;
    _ = try stage(std.testing.allocator, &example, &.{ fixture_fixed, .{}, .{} }, viewport, opt, &boxes, &lines);
    const prior = boxes;
    var disconnected = example;
    disconnected[2].admitted_flex_owner = null;
    try std.testing.expectError(error.UnsupportedFixedSubtree, stage(std.testing.allocator, &disconnected, &.{ fixture_fixed, .{}, .{} }, viewport, opt, &boxes, &lines));
    for ([_]Topology{
        .{ .viewport_containing_block = false, .atomic_original_paint_group = true },
        .{ .viewport_containing_block = true, .atomic_original_paint_group = false },
    }) |unproved| try std.testing.expectError(error.UnsupportedFixedSubtree, stage(std.testing.allocator, &example, &.{ fixture_fixed, .{}, .{} }, unproved, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(prior, boxes);
}
test "second in-flow child and real row size change affect fixed auto height" {
    var extended: [4]layout.Block = undefined;
    @memcpy(extended[0..3], &example);
    extended[3] = .{ .id = 4, .text = "", .flow_parent = 0, .content_height = 56 };
    extended[1].content_height = 73;
    var boxes: [4]layout.Box = undefined;
    var lines: [1]layout.Line = undefined;
    var narrow = opt;
    narrow.width = 768;
    _ = try stage(std.testing.allocator, &extended, &.{ fixture_fixed, .{}, .{}, .{} }, viewport, narrow, &boxes, &lines);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 128, .width = 768, .height = 130 }, boxes[0].rect);
    try std.testing.expectEqual(@as(u32, 201), boxes[3].rect.y);
}

pub const Partition = struct {
    normal_len: usize,
    fixed_len: usize,
};

/// Compute closed connected region membership from source nodes' DOM parent
/// chain. The tree must already be validated by the parser. The caller
/// supplies plan-node provenance, not a range asserted to be complete.
pub fn sourcePartition(
    source_parents: []const ?usize,
    plan_source_nodes: []const usize,
    root: usize,
) !struct { first: usize, end: usize } {
    if (root >= source_parents.len or plan_source_nodes.len == 0 or
        plan_source_nodes.len > layout.max_blocks)
        return error.UnsupportedFixedSubtree;
    var first: ?usize = null;
    var end: usize = 0;
    var previous: ?usize = null;
    for (plan_source_nodes, 0..) |source, i| {
        if (source >= source_parents.len or (previous != null and previous.? >= source))
            return error.UnsupportedFixedSubtree;
        previous = source;
        var at = source;
        var is_member = at == root;
        var budget: usize = 64;
        while (!is_member) {
            const parent = source_parents[at] orelse break;
            if (parent >= at or budget == 0) return error.UnsupportedFixedSubtree;
            budget -= 1;
            at = parent;
            is_member = at == root;
        }
        if (!is_member) continue;
        if (first == null) {
            if (source != root) return error.UnsupportedFixedSubtree;
            first = i;
        } else if (end != i) return error.UnsupportedFixedSubtree;
        end = i + 1;
    }
    const start = first orelse return error.UnsupportedFixedSubtree;
    if (end - start < 2 or end - start > 64) return error.UnsupportedFixedSubtree;
    return .{ .first = start, .end = end };
}

fn remapNormal(owner: ?usize, i: usize, first: usize, end: usize) !?usize {
    const j = owner orelse return null;
    if (j >= i or (j >= first and j < end)) return error.UnsupportedFixedSubtree;
    return if (j >= end) j - (end - first) else j;
}
fn remapSubtree(owner: ?usize, i: usize, first: usize) !?usize {
    const j = owner orelse return null;
    if (j < first or j >= i) return error.UnsupportedFixedSubtree;
    return j - first;
}

/// Use a source-derived partition. Three independent plan edges are checked:
/// normal flow, admitted flex owner, and positioning/static anchor. No
/// retained normal item may silently anchor to a removed fixed box; no fixed
/// descendant may borrow geometry from detached normal layout.
pub fn detach(
    allocator: std.mem.Allocator,
    blocks: []const layout.Block,
    placements: []const positioned.Placement,
    first: usize,
    end: usize,
    normal_blocks: []layout.Block,
    normal_positions: []positioned.Placement,
    fixed_blocks: []layout.Block,
    fixed_positions: []positioned.Placement,
) !Partition {
    if (placements.len != blocks.len or blocks.len > layout.max_blocks or
        first >= end or end > blocks.len or end - first < 2 or end - first > 64)
        return error.UnsupportedFixedSubtree;
    const fixed_len = end - first;
    const normal_len = blocks.len - fixed_len;
    if (normal_blocks.len < normal_len or normal_positions.len < normal_len or
        fixed_blocks.len < fixed_len or fixed_positions.len < fixed_len)
        return error.UnsupportedFixedSubtree;
    const copied = try allocator.dupe(layout.Block, blocks);
    defer allocator.free(copied);
    const copied_pos = try allocator.dupe(positioned.Placement, placements);
    defer allocator.free(copied_pos);
    for (copied, copied_pos, 0..) |*b, *p, i| {
        if (i < first or i >= end) {
            b.flow_parent = try remapNormal(b.flow_parent, i, first, end);
            b.admitted_flex_owner = try remapNormal(b.admitted_flex_owner, i, first, end);
            p.parent = try remapNormal(p.parent, i, first, end);
            p.static_position_parent = try remapNormal(p.static_position_parent, i, first, end);
        } else if (i == first) {
            if (p.position != .fixed or p.parent != null or p.static_position_parent != null or
                b.flex_item or b.admitted_flex_owner != null or (b.flow_parent != null and b.flow_parent.? >= i))
                return error.UnsupportedFixedSubtree;
            b.flow_parent = null;
        } else {
            b.flow_parent = try remapSubtree(b.flow_parent, i, first);
            b.admitted_flex_owner = try remapSubtree(b.admitted_flex_owner, i, first);
            p.parent = try remapSubtree(p.parent, i, first);
            p.static_position_parent = try remapSubtree(p.static_position_parent, i, first);
            if (b.flow_parent == null and b.admitted_flex_owner == null)
                return error.UnsupportedFixedSubtree;
        }
    }
    @memcpy(normal_blocks[0..first], copied[0..first]);
    @memcpy(normal_blocks[first..normal_len], copied[end..]);
    @memcpy(normal_positions[0..first], copied_pos[0..first]);
    @memcpy(normal_positions[first..normal_len], copied_pos[end..]);
    @memcpy(fixed_blocks[0..fixed_len], copied[first..end]);
    @memcpy(fixed_positions[0..fixed_len], copied_pos[first..end]);
    return .{ .normal_len = normal_len, .fixed_len = fixed_len };
}

test "source-bound partition retains normal siblings and remaps connected flex owners" {
    // A nonemitting original source node between active projections does
    // not alter their ancestry. Sibling after the fixed subtree remains in
    // ordinary document space.
    const parents = [_]?usize{ null, 0, 1, 2, 3, 3, 1, 6 };
    const plans = [_]usize{ 1, 2, 3, 5, 6, 7 };
    const group = try sourcePartition(&parents, &plans, 2);
    try std.testing.expectEqual(@as(usize, 1), group.first);
    try std.testing.expectEqual(@as(usize, 4), group.end);
    var input = [_]layout.Block{
        .{ .id = 2, .text = "" },
        example[0],
        example[1],
        example[2],
        .{ .id = 7, .text = "", .flow_parent = 0 },
        .{ .id = 8, .text = "", .flow_parent = 4 },
    };
    input[1].flow_parent = 0;
    input[2].flow_parent = 1;
    input[3].admitted_flex_owner = 2;
    const p = [_]positioned.Placement{ .{}, fixture_fixed, .{}, .{}, .{}, .{} };
    var nb: [3]layout.Block = undefined;
    var np: [3]positioned.Placement = undefined;
    var fb: [3]layout.Block = undefined;
    var fp: [3]positioned.Placement = undefined;
    _ = try detach(std.testing.allocator, &input, &p, group.first, group.end, &nb, &np, &fb, &fp);
    try std.testing.expectEqual(@as(?usize, 1), nb[2].flow_parent);
    try std.testing.expectEqual(@as(?usize, null), fb[0].flow_parent);
    try std.testing.expectEqual(@as(?usize, 0), fb[1].flow_parent);
    try std.testing.expectEqual(@as(?usize, 1), fb[2].admitted_flex_owner);
    var b: [3]layout.Box = undefined;
    var l: [1]layout.Line = undefined;
    _ = try stage(std.testing.allocator, &fb, &fp, viewport, opt, &b, &l);
    try std.testing.expectEqual(@as(u32, 57), b[0].rect.height);
    const retained = nb;
    input[4].flow_parent = 1;
    try std.testing.expectError(error.UnsupportedFixedSubtree, detach(std.testing.allocator, &input, &p, group.first, group.end, &nb, &np, &fb, &fp));
    try std.testing.expectEqualDeep(retained, nb);
    try std.testing.expectError(error.UnsupportedFixedSubtree, sourcePartition(&parents, &.{ 1, 3, 5, 6, 7 }, 2));
}

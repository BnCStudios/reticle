//! Source/winner proof for assigning ordinary block flow inside Flex.
//! Intake still owns capture capability, state transitions and paint.
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");
const layout = @import("layout");
const flex = @import("parent_owned_flex_source.zig");

pub const Owner = struct {
    id: u32,
    style: *const cascade.Style,
    snapshot_slot: bool,
};

/// Called only after intake has checked the whole capture profile and
/// found a live plan slot for the layout owner.
pub fn proveMember(doc: dom.Document, index: usize, element: cascade.Element, style: cascade.Style, owner: Owner) ?layout.ParentAssignedBlockFlow {
    const node = doc.nodes[index];
    const parent = node.parent orelse return null;
    if (!flex.neutralTag(node.value) or !flex.saneAttrs(element) or !blockItem(style) or
        owner.id != @as(u32, parent) + 1 or !owner.snapshot_slot or
        !flex.neutralTag(doc.nodes[parent].value) or !flex.row(owner.style.*, true))
        return null;
    const count = closedBlockLeafCount(doc, index) orelse return null;
    const source = layout.ParentAssignedBlockFlow.Source.init(owner.id, @as(u32, @intCast(index)) + 1) catch return null;
    return .{ .source = source, .direct_children = count };
}

/// Once a plan carries this proof, an unexpected direct child is a hard
/// refusal; it must not fall back to a different formatting lane.
pub fn requireLeaf(proof: layout.ParentAssignedBlockFlow, parent: ?u16, element: cascade.Element, style: cascade.Style, in_ordinary_flow: bool) error{UnsupportedFlexItem}!void {
    const p = parent orelse return error.UnsupportedFlexItem;
    if (!in_ordinary_flow or proof.source.member != @as(u32, p) + 1 or
        !flex.saneAttrs(element) or !blockLeaf(style))
        return error.UnsupportedFlexItem;
}

// An ordinary Flex item's win on display ends its own Flex formatting.
// Inert flex-container declarations left in the cascade are irrelevant here.
fn blockItem(style: cascade.Style) bool {
    return (style.display orelse .block) == .block and
        style.width == null and style.height == null and style.max_width == null and
        style.min_height == null and style.max_height == null and style.min_width != null and
        style.min_width.? == .px and style.min_width.?.px == 0 and style.flex_basis != null and
        style.flex_basis.? == .px and style.flex_basis.?.px == 0 and (style.flex_grow orelse 0) > 0 and
        (style.align_self == null or style.align_self.? == .auto) and (style.order orelse 0) == 0 and
        (style.box_sizing orelse .content_box) == .content_box and passiveBlockPaint(style);
}

fn blockLeaf(style: cascade.Style) bool {
    if ((style.display orelse .block) != .block or style.width == null or
        style.height == null or style.height.? != .px or style.height.?.px == 0 or
        style.min_width != null or style.max_width != null or style.min_height != null or style.max_height != null or
        !passiveBlockPaint(style)) return false;
    return switch (style.width.?) {
        .px => |v| v != 0,
        .percent => |v| v != 0 and v <= 100,
        else => false,
    };
}

fn passiveBlockPaint(style: cascade.Style) bool {
    return style.aspect_ratio == null and style.scale == null and style.isolation == null and
        style.mix_blend_mode == null and style.content_visibility == null and
        (style.background_clip orelse .border_box) == .border_box and
        (if (style.background_color) |fill| fill.a == 255 else true);
}

/// Count the complete direct principal set, so a style-skipped DOM child
/// cannot silently become a different, smaller owned layout.
fn closedBlockLeafCount(doc: dom.Document, owner: usize) ?u8 {
    if (!flex.closedLeaves(doc, owner)) return null;
    const parent = std.math.cast(u16, owner) orelse return null;
    var count: usize = 0;
    for (doc.nodes[owner + 1 ..]) |child| if (child.parent == parent and child.kind == .element) {
        if (count == layout.parent_assigned_block_child_limit) return null;
        count += 1;
    };
    return std.math.cast(u8, count);
}

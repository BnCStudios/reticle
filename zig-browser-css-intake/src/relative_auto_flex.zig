//! A narrow in-flow positioned-flex and paint-tape owner. No source-name,
//! viewport-coordinate, fetch, mutation, or visual-aperture exceptions.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const positioned = @import("positioned.zig");

const refusal = error.UnsupportedRelativeAutoFlex;

fn auto(v: ?cascade.Offset) bool {
    return v == null or v.? == .auto;
}

pub fn relativeAuto(s: *const cascade.Style) bool {
    return s.position == .relative and
        (s.z_index == null or s.z_index.? == .auto) and
        auto(s.top) and auto(s.right) and auto(s.bottom) and auto(s.left);
}

fn observedOrAutoZ(place: *const positioned.Placement) bool {
    return place.level == null and place.sticky_port == .visible and
        place.owned_auto_port == null and place.root_static_inline == null and
        place.root_fractional_opaque == null and place.root_border_band == null;
}

pub fn preservesInFlowAndAutoPaint(place: *const positioned.Placement) bool {
    return place.position == .relative and observedOrAutoZ(place) and place.parent == null and
        place.static_position_parent == null and auto(place.top) and auto(place.right) and
        auto(place.bottom) and auto(place.left);
}

/// A relative auto-z principal and its normal descendants paint as one
/// local CSS 2 paint group. The scoped flat native rank is exact only
/// when its direct, fully positioned auto-z descendants come afterwards
/// and do not contain their own material. Do not reorder a normal tail
/// behind an earlier positioned descendant or create a new z context.
pub const Sequence = struct {
    owner: usize,
    rank: i64,
    last: usize,
    absolute: ?usize = null,

    pub fn init(slot: usize, place: *const positioned.Placement) !Sequence {
        if (!preservesInFlowAndAutoPaint(place)) return refusal;
        return .{ .owner = slot, .rank = place.paintOrder(), .last = slot };
    }

    pub fn normal(self: *Sequence, slot: usize, place: *const positioned.Placement, local_parent: usize) !i64 {
        if (slot <= self.last or local_parent < self.owner or local_parent >= slot or
            self.absolute != null or place.position != .static or
            !observedOrAutoZ(place) or place.parent != null)
            return refusal;
        self.last = slot;
        return self.rank;
    }

    pub fn detached(self: *Sequence, slot: usize, place: *const positioned.Placement) !void {
        if (slot <= self.last or self.absolute != null or place.position != .absolute or
            place.parent != self.owner or place.static_position_parent != null or !observedOrAutoZ(place) or
            (auto(place.left) and auto(place.right)) or (auto(place.top) and auto(place.bottom)) or
            place.paintOrder() != self.rank)
            return refusal;
        self.last = slot;
        self.absolute = slot;
    }
};

/// The existing detached solver consumes an integer padding origin. Do
/// not round a used fractional flex box to authorize a different origin.
pub fn admitsDetachedPaddingBox(used: *const layout.Box, owner_id: u32, border: layout.Insets) bool {
    return used.id == owner_id and owner_id != 0 and
        used.horizontal == null and used.precise == null and used.continuations == null and
        @as(u64, used.rect.width) >= @as(u64, border.left) + border.right and
        @as(u64, used.rect.height) >= @as(u64, border.top) + border.bottom;
}

pub fn permitsDefiniteInlineMember(source: layout.OrdinaryInlineMath.DefiniteFlex.Source, row: *const layout.Block, row_pos: *const positioned.Placement, row_rank: ?i64, member: *const layout.Block, member_pos: *const positioned.Placement, member_rank: ?i64, row_slot: usize) bool {
    if (!source.valid() or source.parent != row.id or source.member != member.id or
        row.flex_item or row.flex_row == null or row.grid_template != null or
        !member.flex_item or member.admitted_flex_owner != row_slot or member.grid_item != null or member.flow_parent != null or
        !preservesInFlowAndAutoPaint(row_pos) or (row_rank orelse return false) != row_pos.paintOrder() or member_rank != row_rank)
        return false;
    return member_pos.position == .static and observedOrAutoZ(member_pos) and member_pos.parent == null and
        member_pos.static_position_parent == null;
}

test "relative flex retains normal order and a direct tail establishes the containing block" {
    const owner: positioned.Placement = .{ .position = .relative };
    const leaf: positioned.Placement = .{ .position = .absolute, .parent = 2, .right = .{ .px = 7 }, .top = .{ .px = 3 } };
    var s = try Sequence.init(2, &owner);
    try std.testing.expectEqual(@as(i64, 1), try s.normal(3, &.{}, 2));
    try s.detached(4, &leaf);
    try std.testing.expectError(refusal, s.normal(5, &.{}, 2));
    try std.testing.expectError(refusal, Sequence.init(2, &.{ .position = .relative, .top = .{ .px = 1 } }));
    try std.testing.expectError(refusal, Sequence.init(2, &.{ .position = .relative, .level = 0 }));
    var missing = try Sequence.init(2, &owner);
    try std.testing.expectError(refusal, missing.detached(3, &.{ .position = .absolute, .parent = 1, .top = .{ .px = 3 } }));
}

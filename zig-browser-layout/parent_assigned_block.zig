//! Ordinary block flow within one measured, parent-assigned Flex member.
//! The caller retains plan orchestration, paint and output buffers. This
//! module proves the roster and owns width settlement/replay only.
const std = @import("std");
const ParentOwnedFlex = @import("parent_owned_flex.zig");

pub const child_limit: usize = 24;
pub const Flow = struct {
    pub const Source = ParentOwnedFlex.Source;
    source: Source,
    direct_children: u8,
};

pub const Dimensions = struct {
    subpixels_per_px: u32,
    max_axis_px: u32,
};

pub const Widths = struct { parent_64: u32, member_64: u32 };
pub const FinalBox = struct {
    width: Widths,
    horizontal_inset_px: u32,
    vertical_inset_px: u32,
    height_64: u32,
};
pub const Error = error{UnsupportedFlexDescendantFlow};

/// Instantiate against the host's block shape and shared proof predicates.
/// This avoids depending on the layout coordinator or inventing a second
/// meaning of a direct Flex leaf or a plain in-flow block.
pub fn Reflow(
    comptime Block: type,
    comptime Insets: type,
    comptime Margins: type,
    comptime AutoMargins: type,
    comptime direct_leaf: fn (Block, bool) bool,
    comptime plain_flow_child: fn (Block) bool,
    comptime dimensions: Dimensions,
) type {
    return struct {
        /// The source receipt and layout graph independently name the same direct
        /// children. This is ordinary block flow inside an assigned Flex item, not
        /// a new Flex formatting context or a guess at its automatic minimum.
        pub fn validateRoster(blocks: []const Block, owners: []const ?usize, at: usize, proof: Flow) Error!void {
            const held = error.UnsupportedFlexDescendantFlow;
            const member = blocks[at];
            const p = member.admitted_flex_owner orelse return held;
            if (p >= at or proof.direct_children == 0 or proof.direct_children > child_limit)
                return held;
            const parent = blocks[p];
            const row = parent.flex_row orelse return held;
            const min = member.min_width orelse return held;
            const flex = member.flex_sizing orelse return held;
            if (proof.source.parent != parent.id or proof.source.member != member.id or parent.id == 0 or member.id <= parent.id or
                parent.flex_item or parent.grid_item != null or parent.kind != .text or parent.text.len != 0 or
                parent.content_height != null or parent.relative_height != null or parent.min_height != null or parent.max_height != null or
                parent.fractional_width != null or parent.intrinsic_width != null or parent.fit_auto_scroll or parent.flex_overflow != .visible or
                parent.gap_rule_stage != null or row.direction != .row or row.wrap or row.wrap_reverse or row.alignment != .start or
                row.justify != .start or !member.flex_item or member.parent_assigned_row or member.flex_row != null or member.grid_item != null or
                member.kind != .text or member.text.len != 0 or member.flow_parent != null or member.content_width != null or
                member.relative_width != null or member.fractional_width != null or member.content_height != null or member.relative_height != null or
                member.min_height != null or member.max_height != null or member.max_width != null or member.intrinsic_width != null or
                member.aspect_ratio != null or member.stretch.any() or member.fit_auto_scroll or member.rtl_containing or
                member.flex_overflow != .visible or member.gap_rule_stage != null or member.percent_padding.any() or member.box_sizing != .content_box or
                member.border_width != 0 or (member.border_edges != null and !std.meta.eql(member.border_edges.?, Insets{})) or
                !std.meta.eql(member.margin, Margins{}) or !std.meta.eql(member.percent_margin, Margins{}) or
                !std.meta.eql(member.auto_margin, AutoMargins{}) or min != .px or min.px != 0 or
                flex.basis != .px or flex.basis.px != 0 or flex.grow == 0 or flex.order != 0 or flex.alignment_override != null)
                return held;
            for (blocks[p + 1 ..], p + 1..) |peer, i| if (i != at and peer.admitted_flex_owner == p) {
                if (!direct_leaf(peer, false)) return held;
            };
            var found: usize = 0;
            for (blocks[at + 1 ..], at + 1..) |child, i| if (owners[i] == at) {
                if (child.flow_parent != at or child.flex_sizing != null or
                    !plainOwnedFlowChildForAssignedBlock(child)) return held;
                found += 1;
            };
            if (found != proof.direct_children) return held;
        }

        fn plainOwnedFlowChildForAssignedBlock(child: Block) bool {
            if ((child.content_height orelse 0) == 0 or child.font != null or child.text.len != 0 or
                child.flex_sizing != null or child.border_width != 0 or
                (child.border_edges != null and !std.meta.eql(child.border_edges.?, Insets{})) or
                !std.meta.eql(child.padding orelse Insets{}, Insets{}) or !std.meta.eql(child.margin, Margins{}))
                return false;
            if (child.relative_width) |fraction| {
                if (fraction == 0 or fraction > 100 or child.content_width != null) return false;
            } else if ((child.content_width orelse 0) == 0) return false;
            var shape = child;
            shape.content_width = null;
            shape.relative_width = null;
            return plain_flow_child(shape);
        }

        fn childWidth(child: Block, member_px64: u32) Error!u32 {
            const width = if (child.relative_width) |percent|
                ParentOwnedFlex.percentBasis(member_px64, percent, 0, dimensions.max_axis_px * dimensions.subpixels_per_px) catch return error.UnsupportedFlexDescendantFlow
            else
                std.math.mul(u32, child.content_width orelse return error.UnsupportedFlexDescendantFlow, dimensions.subpixels_per_px) catch return error.UnsupportedFlexDescendantFlow;
            if (width == 0 or width > member_px64) return error.UnsupportedFlexDescendantFlow;
            return width;
        }

        fn bind(proof: Flow, width: Widths, inset_px: u32) Error!ParentOwnedFlex.Basis {
            return ParentOwnedFlex.Basis.bind(proof.source, width.parent_64, width.member_64, inset_px * dimensions.subpixels_per_px, dimensions.max_axis_px * dimensions.subpixels_per_px) catch return error.UnsupportedFlexDescendantFlow;
        }

        pub fn settleChildren(proof: Flow, width: Widths, inset_px: u32, children: []Block) Error!void {
            const offered = try bind(proof, width, inset_px);
            for (children) |*child| {
                if (child.relative_width == null) continue;
                const used = try childWidth(child.*, offered.member_content_64);
                // Store the settled width in the exact decimal-width
                // channel: with 64 units per px, one unit is 0.015625px.
                child.relative_width = null;
                child.fractional_width = .{
                    .significand = @as(u64, used) * @divExact(1_000_000, dimensions.subpixels_per_px),
                    .scale = 6,
                    .unit = .px,
                };
            }
        }

        pub fn requireChildWidth(child: Block, member_64: u32, actual_64: u32) Error!void {
            if (actual_64 != (try childWidth(child, member_64))) return error.UnsupportedFlexDescendantFlow;
        }

        pub fn requireFinal(proof: Flow, measured: Widths, content_height_64: u32, final: FinalBox) Error!void {
            const offer = try bind(proof, measured, final.horizontal_inset_px);
            offer.retain(proof.source, final.width.parent_64, final.width.member_64) catch return error.UnsupportedFlexDescendantFlow;
            if (final.height_64 != @as(u64, content_height_64) + final.vertical_inset_px * dimensions.subpixels_per_px)
                return error.UnsupportedFlexDescendantFlow;
        }
    };
}

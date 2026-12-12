//! Turns one exact measured source grid into a test-only collector parent
//! relation. The proven widths/heights are witnesses; the authored template
//! still supplies all layout inputs. Nothing here grants materialization.
const std = @import("std");
const dom = @import("dom");
const layout = @import("layout");
const chosen = @import("ordinary_relative_grid_offer.zig");
const flow = @import("source_owned_grid_flow.zig");
const hold = error.UnprovedMixedGridSourceOwner;

pub const Candidate = struct {
    source: u32,
    parent_source: u32,
    live_parent_slot: usize,
    position_owner_source: u32,
    inline_64: u32,
    final_block_64: u32,
    complete_member_count: usize,
    panel_count: usize,
    columns: u8,
    tail_factor: u32,

    /// The normal generic mapper, not the equal-fraction specialization,
    /// must preserve the actual auto lead and authored flex track tail.
    pub fn usesTemplate(p: Candidate, t: layout.GridTemplate) bool {
        if (t.pinned_equal_flex_rounding or t.subgrid_columns or t.column_repeat != null or
            t.columns.len != p.columns or t.columns[0] != .auto)
            return false;
        for (t.columns[1..]) |track| {
            if (track != .flex or track.flex.minimum != .px_64 or track.flex.minimum.px_64 != 0 or
                track.flex.minimum_is_auto or track.flex.factor != p.tail_factor)
                return false;
        }
        return true;
    }
};

pub fn prove(doc: dom.Document, holder: chosen.Claim, proof: *const flow.Proof, actual_parent_slot: usize, inherited_position_owner: u32) !Candidate {
    if (holder.grid_source < 2 or holder.grid_source > doc.nodes.len or !holder.authored_auto_lead or
        holder.grid_source != @as(u32, proof.owner) + 1 or
        holder.ordinary_parent_source != @as(u32, proof.parent.node) + 1 or
        holder.ordinary_parent_source != proof.parent.plan_source or actual_parent_slot != proof.parent.plan_slot or
        inherited_position_owner != holder.preserved_positioning_source or proof.count != 18 or proof.width == 0)
        return error.UnprovedMixedGridRootBinding;
    const outcome = if (proof.natural) |*v| v else return error.UnprovedMixedGridNaturalProvider;
    const measured = switch (outcome.*) {
        .held => return hold,
        .measured => |*v| v,
    };
    if (measured.block == 0) return error.UnprovedMixedGridBlock;
    var last = holder.grid_source;
    for (proof.members[0..proof.count], measured.members[0..proof.count], 0..) |inline_offer, owner, i| {
        const source = owner.source_id;
        if (source <= last or source > doc.nodes.len or source != inline_offer.source_id or
            doc.nodes[source - 1].kind != .element or doc.nodes[source - 1].parent != proof.owner or
            owner.used.x != inline_offer.used_x or owner.used.width != inline_offer.used_width or
            owner.used.width == 0 or owner.used.height == 0 or
            @as(u64, owner.used.x) + owner.used.width > proof.width or
            @as(u64, owner.used.y) + owner.used.height > measured.block)
            return error.UnprovedMixedGridMemberBinding;
        if (i % 3 == 2) {
            const pane = measured.panels[i / 3];
            if (@as(u32, pane.source) + 1 != source or pane.lines == 0 or pane.pre <= pane.source or pane.copy <= pane.source or
                pane.pre == pane.copy or pane.block == 0 or pane.block > owner.used.height or
                @as(u64, pane.clip[0]) + pane.clip[2] > owner.used.width or @as(u64, pane.clip[1]) + pane.clip[3] > pane.block or
                pane.clip[2] == 0 or pane.clip[3] == 0 or pane.scroll_width < pane.clip[2])
                return error.UnprovedMixedGridPanelBinding;
        }
        last = source;
    }
    return .{
        .source = holder.grid_source,
        .parent_source = holder.ordinary_parent_source,
        .live_parent_slot = actual_parent_slot,
        .position_owner_source = inherited_position_owner,
        .inline_64 = proof.width,
        .final_block_64 = measured.block,
        .complete_member_count = proof.count,
        .panel_count = 6,
        .columns = holder.column_count,
        .tail_factor = holder.equal_zero_minimum_flex_tail,
    };
}

test "a mixed ordinary grid rejects equal rounding and counterfeit fixed lead" {
    const t = layout.grid.Track{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = 1000000 } };
    const p: Candidate = .{ .source = 3, .parent_source = 2, .live_parent_slot = 1, .position_owner_source = 2, .inline_64 = 6400, .final_block_64 = 640, .complete_member_count = 18, .panel_count = 6, .columns = 3, .tail_factor = 1000000 };
    var template: layout.GridTemplate = .{ .columns = &.{ .auto, t, t }, .rows = &.{} };
    try std.testing.expect(p.usesTemplate(template));
    template.pinned_equal_flex_rounding = true;
    try std.testing.expect(!p.usesTemplate(template));
    template.pinned_equal_flex_rounding = false;
    template.columns = &.{ .{ .fixed = .{ .px_64 = 1024 } }, t, t };
    try std.testing.expect(!p.usesTemplate(template));
}

//! Inline-only witness for an independently definite single-track Subgrid
//! path. Uses native track sizing and BoxModel; neither rows nor paint are
//! admitted or emitted by this preflight.
const layout = @import("layout");
const grid = layout.grid;
const scale = layout.subpixels_per_px;
pub const Error = layout.LayoutError || error{UnprovedStepInline};
pub const Input = struct {
    body_inline: u32,
    body_to_grid: []const layout.Block = &.{},
    root: layout.Block,
    root_grid: layout.GridTemplate,
    inherited_grid: layout.GridTemplate,
    inherited_item: grid.Item,
    centered: layout.Block,
    centered_grid: layout.GridTemplate,
    centered_item: grid.Item,
    flow_item: grid.Item,
    /// Actual ordinary ancestors from the padded Grid-flow root through
    /// immediate containing SECTION, outermost first.
    flow: []const layout.Block,
};
pub const Receipt = struct {
    root_content_64: u32,
    selected_track_64: u32,
    centered_content_64: u32,
    section_content_64: u32,
};
fn independent(t: layout.GridTemplate) bool {
    if (t.subgrid_columns or t.column_repeat != null or t.auto_columns.len != 0 or t.align_columns != .start
        or t.mode != .row_sparse or t.justify_items_at_start or t.justify_items_at_center or t.pinned_equal_flex_rounding)
        return false;
    for (t.columns) |track| switch (track) {
        .fixed => |w| if (w != .px_64) return false,
        .flex => |f| if (f.minimum != .px_64 or f.minimum_is_auto or f.factor == 0) return false,
        else => return false,
    };
    return t.columns.len != 0;
}
fn onlyTrack(item: grid.Item) bool {
    if (item.authored) |a| return (a.column_start == .auto or (a.column_start == .positive and a.column_start.positive == 1)) and
        (a.column_end == .auto or (a.column_end == .span and a.column_end.span == 1));
    return (item.column_start orelse 0) == 0 and item.column_span == 1;
}
fn specifiedTrack(item: grid.Item) ?usize {
    if (item.authored) |a| {
        if (a.column_start != .positive or a.column_start.positive == 0 or
            !(a.column_end == .auto or (a.column_end == .span and a.column_end.span == 1)))
            return null;
        return @as(usize, a.column_start.positive) - 1;
    }
    if (item.column_span != 1) return null;
    return item.column_start;
}
fn inlineBox(block: layout.Block, offer_64: u32) Error!u32 {
    if (offer_64 % scale != 0 or offer_64 == 0) return error.UnprovedStepInline;
    const options: layout.Options = .{ .width = offer_64 / scale, .height = 1, .gap = 0, .outer = 0, .padding = 0, .margin_collapse = .{} };
    var boxes: [1]layout.Box = undefined;
    var measured: [1]layout.InlineMeasurement = undefined;
    _ = try layout.layoutWithInlineMeasurements(&.{block}, options, &boxes, &.{}, 1, &measured);
    if (measured[0].owner_id != block.id or measured[0].content_px64 == 0 or measured[0].border_box_px64 > offer_64)
        return error.UnprovedStepInline;
    return measured[0].content_px64;
}
fn trackWidth(t: layout.GridTemplate, i: usize, width: u32) Error!u32 {
    if (!independent(t) or i >= t.columns.len or t.columns.len > grid.max_tracks or t.column_gap > layout.max_viewport_axis)
        return error.UnprovedStepInline;
    var slots: [grid.max_tracks]grid.Slice = undefined;
    const extent = try grid.sizeTracks(.{ .tracks = t.columns, .available = width, .gap = .{ .px_64 = t.column_gap * scale } }, slots[0..t.columns.len]);
    if (extent > width or slots[i].size == 0) return error.UnprovedStepInline;
    return slots[i].size;
}
pub fn used(input: Input) Error!Receipt {
    const col = specifiedTrack(input.inherited_item) orelse return error.UnprovedStepInline;
    const sub = input.inherited_grid;
    if (!sub.subgrid_columns or sub.column_repeat != null or sub.auto_columns.len != 0 or
        sub.subgrid_column_gap != null or sub.align_columns != .start or sub.mode != .row_sparse or
        sub.justify_items_at_start or sub.justify_items_at_center or !onlyTrack(input.centered_item) or
        input.centered_grid.columns.len != 1 or !onlyTrack(input.flow_item) or input.flow.len == 0 or input.flow.len > 12)
        return error.UnprovedStepInline;
    const body_64 = @as(u64, input.body_inline) * scale;
    if (body_64 > @as(u64, layout.max_viewport_axis) * scale) return error.UnprovedStepInline;
    if (input.body_to_grid.len > 12) return error.UnprovedStepInline;
    var outer_inline: u32 = @intCast(body_64);
    for (input.body_to_grid) |block| outer_inline = try inlineBox(block, outer_inline);
    const root = try inlineBox(input.root, outer_inline);
    const selected = try trackWidth(input.root_grid, col, root);
    const centered = try inlineBox(input.centered, selected);
    var flow_inline = try trackWidth(input.centered_grid, 0, centered);
    for (input.flow) |block| flow_inline = try inlineBox(block, flow_inline);
    return .{ .root_content_64 = root, .selected_track_64 = selected, .centered_content_64 = centered, .section_content_64 = flow_inline };
}

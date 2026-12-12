//! Certified normal in-flow extent for the narrow pinned action-aware scroll.
//! Intake has already ruled out nested scroll, position, clipping and effects.
const intake = @import("intake");
const layout = @import("layout");
const root = @import("root_scroll_extent.zig");

pub fn certify(page: *const intake.Frame, options: layout.Options) !u32 {
    const body = page.body_geometry orelse return error.UnsupportedOwnedScrollExtent;
    const body_used = page.body_geometry_precision orelse layout.VerticalGeometry.fromRect(body);
    const unit = layout.subpixels_per_px;
    const flow_end = page.result.document_height_64 orelse page.result.document_height * unit;
    if (body.x != 0 or body.width != options.width or body_used.y_64 != 0 or body_used.height_64 != flow_end or
        page.backdrops.count != 0 or page.badge_source_paint != null or page.result.visible_child_overflow_end_64 != null)
        return error.UnsupportedOwnedScrollExtent;

    var extent = try root.Extent.init(options.width, options.height);
    try extent.add(.{ .root_flow_end_64 = flow_end });
    for (page.boxes[0..page.result.boxes_written]) |item| {
        const geometry = item.geometry;
        const rect = geometry.rect;
        const used = geometry.precise orelse layout.VerticalGeometry.fromRect(rect);
        if (geometry.horizontal != null or geometry.continuations != null or item.control or
            item.programmatic_viewport_fixed or @as(i64, used.y_64) + used.height_64 > flow_end)
            return error.UnsupportedOwnedScrollExtent;
        try extent.add(.{ .root_propagated = .{
            .x0 = @as(i64, rect.x) * unit,
            .x1 = (@as(i64, rect.x) + rect.width) * unit,
            .y0 = used.y_64,
            .y1 = @as(i64, used.y_64) + used.height_64,
        } });
    }
    for (page.lines[0..page.result.lines_written]) |line| {
        const rect = line.rect;
        if ((@as(i64, rect.y) + rect.height) * unit > flow_end)
            return error.UnsupportedOwnedScrollExtent;
        try extent.add(.{ .root_propagated = .{
            .x0 = @as(i64, rect.x) * unit,
            .x1 = (@as(i64, rect.x) + rect.width) * unit,
            .y0 = @as(i64, rect.y) * unit,
            .y1 = (@as(i64, rect.y) + rect.height) * unit,
        } });
    }
    const range = try extent.finishPinnedDpr1();
    _ = try range.exactOffset(options.scroll_y);
    return range.max_scroll_y;
}

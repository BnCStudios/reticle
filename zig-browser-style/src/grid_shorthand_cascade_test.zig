//! Test the actual cascade rather than only the specified-value parser.
const std = @import("std");
const cascade = @import("cascade.zig");

test "Grid expansion cascade respects per-longhand priority, implicit resets, gaps and item placement" {
    const sheet = try cascade.parse(
        "div{grid-auto-rows:15px;grid-auto-columns:35px!important;grid-auto-flow:column dense;" ++
            "grid-area:2/3;row-gap:9px;grid-template-areas:'old';grid:7px auto 3px / 20px 25px;grid-template-rows:8px}",
    );
    const s = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(u32, 8 * 64), s.grid_template_rows.?.tracks[0].minimum);
    try std.testing.expectEqual(@as(u8, 2), s.grid_template_columns.?.len);
    try std.testing.expectEqual(@as(u8, 0), s.grid_template_areas.?.rows);
    try std.testing.expectEqual(@as(u32, 35 * 64), s.grid_auto_columns.?.tracks[0].minimum);
    try std.testing.expect(s.grid_auto_rows.?.tracks[0].auto_track);
    try std.testing.expectEqual(cascade.Grid.Flow.row, s.grid_auto_flow.?);
    try std.testing.expectEqual(@as(u32, 9), s.row_gap.?);
    try std.testing.expectEqual(@as(u8, 2), s.grid_row_start.?.line);
    try std.testing.expectEqual(@as(u8, 3), s.grid_column_start.?.line);
}

test "Grid expansion cascade keeps grid-template separate and wide grid resets all six" {
    const sheet = try cascade.parse(
        "div{grid:8px / auto-flow dense 12px;grid-template:50px / 20px}" ++
            "p{grid-auto-flow:column;grid-auto-columns:12px;grid:initial}" ++
            "aside{grid:inherit}",
    );
    const d = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(cascade.Grid.Flow.column_dense, d.grid_auto_flow.?);
    try std.testing.expectEqual(@as(u32, 12 * 64), d.grid_auto_columns.?.tracks[0].minimum);
    try std.testing.expectEqual(@as(u32, 50 * 64), d.grid_template_rows.?.tracks[0].minimum);
    const p = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(cascade.Grid.Flow.row, p.grid_auto_flow.?);
    try std.testing.expectEqual(@as(u8, 0), p.grid_auto_columns.?.len);
    const a = try sheet.computeWithParent(.{ .tag = "aside" }, &.{}, null, d);
    try std.testing.expectEqual(cascade.Grid.Flow.column_dense, a.grid_auto_flow.?);
    try std.testing.expectEqual(@as(u32, 12 * 64), a.grid_auto_columns.?.tracks[0].minimum);
}

//! CSS Grid §7.4. Render-time longhands for the ordinary grid shorthand.
//! CSSOM owns token boundaries, grammar and implicit resets. The cascade
//! applies all six winners individually only after this conversion succeeds.
const std = @import("std");
const Grid = @import("grid_values.zig");
const values = @import("cssom_values.zig");

pub const Expansion = struct {
    grid_template_rows: Grid.List,
    grid_template_columns: Grid.List,
    grid_template_areas: Grid.Areas,
    grid_auto_rows: Grid.List,
    grid_auto_columns: Grid.List,
    grid_auto_flow: Grid.Flow,
};

pub fn expand(raw: []const u8) Grid.Error!Expansion {
    const parts = values.gridTemplateComponents("grid", raw) catch return error.UnsupportedValue;
    // Areas.raw borrows stable stylesheet storage. It must never borrow the
    // temporary canonical serialization. Contiguous authored string rows
    // are representable; interleaved row sizes/line names need an owner.
    const areas = if (std.ascii.eqlIgnoreCase(parts[2].slice(), "none"))
        Grid.Areas{}
    else
        try Grid.Areas.parse(raw[0 .. std.mem.indexOfScalar(u8, raw, '/') orelse raw.len]);
    return .{
        .grid_template_rows = try Grid.List.parse(parts[0].slice()),
        .grid_template_columns = try Grid.List.parse(parts[1].slice()),
        .grid_template_areas = areas,
        .grid_auto_rows = try Grid.List.autoTracks(parts[3].slice()),
        .grid_auto_columns = try Grid.List.autoTracks(parts[4].slice()),
        .grid_auto_flow = try Grid.Flow.parse(parts[5].slice()),
    };
}

test "Grid expansion handles explicit axes and resets both implicit tracks without losing names" {
    const v = try expand("[First] 7px auto 3px / 7px auto [Last] 3px");
    try std.testing.expectEqual(@as(u8, 3), v.grid_template_rows.len);
    try std.testing.expectEqual(@as(u8, 3), v.grid_template_columns.len);
    try std.testing.expectEqualStrings("First", v.grid_template_rows.names[0].name.slice());
    try std.testing.expectEqualStrings("Last", v.grid_template_columns.names[0].name.slice());
    try std.testing.expectEqual(@as(u32, 7 * 64), v.grid_template_columns.tracks[0].minimum);
    try std.testing.expect(v.grid_auto_rows.tracks[0].auto_track);
    try std.testing.expect(v.grid_auto_columns.tracks[0].auto_track);
    try std.testing.expectEqual(Grid.Flow.row, v.grid_auto_flow);
    try std.testing.expectEqual(@as(u8, 0), v.grid_template_areas.rows);
    const none = try expand("none");
    try std.testing.expect(none.grid_template_columns.len == 0 and none.grid_template_rows.len == 0);
}

test "Grid expansion owns row, column and dense auto-flow including implicit patterns" {
    const r = try expand("dense auto-flow 12px 30px / repeat(2, 20px)");
    try std.testing.expectEqual(Grid.Flow.row_dense, r.grid_auto_flow);
    try std.testing.expectEqual(@as(u8, 0), r.grid_template_rows.len);
    try std.testing.expectEqual(@as(u8, 2), r.grid_template_columns.len);
    try std.testing.expectEqual(@as(u8, 2), r.grid_auto_rows.len);
    try std.testing.expectEqual(@as(u32, 30 * 64), r.grid_auto_rows.tracks[1].minimum);
    const c = try expand("minmax(0, auto) / auto-flow dense 12px");
    try std.testing.expectEqual(Grid.Flow.column_dense, c.grid_auto_flow);
    try std.testing.expectEqual(@as(u8, 0), c.grid_template_columns.len);
    try std.testing.expectEqual(@as(u32, 12 * 64), c.grid_auto_columns.tracks[0].minimum);
    try std.testing.expectEqual(Grid.Flow.column, (try expand("24px / auto-flow")).grid_auto_flow);
    try std.testing.expectEqual(Grid.Flow.row, (try expand("auto-flow / 24px")).grid_auto_flow);
}

test "Grid expansion borrows contiguous area text only from authored input" {
    const raw = "\"nav main\" \"nav foot\" / 32px 1fr";
    const result = try expand(raw);
    try std.testing.expectEqual(@as(u8, 2), result.grid_template_areas.rows);
    try std.testing.expectEqual(@as(u8, 2), result.grid_template_columns.len);
    try std.testing.expectEqual(@intFromPtr(raw.ptr), @intFromPtr(result.grid_template_areas.raw.ptr));
    for ([_][]const u8{ "auto-flow / auto-flow", "1px /", "1px / 2px / 3px", "1px / 1.01px", "1px / auto-flow repeat(2,10px)", "'a' 40px / 12px", "var(--value)" }) |bad|
        try std.testing.expectError(error.UnsupportedValue, expand(bad));
}

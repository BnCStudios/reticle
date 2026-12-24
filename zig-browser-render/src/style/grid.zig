const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const page_mod = @import("../page.zig");
const style_map = @import("../style_map.zig");

const RenderError = page_mod.RenderError;
const StyleMap = style_map.StyleMap;

pub fn map(m: *StyleMap) RenderError!void {
    const out = &m.out;
    out.grid_template_columns = try trackList(m, "grid-template-columns");
    out.grid_template_rows = try trackList(m, "grid-template-rows");

    const column = placement(m.cs, "grid-column-start", "grid-column-end");
    out.grid_column_start = column.start;
    out.grid_column_end = column.end;
    out.grid_column_span = column.span;
    const row = placement(m.cs, "grid-row-start", "grid-row-end");
    out.grid_row_start = row.start;
    out.grid_row_end = row.end;
    out.grid_row_span = row.span;
}

fn trackList(m: *StyleMap, property: []const u8) RenderError![]const layout_mod.TrackSize {
    const page = m.page;
    const raw = m.cs.get(property) orelse return &.{};
    if (std.ascii.eqlIgnoreCase(css_mod.parser.trimCss(raw), "none")) return &.{};
    const tracks = layout_mod.parseTrackList(page.allocator, raw) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return &.{},
    };
    errdefer page.allocator.free(tracks);
    try page.track_slices.append(page.allocator, tracks);
    return tracks;
}

const Placement = struct { start: i16 = 0, end: i16 = 0, span: u16 = 1 };

fn placement(cs: *const css_mod.ComputedStyle, start: []const u8, end: []const u8) Placement {
    var out: Placement = .{};
    // The span at the start only counts when the end is not one as well.
    for ([_][]const u8{ start, end }, [_]*i16{ &out.start, &out.end }) |property, line| {
        const s = css_mod.parser.trimCss(cs.get(property) orelse continue);
        if (std.ascii.startsWithIgnoreCase(s, "span")) {
            if (std.fmt.parseInt(u16, css_mod.parser.trimCss(s["span".len..]), 10)) |span| {
                out.span = @max(1, span);
            } else |_| {}
        } else {
            line.* = std.fmt.parseInt(i16, s, 10) catch 0;
        }
    }
    return out;
}

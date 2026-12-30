const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const page_mod = @import("../page.zig");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const RenderError = page_mod.RenderError;
const StyleMap = style_map.StyleMap;

pub fn map(m: *StyleMap) RenderError!void {
    const out = &m.out;
    if (out.display == .grid) try mapContainer(m);

    var names: layout_mod.GridLineNames = .{};
    const column = placement(m.cs, "grid-column-start", "grid-column-end");
    out.grid_column_start = column.start.number;
    out.grid_column_end = column.end.number;
    out.grid_column_span = column.span;
    names.column_start = column.start.name;
    names.column_end = column.end.name;
    names.column_span = column.span_name;
    const row = placement(m.cs, "grid-row-start", "grid-row-end");
    out.grid_row_start = row.start.number;
    out.grid_row_end = row.end.number;
    out.grid_row_span = row.span;
    names.row_start = row.start.name;
    names.row_end = row.end.name;
    names.row_span = row.span_name;
    const has_names = inline for (comptime std.meta.fieldNames(layout_mod.GridLineNames)) |name| {
        if (@field(names, name).len > 0) break true;
    } else false;
    if (!has_names) return;

    const a = m.page.text_arena.allocator();
    const kept = try a.create(layout_mod.GridLineNames);
    inline for (comptime std.meta.fieldNames(layout_mod.GridLineNames)) |name| @field(kept, name) = try a.dupe(u8, @field(names, name));
    out.grid_line_names = kept;
}

fn mapContainer(m: *StyleMap) RenderError!void {
    const a = m.page.text_arena.allocator();
    var grid: layout_mod.Grid = .{
        .columns = try template(m, "grid-template-columns"),
        .rows = try template(m, "grid-template-rows"),
        .auto_columns = (try template(m, "grid-auto-columns")).tracks,
        .auto_rows = (try template(m, "grid-auto-rows")).tracks,
    };
    if (valueOf(m.cs, "grid-template-areas")) |text| {
        if (!try orInvalid(bool, layout_mod.parseAreas(a, try a.dupe(u8, text), &grid), false)) grid.areas = &.{};
    }
    const kept = try a.create(layout_mod.Grid);
    kept.* = grid;
    m.out.grid = kept;

    const flow = m.cs.get("grid-auto-flow") orelse return;
    m.out.grid_flow = .{
        .by_column = std.ascii.findIgnoreCase(flow, "column") != null,
        .dense = std.ascii.findIgnoreCase(flow, "dense") != null,
    };
}

/// Null for a missing value and for `none`.
fn valueOf(cs: *const css_mod.ComputedStyle, property: []const u8) ?[]const u8 {
    const text = css_mod.parser.trimCss(cs.get(property) orelse return null);
    return if (std.ascii.eqlIgnoreCase(text, "none")) null else text;
}

/// A list that layout does not understand counts as `none`.
fn template(m: *StyleMap, property: []const u8) RenderError!@FieldType(layout_mod.Grid, "columns") {
    const a = m.page.text_arena.allocator();
    const text = try a.dupe(u8, valueOf(m.cs, property) orelse return .{});
    const lengths: layout_mod.GridLengths = .{ .ctx = m, .resolve_fn = resolveLength };
    return orInvalid(@FieldType(layout_mod.Grid, "columns"), layout_mod.parseTemplate(a, text, lengths), .{});
}

fn resolveLength(ctx: ?*anyopaque, text: []const u8) error{OutOfMemory}!?layout_mod.Length {
    const m: *StyleMap = @ptrCast(@alignCast(ctx.?));
    return switch (try convert.parsedLength(m, text)) {
        .auto => null,
        else => |length| length,
    };
}

fn orInvalid(T: type, result: layout_mod.LayoutError!T, invalid: T) RenderError!T {
    return result catch |err| if (err == error.OutOfMemory) error.OutOfMemory else invalid;
}

const Line = struct { number: i16 = 0, name: []const u8 = "" };
const Placement = struct { start: Line = .{}, end: Line = .{}, span: u16 = 0, span_name: []const u8 = "" };

fn placement(cs: *const css_mod.ComputedStyle, start: []const u8, end: []const u8) Placement {
    var out: Placement = .{};
    // Of two spans only that at the start counts.
    for ([_][]const u8{ start, end }, [_]*Line{ &out.start, &out.end }) |property, line| {
        var words = std.mem.tokenizeAny(u8, cs.get(property) orelse continue, " \t\r\n\x0c");
        var number: ?i32 = null;
        var name: []const u8 = "";
        var spans = false;
        while (words.next()) |word| {
            if (std.ascii.eqlIgnoreCase(word, "span")) {
                spans = true;
            } else if (std.fmt.parseInt(i32, word, 10)) |n| {
                number = n;
            } else |err| if (err == error.Overflow) {
                number = if (word[0] == '-') std.math.minInt(i16) else std.math.maxInt(i16);
            } else if (!std.ascii.eqlIgnoreCase(word, "auto")) {
                name = word;
            }
        }
        if (spans) {
            if (out.span != 0) continue;
            out.span = @intCast(std.math.clamp(number orelse 1, 1, std.math.maxInt(u16)));
            out.span_name = name;
        } else {
            line.* = .{ .number = std.math.lossyCast(i16, number orelse 0), .name = name };
        }
    }
    return out;
}

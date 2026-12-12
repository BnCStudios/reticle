//! Source-bound preformatted line geometry. This adapter retains the
//! measured scrollport separately from true highlight paint ownership.
const std = @import("std");
const css = @import("cascade");
const code = @import("step_code_track.zig");
pub const Line = struct {
    source: u32,
    parent: u32,
    style: css.Style,
    wide: ?css.Program.WideBlockInk = null,
    tokens: []const code.Token,
    /// Independently measured natural strut except for a genuinely empty
    /// source line where the explicit min-height establishes its box.
    glyph_strut: ?u32,
};
pub const Highlight = struct {
    /// The winning source style, not a new color derived from geometry.
    style: css.Style,
    wide: ?css.Program.WideBlockInk = null,
};
pub const Ink = union(enum) { ordinary, blank, highlighted: Highlight };
pub const Row = struct { source: u32, placement: code.Placed, clip: code.Rect, ink: Ink };
pub const Result = struct { scroll: code.Result, count: usize };
pub const Authority = enum { fitted_only, exact_overlay_scrollbar };
const limit: usize = 16;
const stop = error.UnprovedCodeRows;

fn px(v: ?css.PaddingLength) !u32 {
    return if (v) |n| if (n == .px and n.px <= 32768) n.px * 64 else stop else 0;
}
fn signed(v: ?css.MarginLength) !i32 {
    return if (v) |n| if (n == .px and n.px >= -32768 and n.px <= 32768) n.px * 64 else stop else 0;
}
fn activeBorder(s: css.Style, side: usize) !u32 {
    if ((s.border_width orelse 0) != 0) return stop;
    if (s.borders) |b| {
        const e = b.edges[side];
        if (e.width == 0 or e.style == .none or e.style == .hidden) return 0;
        if (e.style != .solid or e.width > 32768) return stop;
        return e.width * 64;
    }
    return 0;
}
fn rowLength(s: css.Style) !u32 {
    return if (s.min_height) |h| if (h == .px and h.px <= 32768) h.px * 64 else stop else 0;
}
fn checkLine(s: css.Style) !void {
    if (s.display != .block or (s.white_space orelse .normal) != .pre or
        (s.position orelse .static) != .static or (s.direction orelse .ltr) != .ltr or
        (s.visibility orelse .visible) != .visible or (s.content_visibility orelse .visible) != .visible or
        s.width != null or s.min_width != null or s.max_width != null or s.height != null or s.max_height != null or
        s.transform != null or s.translate != null or s.clip != null or s.clip_path != null or
        s.aspect_ratio != null or (s.float orelse .none) != .none or (s.clear orelse .none) != .none or
        (s.overflow_x orelse .visible) != .visible or (s.overflow_y orelse .visible) != .visible or
        (s.opacity orelse 1) != 1 or !std.meta.eql(s.contain orelse css.Containment{}, css.Containment{}) or
        s.container_type != null or s.hasColumns())
        return stop;
    if (try signed(s.margin_top) != 0 or try signed(s.margin_bottom) != 0 or
        try px(s.padding_top) != 0 or try px(s.padding_bottom) != 0 or
        try activeBorder(s, 0) != 0 or try activeBorder(s, 1) != 0 or try activeBorder(s, 2) != 0) return stop;
}

/// Source lines and paint values are valid only at this exact resolved
/// shell width. Callers must still replay clipping/paint/input normally.
pub fn format(shell: code.Source, lines: []const Line, shape: code.Measure, authority: Authority, output: []Row) !Result {
    if (lines.len == 0 or lines.len > limit or output.len < lines.len) return stop;
    var requirements: [limit]code.Line = undefined;
    var inks: [limit]Ink = undefined;
    for (lines, 0..) |l, i| {
        const s = l.style;
        try checkLine(s);
        const minimum = try rowLength(s);
        const empty = l.tokens.len == 0;
        if (empty and ((s.background_color != null and s.background_color.?.a != 0) or
            s.background_image != null or s.box_shadow != null or s.outline_style != null or s.hasCornerPaint() or
            s.filter != null or s.backdrop_filter != null)) return stop;
        if (l.tokens.len > 16 or (empty and (l.glyph_strut != null or minimum != shell.line_strut)) or
            (!empty and (l.glyph_strut != shell.line_strut or minimum > shell.line_strut))) return stop;
        const ml = try signed(s.margin_left);
        const mr = try signed(s.margin_right);
        const pl = try px(s.padding_left);
        const pr = try px(s.padding_right);
        const bl = try activeBorder(s, 3);
        const highlight = ml != 0 or mr != 0 or pl != 0 or pr != 0 or bl != 0;
        if (highlight) {
            if (empty or ml >= 0 or mr >= 0 or @abs(ml) != shell.port_inline_pad or @abs(mr) != shell.port_inline_pad or
                pl + bl != shell.port_inline_pad or pr != shell.port_inline_pad or bl == 0)
                return stop;
            if (l.wide) |ink| {
                // Untyped legacy colors may not silently replace the
                // qualified source colors. Inactive border edges retain
                // their value for source provenance but do not paint.
                if (ink.background == null or ink.borders[3] == null or
                    s.background_color != null or s.borders.?.edges[3].color != .transparent)
                    return stop;
            }
            inks[i] = .{ .highlighted = .{ .style = s, .wide = l.wide } };
        } else {
            if (l.wide != null) return stop;
            inks[i] = if (empty) .blank else .ordinary;
        }
        requirements[i] = .{ .id = l.source, .parent = l.parent, .tokens = l.tokens, .min_block_64 = shell.line_strut, .margin_l = ml, .margin_r = mr, .pad_l = pl, .pad_r = pr, .border_l = bl };
    }
    var placements: [limit]code.Placed = undefined;
    const scroll = try code.produce(shell, requirements[0..lines.len], shape, &placements);
    if (authority == .fitted_only and scroll.scroll_inline > scroll.scrollport.w) return stop;
    var staged: [limit]Row = undefined;
    for (placements[0..lines.len], inks[0..lines.len], staged[0..lines.len]) |p, ink, *out| {
        out.* = .{ .source = p.id, .placement = p, .clip = try code.visibleLine(scroll, p), .ink = ink };
    }
    @memcpy(output[0..lines.len], staged[0..lines.len]);
    return .{ .scroll = scroll, .count = lines.len };
}

const sample: code.Source = .{
    .item = 1,
    .shell = 2,
    .header = 3,
    .port = 4,
    .code = 5,
    .used_inline = 8640,
    .shell_inline_pad = 256,
    .shell_block_pad = 256,
    .measured_header_block = 1792,
    .port_inline_pad = 1280,
    .port_block_pad = 1280,
    .line_strut = 1280,
    .no_soft_wrap = true,
    .true_overflow_auto = true,
};
fn measured(_: *const anyopaque, s: []const u8) ?u32 {
    if (s.len == 0) return null;
    return @intCast(s.len * 640);
}
fn highlighted() css.Style {
    var edge: css.Borders = .{ .edges = @splat(.{ .style = .none, .width = 0 }) };
    edge.edges[3] = .{ .style = .solid, .width = 2, .color = .current_color };
    return .{
        .display = .block,
        .white_space = .pre,
        .margin_left = .{ .px = -20 },
        .margin_right = .{ .px = -20 },
        .padding_left = .{ .px = 18 },
        .padding_right = .{ .px = 20 },
        .borders = edge,
        .background_color = .{ .r = 16, .g = 32, .b = 64 },
    };
}
test "explicit zero-ink strut and highlighted source retain distinct geometry and ink" {
    var context: u8 = 0;
    var rows: [3]Row = undefined;
    const measure: code.Measure = .{ .ctx = &context, .advance = measured };
    const sources = [_]Line{
        .{ .source = 7, .parent = 5, .style = .{ .display = .block, .white_space = .pre, .min_height = .{ .px = 20 } }, .tokens = &.{}, .glyph_strut = null },
        .{ .source = 8, .parent = 5, .style = highlighted(), .tokens = &.{.{ .id = 9, .text = "LONG_LINE_EXCEEDS" }}, .glyph_strut = 1280 },
        .{ .source = 10, .parent = 5, .style = .{ .display = .block, .white_space = .pre }, .tokens = &.{.{ .id = 11, .text = "smaller" }}, .glyph_strut = 1280 },
    };
    const run = try format(sample, &sources, measure, .exact_overlay_scrollbar, &rows);
    try std.testing.expectEqual(@as(usize, 3), run.count);
    try std.testing.expectEqual(@as(u32, 8704), run.scroll.natural_block);
    try std.testing.expectEqual(@as(u32, 1280), rows[0].placement.box.h);
    try std.testing.expectEqual(@as(u32, 0), rows[0].placement.text_width);
    try std.testing.expect(rows[0].ink == .blank and rows[1].ink == .highlighted and rows[2].ink == .ordinary);
    try std.testing.expectEqualDeep(highlighted(), rows[1].ink.highlighted.style);
    try std.testing.expectEqual(run.scroll.scrollport.w, rows[1].clip.w);
    try std.testing.expect(rows[1].placement.box.w > rows[1].clip.w);
    try std.testing.expectEqual(@as(u32, 256), rows[1].placement.box.x);
    try std.testing.expectEqual(@as(u32, 1536), rows[1].placement.text_x);
    const saved = rows;
    try std.testing.expectError(stop, format(sample, &sources, measure, .fitted_only, &rows));
    var wrong = sources;
    wrong[1].style.padding_left = .{ .px = 19 };
    try std.testing.expectError(stop, format(sample, &wrong, measure, .exact_overlay_scrollbar, &rows));
    wrong = sources;
    wrong[0].style.min_height = null;
    try std.testing.expectError(stop, format(sample, &wrong, measure, .exact_overlay_scrollbar, &rows));
    wrong = sources;
    wrong[0].style.background_color = .{ .r = 12, .g = 12, .b = 12 };
    try std.testing.expectError(stop, format(sample, &wrong, measure, .exact_overlay_scrollbar, &rows));
    try std.testing.expectEqualDeep(saved, rows);
}

test "wide ink maps atomically to precisely its proved clipped row" {
    var context: u8 = 0;
    var out: [2]Row = undefined;
    const ink: css.Program.WideBlockInk = .{
        .background = css.ColorCSSOM.resolveWideInk("oklab(0.5 0.01 0.02 / 15%)", .{}),
        .borders = .{ null, null, null, css.ColorCSSOM.resolveWideInk("lab(60 -25 10)", .{}) },
    };
    var special = highlighted();
    special.borders.?.edges[3].color = .transparent;
    special.background_color = null;
    var lines = [_]Line{
        .{ .source = 7, .parent = 5, .style = special, .wide = ink, .tokens = &.{.{ .id = 8, .text = "WIDE ROW FILLS AND CLIPS" }}, .glyph_strut = 1280 },
        .{ .source = 9, .parent = 5, .style = .{ .display = .block, .white_space = .pre }, .tokens = &.{.{ .id = 10, .text = "NEXT" }}, .glyph_strut = 1280 },
    };
    const m: code.Measure = .{ .ctx = &context, .advance = measured };
    const result = try format(sample, &lines, m, .exact_overlay_scrollbar, &out);
    try std.testing.expectEqualDeep(ink, out[0].ink.highlighted.wide.?);
    try std.testing.expectEqual(@as(u32, 7), out[0].source);
    try std.testing.expectEqual(result.scroll.scrollport.x, out[0].clip.x);
    try std.testing.expectEqual(result.scroll.scrollport.w, out[0].clip.w);
    try std.testing.expect(out[0].placement.box.w > out[0].clip.w);
    try std.testing.expect(out[1].ink == .ordinary);
    const preserved = out;
    lines[1].wide = ink;
    try std.testing.expectError(stop, format(sample, &lines, m, .exact_overlay_scrollbar, &out));
    try std.testing.expectEqualDeep(preserved, out);
}

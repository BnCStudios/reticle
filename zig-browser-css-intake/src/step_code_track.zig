//! Small checked intrinsic/used contribution for an independently owned
//! prelformatted code track. Coordinates are 1/64px. Source bytes and IDs
//! remain caller owned; this never publishes a frame or scroll state.
const std = @import("std");
pub const Rect = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Token = struct { id: u32, text: []const u8 };
pub const Line = struct {
    id: u32,
    parent: u32,
    tokens: []const Token,
    min_block_64: u32,
    // Negative margins and matched physical padding/edge account for a
    // highlight that owns the full genuine scrollable content width.
    margin_l: i32 = 0,
    margin_r: i32 = 0,
    pad_l: u32 = 0,
    pad_r: u32 = 0,
    border_l: u32 = 0,
};
pub const Source = struct {
    item: u32,
    shell: u32,
    header: u32,
    port: u32,
    code: u32,
    used_inline: u32,
    shell_inline_pad: u32,
    shell_block_pad: u32,
    measured_header_block: u32,
    port_inline_pad: u32,
    port_block_pad: u32,
    line_strut: u32,
    no_soft_wrap: bool,
    true_overflow_auto: bool,
};
pub const Placed = struct { id: u32, box: Rect, text_x: u32, text_width: u32 };
pub const Result = struct { natural_block: u32, scrollport: Rect, code: Rect, scroll_inline: u32, initial_inline_scroll: u32 = 0 };
pub const Measure = struct { ctx: *const anyopaque, advance: *const fn (*const anyopaque, []const u8) ?u32 };
pub const Error = error{ InvalidSource, Capacity, UnprovedScroll, UnprovedWidth, UnprovedMarkup };
const limit: u32 = 32768 * 64;

fn add(a: u32, b: u32) Error!u32 {
    const result = @as(u64, a) + b;
    if (result > limit) return error.UnprovedWidth;
    return @intCast(result);
}
pub fn produce(source: Source, lines: []const Line, shape: Measure, out: []Placed) Error!Result {
    if (lines.len == 0 or lines.len > 16 or out.len < lines.len) return error.Capacity;
    if (source.item == 0 or source.shell <= source.item or source.header <= source.shell or source.port <= source.header or source.code <= source.port)
        return error.InvalidSource;
    if (!source.no_soft_wrap or !source.true_overflow_auto or source.line_strut == 0 or source.measured_header_block == 0)
        return error.UnprovedScroll;
    const half_edges = try add(source.shell_inline_pad, source.port_inline_pad);
    const all_edges = try add(half_edges, half_edges);
    if (source.used_inline <= all_edges or source.used_inline > limit) return error.UnprovedWidth;
    var width = source.used_inline - all_edges;
    var widths: [16]u32 = undefined;
    var last = source.code;
    for (lines, widths[0..lines.len]) |line, *w| {
        if (line.id <= last or line.parent != source.code) return error.InvalidSource;
        last = line.id;
        if (line.min_block_64 != source.line_strut) return error.UnprovedMarkup;
        var total_bytes: usize = 0;
        w.* = 0;
        for (line.tokens) |token| {
            if (token.id <= last or token.text.len == 0) return error.InvalidSource;
            last = token.id;
            total_bytes = std.math.add(usize, total_bytes, token.text.len) catch return error.UnprovedMarkup;
            if (total_bytes > 256) return error.UnprovedMarkup;
            for (token.text) |byte| if (byte < ' ' or byte > '~') return error.UnprovedMarkup;
            // Absolute code points are the same measured face, but actual
            // inline fragment width rounds at each source token end.
            w.* = try add(w.*, shape.advance(shape.ctx, token.text) orelse return error.UnprovedMarkup);
        }
        if (line.margin_l == 0 and line.margin_r == 0) {
            if (line.pad_l != 0 or line.pad_r != 0 or line.border_l != 0) return error.UnprovedMarkup;
        } else {
            if (line.margin_l >= 0 or line.margin_r >= 0 or @abs(line.margin_l) != source.port_inline_pad or
                @abs(line.margin_r) != source.port_inline_pad or @as(u64, line.pad_l) + line.border_l != source.port_inline_pad or
                line.pad_r != source.port_inline_pad) return error.UnprovedMarkup;
        }
        width = @max(width, w.*);
    }
    const port_y = try add(source.shell_block_pad, source.measured_header_block);
    const port_w = source.used_inline - 2 * source.shell_inline_pad;
    const code_y = try add(port_y, source.port_block_pad);
    const h = std.math.mul(u32, source.line_strut, @intCast(lines.len)) catch return error.UnprovedWidth;
    const pre_h = try add(h, try add(source.port_block_pad, source.port_block_pad));
    const scroll_w = try add(width, try add(source.port_inline_pad, source.port_inline_pad));
    const total = try add(try add(port_y, pre_h), source.shell_block_pad);
    var staged: [16]Placed = undefined;
    for (lines, widths[0..lines.len], 0..) |line, w, i| {
        const offset: u32 = @intCast(i);
        const row_y = try add(code_y, source.line_strut * offset);
        const hilite = line.margin_l != 0;
        staged[i] = .{ .id = line.id, .box = .{ .x = if (hilite) source.shell_inline_pad else half_edges, .y = row_y, .w = if (hilite) scroll_w else width, .h = source.line_strut }, .text_x = half_edges, .text_width = w };
    }
    @memcpy(out[0..lines.len], staged[0..lines.len]);
    return .{ .natural_block = total, .scrollport = .{ .x = source.shell_inline_pad, .y = port_y, .w = port_w, .h = pre_h }, .code = .{ .x = half_edges, .y = code_y, .w = width, .h = h }, .scroll_inline = scroll_w };
}
// A line may contribute its full width and still be paint-clipped by the
// PRE padding box. Keep its unfitted layout width and the exact clip separate.
pub fn visibleLine(result: Result, line: Placed) Error!Rect {
    const port = result.scrollport;
    const row = line.box;
    const port_end = try add(port.x, port.w);
    const right = @min(port_end, try add(row.x, row.w));
    if (result.initial_inline_scroll != 0 or port.w == 0 or port.h == 0 or row.h == 0 or
        row.x < port.x or right <= row.x or row.y < port.y or
        try add(row.y, row.h) > try add(port.y, port.h) or
        line.text_x < row.x or try add(line.text_x, line.text_width) > try add(row.x, row.w) or
        row.w > result.scroll_inline) return error.UnprovedScroll;
    return .{ .x = row.x, .y = row.y, .w = right - row.x, .h = row.h };
}

test "code clip leaves overflowing original extent and fraction intact" {
    const r: Result = .{
        .natural_block = 7424,
        .scrollport = .{ .x = 256, .y = 2048, .w = 30054, .h = 5120 },
        .code = .{ .x = 1536, .y = 3328, .w = 38848, .h = 2560 },
        .scroll_inline = 41408,
    };
    const l: Placed = .{ .id = 6, .box = .{ .x = 1536, .y = 3328, .w = 38848, .h = 1280 }, .text_x = 1536, .text_width = 38848 };
    try std.testing.expectEqual(@as(u32, 28774), (try visibleLine(r, l)).w);
    try std.testing.expectEqual(@as(u32, 38848), l.text_width);
    try std.testing.expectEqual(@as(u32, 41408), r.scroll_inline);
    var scrolled = r;
    scrolled.initial_inline_scroll = 1;
    try std.testing.expectError(error.UnprovedScroll, visibleLine(scrolled, l));
    var foreign = l;
    foreign.box.y = 2047;
    try std.testing.expectError(error.UnprovedScroll, visibleLine(r, foreign));
}


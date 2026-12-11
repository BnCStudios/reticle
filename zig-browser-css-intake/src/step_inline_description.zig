const std = @import("std");
pub const Face = enum { body_regular, link_semibold, inline_code, emphasis_italic };
pub const Run = struct { id: u32, parent: u32, text: []const u8, face: Face = .body_regular };
pub const Context = struct {
    item: u32,
    heading: u32,
    paragraph: u32,
    anchor: u32 = 0,
    width: u32,
    heading_block: u32,
    heading_after: u32,
    line_strut: u32,
    underline: bool = false,
    underline_offset: u32 = 0,
    underline_thickness: u32 = 0,
    authored_href: []const u8 = "",
};
pub const Measure = struct { ctx: *const anyopaque, at: *const fn (*const anyopaque, Face, []const u8) ?u32 };
pub const Fragment = struct {
    id: u32,
    start: usize,
    end: usize,
    face: Face,
    x: u32,
    y: u32,
    w: u32,
    underline: bool,
};
pub const Line = struct { start: usize, end: usize, w: u32 };
pub const Result = struct {
    natural_block: u32,
    para_block: u32,
    lines: usize,
    fragments: usize,
    anchor_source: u32,
    source_href: []const u8,
    admitted_action: bool = false,
    underline_offset: u32,
    underline_thickness: u32,
};
pub const Error = error{ UnprovedSource, UnprovedText, Capacity, UnprovedMeasure };
const max_bytes = 256;
const cap = 32;

fn size(raw: []const Run, start: usize, end: usize, measure: Measure) Error!u32 {
    var at: usize = 0;
    var w: u32 = 0;
    for (raw) |seg| {
        const stop = at + seg.text.len;
        if (stop > start and at < end) {
            const part = seg.text[@max(at, start) - at .. @min(stop, end) - at];
            const used = measure.at(measure.ctx, seg.face, part) orelse return error.UnprovedMeasure;
            w = std.math.add(u32, w, used) catch return error.UnprovedMeasure;
        }
        at = stop;
    }
    return w;
}

pub fn format(c: Context, runs: []const Run, measure: Measure, lines: []Line, fragments: []Fragment) Error!Result {
    const has_anchor = c.anchor != 0;
    if (c.item == 0 or c.heading <= c.item or c.paragraph <= c.heading or
        c.width == 0 or c.width > 32768 * 64 or c.heading_block == 0 or c.line_strut == 0)
        return error.UnprovedSource;
    if (has_anchor) {
        if (c.anchor <= c.paragraph or !c.underline or c.underline_thickness == 0 or
            c.underline_offset >= c.line_strut or !std.mem.startsWith(u8, c.authored_href, "https://"))
            return error.UnprovedSource;
    } else if (c.underline or c.authored_href.len != 0) {
        return error.UnprovedSource;
    }
    if (runs.len == 0 or runs.len > 16) return error.Capacity;
    var ascii_boundaries: [max_bytes]bool = @splat(false);
    var bytes: usize = 0;
    var last = c.paragraph;
    var saw_link = false;
    var previous_space = false;
    for (runs) |seg| {
        if (seg.id <= last or seg.text.len == 0 or seg.text.len > max_bytes - bytes or !std.unicode.utf8ValidateSlice(seg.text)) return error.UnprovedSource;
        last = seg.id;
        switch (seg.face) {
            .body_regular => if (seg.parent != c.paragraph) return error.UnprovedSource,
            .link_semibold => {
                if (!has_anchor or !previous_space or saw_link or seg.parent != c.anchor or seg.id <= c.anchor) return error.UnprovedSource;
                saw_link = true;
            },
            .inline_code, .emphasis_italic => {
                if (seg.parent <= c.paragraph or seg.id <= seg.parent) return error.UnprovedSource;
            },
        }
        var i: usize = 0;
        while (i < seg.text.len) {
            const ch = seg.text[i];
            if (ch == ' ') {
                if (previous_space or i + bytes == 0) return error.UnprovedText;
                previous_space = true;
                ascii_boundaries[bytes + i] = true;
                i += 1;
            } else if (ch >= 0x21 and ch <= 0x7e) {
                previous_space = false;
                i += 1;
            } else if (std.mem.startsWith(u8, seg.text[i..], "\xe2\x80\x99")) {
                previous_space = false;
                i += 3;
            } else return error.UnprovedText;
        }
        bytes += seg.text.len;
    }
    if (has_anchor and !saw_link) return error.UnprovedSource;
    if (previous_space) return error.UnprovedSource;

    var staged_lines: [8]Line = undefined;
    var staged_fragments: [cap]Fragment = undefined;
    var next: usize = 0;
    var n: usize = 0;
    var frag: usize = 0;
    while (next < bytes) {
        if (n >= staged_lines.len or n >= lines.len) return error.Capacity;
        var best: ?Line = null;
        for (next + 1..bytes + 1) |end| {
            if (end != bytes and !ascii_boundaries[end]) continue;
            const w = try size(runs, next, end, measure);
            if (w > c.width) break;
            best = .{ .start = next, .end = end, .w = w };
        }
        const line = best orelse return error.UnprovedMeasure;
        staged_lines[n] = line;
        var at: usize = 0;
        var x: u32 = 0;
        const y = std.math.mul(u32, @intCast(n), c.line_strut) catch return error.UnprovedMeasure;
        for (runs) |seg| {
            const stop = at + seg.text.len;
            if (stop > line.start and at < line.end) {
                if (frag >= staged_fragments.len or frag >= fragments.len) return error.Capacity;
                const start = @max(at, line.start) - at;
                const end = @min(stop, line.end) - at;
                const w = measure.at(measure.ctx, seg.face, seg.text[start..end]) orelse return error.UnprovedMeasure;
                staged_fragments[frag] = .{ .id = seg.id, .start = start, .end = end, .face = seg.face, .x = x, .y = y, .w = w, .underline = seg.face == .link_semibold };
                x = std.math.add(u32, x, w) catch return error.UnprovedMeasure;
                frag += 1;
            }
            at = stop;
        }
        if (x != line.w) return error.UnprovedMeasure;
        n += 1;
        next = line.end + @intFromBool(line.end != bytes);
    }
    const block = std.math.mul(u32, @intCast(n), c.line_strut) catch return error.UnprovedMeasure;
    const h = std.math.add(u32, c.heading_block, c.heading_after) catch return error.UnprovedMeasure;
    const total = std.math.add(u32, h, block) catch return error.UnprovedMeasure;
    @memcpy(lines[0..n], staged_lines[0..n]);
    @memcpy(fragments[0..frag], staged_fragments[0..frag]);
    return .{ .natural_block = total, .para_block = block, .lines = n, .fragments = frag, .anchor_source = c.anchor, .source_href = c.authored_href, .underline_offset = c.underline_offset, .underline_thickness = c.underline_thickness };
}

fn fixedMeasure(_: *const anyopaque, face: Face, text: []const u8) ?u32 {
    const unit: u32 = switch (face) {
        .body_regular => 8 * 64,
        .link_semibold => 9 * 64,
        .inline_code => 8 * 64,
        .emphasis_italic => 8 * 64,
    };
    return @intCast(text.len * unit);
}

test "step inline description supports anchorless inline code and emphasis runs and refuses invalid provenance" {
    const ctx: Context = .{
        .item = 1,
        .heading = 2,
        .paragraph = 3,
        .width = 400 * 64,
        .heading_block = 24 * 64,
        .heading_after = 8 * 64,
        .line_strut = 28 * 64,
    };
    const runs = [_]Run{
        .{ .id = 4, .parent = 3, .text = "Install " },
        .{ .id = 6, .parent = 5, .text = "`tailwindcss`", .face = .inline_code },
        .{ .id = 7, .parent = 3, .text = " and " },
        .{ .id = 9, .parent = 8, .text = "`@tailwindcss/vite`", .face = .inline_code },
        .{ .id = 11, .parent = 10, .text = "(optional)", .face = .emphasis_italic },
        .{ .id = 12, .parent = 3, .text = "." },
    };
    var lines: [8]Line = undefined;
    var frags: [32]Fragment = undefined;
    const r = try format(ctx, &runs, .{ .ctx = &ctx, .at = fixedMeasure }, &lines, &frags);
    try std.testing.expectEqual(@as(u32, 0), r.anchor_source);
    try std.testing.expect(r.lines >= 1);
    try std.testing.expect(r.fragments >= runs.len);

    var bad_ctx = ctx;
    bad_ctx.authored_href = "https://example.com";
    try std.testing.expectError(error.UnprovedSource, format(bad_ctx, &runs, .{ .ctx = &bad_ctx, .at = fixedMeasure }, &lines, &frags));

    const bad_code = [_]Run{
        .{ .id = 4, .parent = 3, .text = "`bad`", .face = .inline_code },
    };
    try std.testing.expectError(error.UnprovedSource, format(ctx, &bad_code, .{ .ctx = &ctx, .at = fixedMeasure }, &lines, &frags));
}

//! Fixed-width LTR line breaks and vertical baselines for measured inline-block atoms.
//! This executable seam accepts used geometry, not authored CSS lengths.
const std = @import("std");
const limit = 96;
const max_used: u32 = 2048 * 64;
pub const Insets = struct { start: u32 = 0, end: u32 = 0, before: u32 = 0, after: u32 = 0 };
pub const Atom = struct {
    width: u32,
    height: u32,
    margin: Insets = .{},
    /// Offset to last normal-flow line baseline from border top, only once
    /// the child line and visible-overflow condition have both been proved.
    last_line_baseline: ?u32 = null,
    /// One already measured collapsible space. Strip at each line start.
    gap_before: u32 = 0,
    can_break_before: bool = true,
};
pub const Rect = struct { x: u32, y: u32, width: u32, height: u32 };
pub const Strut = struct { above: u32, below: u32 };
pub const Geometry = struct {
    lines: usize = 0,
    used_height: u32 = 0,
    rects: [limit]Rect = undefined,
    line_baselines: [limit]u32 = undefined,
};

fn putLine(out: *Geometry, atoms: []const Atom, start: usize, end: usize, strut: Strut) void {
    var above = strut.above;
    var below = strut.below;
    for (atoms[start..end]) |a| {
        if (a.last_line_baseline) |base| {
            above = @max(above, a.margin.before + base);
            below = @max(below, a.height - base + a.margin.after);
        } else {
            above = @max(above, a.margin.before + a.height + a.margin.after);
        }
    }
    // Bounded by max_used times at most limit, including each margin.
    const baseline = out.used_height + above;
    var pen: u32 = 0;
    for (atoms[start..end], start..) |a, i| {
        if (i != start) pen += a.gap_before;
        const offset = a.last_line_baseline orelse a.height + a.margin.after;
        out.rects[i] = .{ .x = pen + a.margin.start, .y = baseline - offset, .width = a.width, .height = a.height };
        pen += a.margin.start + a.width + a.margin.end;
    }
    out.line_baselines[out.lines] = baseline;
    out.lines += 1;
    out.used_height = baseline + below;
}

pub const InlinePolicy = enum { wrap, visible_single_line };

pub fn layout(width: u32, strut: Strut, atoms: []const Atom, unchanged_on_error: *Geometry) !void {
    return layoutWithPolicy(width, strut, atoms, .wrap, unchanged_on_error);
}

/// Visible single-line overflow is geometry, not clip/paint authority.
/// The caller must check the real placement/aperture before publication.
pub fn layoutWithPolicy(width: u32, strut: Strut, atoms: []const Atom, policy: InlinePolicy, unchanged_on_error: *Geometry) !void {
    if (width == 0 or width > max_used or strut.above > max_used or strut.below > max_used or
        atoms.len == 0 or atoms.len > limit) return error.UnprovedInlineGeometry;
    for (atoms) |a| {
        if (a.width == 0 or a.width > max_used or a.height > max_used or a.margin.start > max_used or
            a.margin.end > max_used or a.margin.before > max_used or a.margin.after > max_used or
            a.gap_before > max_used or (a.last_line_baseline orelse 0) > a.height or
            (a.gap_before != 0 and !a.can_break_before))
            return error.UnprovedInlineGeometry;
        if (policy == .wrap and a.margin.start + a.width + a.margin.end > width) return error.UnprovedInlineOverflow;
    }
    var next: Geometry = .{};
    if (policy == .visible_single_line) {
        putLine(&next, atoms, 0, atoms.len, strut);
        unchanged_on_error.* = next;
        return;
    }
    var head: usize = 0;
    var last_break: ?usize = null;
    var i: usize = 0;
    var line_width: u32 = 0;
    while (i < atoms.len) {
        const a = atoms[i];
        const sum = a.margin.start + a.width + a.margin.end;
        if (i != head and a.can_break_before) last_break = i;
        const advance = sum + if (i == head) 0 else a.gap_before;
        if (line_width + advance <= width) {
            line_width += advance;
            i += 1;
            continue;
        }
        const split = last_break orelse return error.UnprovedInlineOverflow;
        putLine(&next, atoms, head, split, strut);
        head = split;
        i = split;
        line_width = 0;
        last_break = null;
    }
    putLine(&next, atoms, head, atoms.len, strut);
    unchanged_on_error.* = next;
}

test "empty atom falls back to bottom margin edge and whitespace collapses at wrap" {
    const px = 64;
    const items = [_]Atom{
        .{ .width = 29 * px, .height = 18 * px, .margin = .{ .start = 2 * px, .after = 4 * px } },
        .{ .width = 33 * px, .height = 30 * px, .margin = .{ .before = 3 * px }, .gap_before = 4 * px },
        .{ .width = 35 * px, .height = 17 * px, .margin = .{ .after = 5 * px }, .gap_before = 4 * px },
    };
    var g: Geometry = .{};
    try layout(70 * px, .{ .above = 15 * px, .below = 5 * px }, &items, &g);
    try std.testing.expectEqual(@as(usize, 2), g.lines);
    try std.testing.expectEqual(@as(u32, 65 * px), g.used_height);
    try std.testing.expectEqual(@as(u32, 33 * px), g.line_baselines[0]);
    try std.testing.expectEqual(@as(u32, 60 * px), g.line_baselines[1]);
    try std.testing.expectEqual(Rect{ .x = 2 * px, .y = 11 * px, .width = 29 * px, .height = 18 * px }, g.rects[0]);
    try std.testing.expectEqual(Rect{ .x = 35 * px, .y = 3 * px, .width = 33 * px, .height = 30 * px }, g.rects[1]);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 38 * px, .width = 35 * px, .height = 17 * px }, g.rects[2]);
}

test "uses actual supplied baseline, and invalid overflow does not publish partial lines" {
    const items = [_]Atom{
        .{ .width = 30, .height = 20, .last_line_baseline = 14, .margin = .{ .after = 2 } },
        .{ .width = 15, .height = 11, .margin = .{ .after = 7 } },
    };
    var g: Geometry = .{};
    try layout(50, .{ .above = 12, .below = 3 }, &items, &g);
    try std.testing.expectEqual(@as(u32, 26), g.used_height);
    try std.testing.expectEqual(@as(u32, 4), g.rects[0].y);
    try std.testing.expectEqual(@as(u32, 0), g.rects[1].y);
    const old = g.rects[0];
    var no_break = items;
    no_break[1].can_break_before = false;
    try std.testing.expectError(error.UnprovedInlineOverflow, layout(40, .{ .above = 12, .below = 3 }, &no_break, &g));
    try std.testing.expectEqual(old, g.rects[0]);
    try std.testing.expectEqual(@as(u32, 26), g.used_height);
}

test "nowrap retains real gaps and fractional inline-end overflow without erasing wrap" {
    const strut: Strut = .{ .above = 12 * 64, .below = 4 * 64 };
    const atoms: [3]Atom = .{
        .{ .width = 19 * 64 + 7, .height = 32 * 64, .last_line_baseline = strut.above },
        .{ .width = 22 * 64, .height = 32 * 64, .last_line_baseline = strut.above, .gap_before = 4 * 64 },
        .{ .width = 25 * 64 + 42, .height = 32 * 64, .last_line_baseline = strut.above },
    };
    var g: Geometry = .{};
    try layoutWithPolicy(48 * 64, strut, &atoms, .visible_single_line, &g);
    try std.testing.expectEqual(@as(usize, 1), g.lines);
    try std.testing.expectEqual(@as(u32, 23 * 64 + 7), g.rects[1].x);
    try std.testing.expectEqual(@as(u32, 70 * 64 + 49), g.rects[2].x + g.rects[2].width);
    try std.testing.expectEqual(@as(u32, 32 * 64), g.used_height);
    try layout(48 * 64, strut, &atoms, &g);
    try std.testing.expectEqual(@as(usize, 2), g.lines);
    try std.testing.expectEqual(@as(u32, 0), g.rects[2].x);
}

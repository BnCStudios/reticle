//! Real native flex lengths for a source-bound paired call-to-action row.
//! No paint, hit testing, focus, or navigation is represented by this lease.
const std = @import("std");
const flex = @import("flex_advanced.zig");
const fault = error.UnprovedPairedCtaLayout;
pub const Rect = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Source = struct { id: u32, parent: u32 };
pub const Anchor = struct {
    owner: Source,
    text: Source,
    advance_64: u32,
    line_height_64: u32,
    padding: struct { left: u32, right: u32, top: u32, bottom: u32 },
    /// Bound by computed source: passive inline-flex, row/center/center,
    /// auto basis and preferred inline/block sizes, shrink 1/grow 0.
    one_passive_inline_flex_line: bool,
    no_actions: bool,
};
pub const Row = struct {
    owner: Source,
    anchors: [2]Anchor,
    column_gap_64: u32,
    before_64: u32,
    inline_64: u32,
    block_64: u32,
};
pub const Answer = struct { owner: Source, rect: Rect, anchors: [2]struct { owner: Source, text: Source, rect: Rect, line: Rect } };

pub fn measure(owner: Source, anchors: [2]Anchor, column_gap_64: u32, before_64: u32) !Row {
    if (owner.parent == 0 or owner.id <= owner.parent or column_gap_64 > 4096 or before_64 > 8192) return fault;
    var inline_width = column_gap_64;
    var block_size: u32 = 0;
    var previous = owner.id;
    for (anchors) |a| {
        if (a.owner.parent != owner.id or a.owner.id <= previous or a.text.parent != a.owner.id or a.text.id <= a.owner.id or
            a.advance_64 == 0 or a.advance_64 > 32768 or a.line_height_64 == 0 or a.line_height_64 > 8192 or
            !a.one_passive_inline_flex_line or !a.no_actions or a.padding.left != a.padding.right or a.padding.top != a.padding.bottom or
            a.padding.left > 4096 or a.padding.top > 4096) return fault;
        const h = a.line_height_64 + a.padding.top + a.padding.bottom;
        if (block_size != 0 and h != block_size) return fault; // only equal automatic cross sizes
        block_size = h;
        inline_width += a.advance_64 + a.padding.left + a.padding.right;
        previous = a.text.id;
    }
    return .{ .owner = owner, .anchors = anchors, .column_gap_64 = column_gap_64, .before_64 = before_64, .inline_64 = inline_width, .block_64 = block_size };
}

fn contains(outer: Rect, inner: Rect) bool {
    return inner.x >= outer.x and inner.y >= outer.y and
        @as(u64, inner.x) + inner.w <= @as(u64, outer.x) + outer.w and @as(u64, inner.y) + inner.h <= @as(u64, outer.y) + outer.h;
}

/// Native parent placement provides x/y/clip. Re-run only the existing
/// horizontal flex solver on its exact shrink-to-fit auto content width.
pub fn settle(row: Row, parent_id: u32, row_id: u32, parent: Rect, marker: Rect, clip: Rect) !Answer {
    const check = try measure(row.owner, row.anchors, row.column_gap_64, row.before_64);
    if (!std.meta.eql(row, check) or parent_id != row.owner.parent or row_id != row.owner.id or
        marker.w != row.inline_64 or marker.h != row.block_64 or !contains(parent, marker) or !contains(clip, marker) or
        marker.x - parent.x != (parent.w - marker.w) / 2 or @as(u64, marker.x) + marker.w > std.math.maxInt(u32) or
        @as(u64, marker.y) + marker.h > std.math.maxInt(u32)) return fault;

    var items: [2]flex.Item = undefined;
    for (row.anchors, &items) |a, *item| {
        const width = a.advance_64 + a.padding.left + a.padding.right;
        item.* = .{ .base = width, .inner_base = a.advance_64, .min_main = width, .max_main = width, .cross = row.block_64, .cross_auto = true, .grow = 0, .shrink = 1, .order = 0, .main_before = 0, .main_after = 0, .cross_before = 0, .cross_after = 0, .alignment_override = null };
    }
    var slots: [2]flex.Slot = undefined;
    const out = try flex.place(&items, .{ .main = marker.w, .cross = marker.h, .main_gap = row.column_gap_64 }, &slots);
    if (out.main != marker.w or out.cross != marker.h) return fault;
    var answer: Answer = .{ .owner = row.owner, .rect = marker, .anchors = undefined };
    for (slots, row.anchors, &answer.anchors) |s, a, *leaf| {
        if (s.main_size != a.advance_64 + a.padding.left + a.padding.right or s.cross != 0 or s.cross_size != marker.h) return fault;
        const rect: Rect = .{ .x = marker.x + s.main, .y = marker.y + s.cross, .w = s.main_size, .h = s.cross_size };
        const line: Rect = .{ .x = rect.x + a.padding.left, .y = rect.y + a.padding.top, .w = a.advance_64, .h = a.line_height_64 };
        if (!contains(marker, rect) or !contains(rect, line)) return fault;
        leaf.* = .{ .owner = a.owner, .text = a.text, .rect = rect, .line = line };
    }
    return answer;
}

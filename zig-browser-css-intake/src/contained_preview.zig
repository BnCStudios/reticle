//! Local geometry for a two-item equal-shrink flex demo containing a
//! viewport-filling editor and a clipped preview. px64, LTR, no wrap.
//! Needs independent min-content and actual paint ownership; it never
//! classifies content relevance or authorizes skipping descendants.
const std = @import("std");

pub const Error = error{ UnprovedDemo, UnprovedInnerLayout, StaleMeasurement };
pub const Axis = enum { row, column };
pub const Edges = struct {
    top: i32 = 0,
    right: i32 = 0,
    bottom: i32 = 0,
    left: i32 = 0,
    fn block(e: Edges) i32 {
        return e.top + e.bottom;
    }
    fn inlineSize(e: Edges) i32 {
        return e.left + e.right;
    }
    fn bounded(e: Edges) bool {
        return @max(@abs(e.top), @abs(e.right), @abs(e.bottom), @abs(e.left)) <= 8192;
    }
    fn padding(e: Edges) bool {
        return e.bounded() and @min(e.top, e.right, e.bottom, e.left) >= 0;
    }
};
pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
pub const Scope = struct {
    joined_source: u32,
    editor_source: u32,
    wrap_source: u32,
    panel_source: u32,
    inner_source: u32,
    overlay_source: u32,
    epoch: u32,
    offered_inline64: i32,
    direction: Axis,
    gap64: i32,
    editor_block64: i32,
    editor_margin64: Edges,
    wrapper_margin64: Edges,
    wrapper_padding64: Edges,
    panel_cap64: i32,
    panel_block64: i32,
    // Minimum border-box extents must be authenticated separately; a
    // min-content freeze means this equal-shrink lane does not apply.
    editor_min64: i32,
    wrapper_min64: i32,
    scope_proved: bool,
};
pub const Used = struct {
    editor: Rect,
    wrapper: Rect,
    panel: Rect,
    overlay: Rect,
    clip: Rect,
    joined_block64: i32,
};
const max_extent = 2048 * 64;
fn properLength(x: i32) bool {
    return x > 0 and x <= max_extent;
}

pub const OwnedEditorMinimum = struct { editor_source: u32, row_source: u32, epoch: u32, inline64: u32 };
pub fn flexPreview(s: Scope) Error!Used {
    return flexPreviewWithEditorMinimum(s, null);
}
pub fn flexPreviewWithEditorMinimum(s: Scope, minimum: ?OwnedEditorMinimum) Error!Used {
    if (!s.scope_proved or s.epoch == 0 or s.joined_source == 0 or
        !(s.joined_source < s.editor_source and s.editor_source < s.wrap_source and s.wrap_source < s.panel_source and s.panel_source < s.inner_source and s.inner_source < s.overlay_source) or
        !properLength(s.offered_inline64) or !properLength(s.editor_block64) or !properLength(s.panel_cap64) or
        !properLength(s.panel_block64) or s.gap64 < 0 or s.gap64 > 4096 or
        s.editor_min64 < 0 or s.wrapper_min64 < 0 or !s.editor_margin64.bounded() or !s.wrapper_margin64.bounded() or !s.wrapper_padding64.padding())
        return error.UnprovedDemo;
    if (minimum) |intrinsic| if (s.direction != .row or intrinsic.editor_source != s.editor_source or
        intrinsic.row_source != s.joined_source or intrinsic.epoch != s.epoch or intrinsic.inline64 == 0 or
        intrinsic.inline64 > max_extent or intrinsic.inline64 > @as(u32, @intCast(s.editor_min64)))
        return error.UnprovedDemo;
    const a = s.editor_margin64;
    const m = s.wrapper_margin64;
    const p = s.wrapper_padding64;
    const W = s.offered_inline64;
    const wrapper_block = s.panel_block64 + p.block();
    const editor_outer = s.editor_block64 + a.block();
    const wrapper_outer = wrapper_block + m.block();
    var a_width: i32 = undefined;
    var b_width: i32 = undefined;
    var editor_start: i32 = undefined;
    var wrapper_start: i32 = undefined;
    var editor_top: i32 = undefined;
    var wrapper_top: i32 = undefined;
    var joint_h: i32 = undefined;
    switch (s.direction) {
        .row => {
            const b_content_base = W - p.inlineSize();
            const total_base = W + b_content_base;
            const free: i64 = W - 2 * W - a.inlineSize() - m.inlineSize() - s.gap64;
            if (free > 0 or b_content_base <= 0 or total_base <= 0) return error.UnprovedDemo;
            const raw = free * W;
            if (@rem(raw, total_base) != 0) return error.UnprovedDemo;
            const shrink: i32 = @intCast(@divExact(raw, total_base));
            a_width = W + shrink;
            b_width = W + @as(i32, @intCast(free)) - shrink;
            if (minimum) |intrinsic| {
                const exact: i32 = @intCast(intrinsic.inline64);
                if (a_width < exact) {
                    b_width -= exact - a_width;
                    a_width = exact;
                    if (b_width < s.wrapper_min64) return error.UnprovedDemo;
                }
            }
            editor_start = a.left;
            wrapper_start = a.inlineSize() + a_width + s.gap64 + m.left;
            joint_h = @max(0, editor_outer, wrapper_outer);
            if (@rem(joint_h - editor_outer, 2) != 0 or @rem(joint_h - wrapper_outer, 2) != 0) return error.UnprovedDemo;
            editor_top = @divExact(joint_h - editor_outer, 2) + a.top;
            wrapper_top = @divExact(joint_h - wrapper_outer, 2) + m.top;
        },
        .column => {
            // The authored 100% cross size has no auto min-width
            // redistribution. Nonzero inline margins need another lane.
            if (a.left != 0 or a.right != 0 or m.left != 0 or m.right != 0) return error.UnprovedDemo;
            a_width = W;
            b_width = W;
            editor_start = 0;
            wrapper_start = 0;
            editor_top = a.top;
            wrapper_top = editor_outer + s.gap64 + m.top;
            joint_h = editor_outer + s.gap64 + wrapper_outer;
        },
    }
    if (!properLength(a_width) or !properLength(b_width) or !properLength(joint_h) or
        a_width < (if (minimum) |intrinsic| @as(i32, @intCast(intrinsic.inline64)) else s.editor_min64) or b_width < s.wrapper_min64 or b_width <= p.inlineSize()) return error.UnprovedDemo;
    const content = b_width - p.inlineSize();
    const panel_width = @min(content, s.panel_cap64);
    if (@rem(content - panel_width, 2) != 0) return error.UnprovedDemo;
    const editor = Rect{ .x = editor_start, .y = editor_top, .w = a_width, .h = s.editor_block64 };
    const wrapper = Rect{ .x = wrapper_start, .y = wrapper_top, .w = b_width, .h = wrapper_block };
    const panel = Rect{ .x = wrapper_start + p.left + @divExact(content - panel_width, 2), .y = wrapper_top + p.top, .w = panel_width, .h = s.panel_block64 };
    // Wrapper positioned and padding box equal to border box in this
    // scope. The separate overlay can never contribute to sibling flow.
    return .{ .editor = editor, .wrapper = wrapper, .panel = panel, .overlay = wrapper, .clip = panel, .joined_block64 = joint_h };
}
pub const InnerMeasurement = struct {
    source: u32,
    epoch: u32,
    inline64: i32,
    used_content_block64: i32,
};
pub const InnerMode = union(enum) {
    fresh_skipped_no_intrinsic: void,
    active: InnerMeasurement,
    retained_skipped: InnerMeasurement,
    undecided: void,
};
pub const InnerGeometry = struct { box: Rect, scroll_max64: i32, content_measurement_required: bool, paint_descendants: bool };
/// Classification is an input from the compositor. In particular a
/// previously active nested scrolling box is not equivalent to a cold
/// skipped box at the exact same position after return.
pub fn innerGeometry(s: Scope, u: Used, pad: Edges, mode: InnerMode) Error!InnerGeometry {
    if (!pad.padding() or u.panel.w <= pad.inlineSize()) return error.UnprovedInnerLayout;
    var used = pad.block();
    var draw = false;
    switch (mode) {
        .fresh_skipped_no_intrinsic => {},
        .active, .retained_skipped => |m| {
            if (m.source != s.inner_source or m.epoch != s.epoch or m.inline64 != u.panel.w - pad.inlineSize())
                return error.StaleMeasurement;
            if (m.used_content_block64 < 0 or m.used_content_block64 > max_extent)
                return error.UnprovedInnerLayout;
            used += m.used_content_block64;
            draw = mode == .active;
        },
        .undecided => return error.UnprovedInnerLayout,
    }
    return .{ .box = .{ .x = u.panel.x, .y = u.panel.y, .w = u.panel.w, .h = used }, .scroll_max64 = @max(0, used - u.panel.h), .content_measurement_required = mode == .fresh_skipped_no_intrinsic, .paint_descendants = draw };
}

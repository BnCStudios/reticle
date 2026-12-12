//! Computed Flex style converted to typed layout values. Container admission
//! and source ownership remain with the caller.
const cascade = @import("cascade");
const layout = @import("layout");

pub fn mapFlexRow(style: cascade.Style) !layout.FlexRow {
    const direction = style.flex_direction orelse .row;
    const vertical = direction == .column or direction == .column_reverse;
    const wrapping = style.flex_wrap orelse .nowrap;
    const justification = style.justify_content orelse .normal;
    if (wrapping == .wrap_reverse and (style.align_items == .start or style.align_items == .end or
        style.align_items == .self_start or style.align_items == .self_end))
        return error.UnsupportedFlexAlignment;
    return .{
        .direction = switch (direction) {
            .row => .row,
            .row_reverse => .row_reverse,
            .column => .column,
            .column_reverse => .column_reverse,
        },
        .wrap = wrapping != .nowrap,
        .wrap_reverse = wrapping == .wrap_reverse,
        .align_content = if (style.align_content) |value| switch (value) {
            .normal, .stretch => .stretch,
            .flex_start => .start,
            .flex_end => .end,
            .start, .left => if (wrapping == .wrap_reverse) .end else .start,
            .end, .right => if (wrapping == .wrap_reverse) .start else .end,
            .center => .center,
            .space_between => .space_between,
            .space_around => .space_around,
            .space_evenly => .space_evenly,
        } else null,
        .justify_physical = justification == .start or justification == .end or justification == .left or justification == .right,
        .column_gap = style.flexGridColumnGap(),
        .row_gap = style.row_gap orelse 0,
        .justify = switch (justification) {
            .normal, .start, .flex_start, .left, .stretch => .start,
            .end, .flex_end => .end,
            .right => if (vertical) .start else .end,
            .center => .center,
            .space_between => .space_between,
            .space_around => .space_around,
            .space_evenly => .space_evenly,
        },
        .alignment = switch (style.align_items orelse .normal) {
            .normal, .stretch => .stretch,
            .start, .flex_start, .self_start => .start,
            .end, .flex_end, .self_end => .end,
            .center => .center,
            .baseline => if (vertical or wrapping == .wrap_reverse) return error.UnsupportedFlexAlignment else .baseline,
        },
    };
}

pub fn mapFlexItem(style: cascade.Style) !?layout.FlexSizing {
    if (style.flex_basis == null and style.flex_grow == null and style.flex_shrink == null and
        style.order == null and style.align_self == null) return null;
    return .{
        .basis = if (style.flex_basis) |basis| switch (basis) {
            .auto => .auto,
            .content => .content,
            .px => |value| .{ .px = value },
            .percent => |value| .{ .percent = value },
        } else .auto,
        .grow = style.flex_grow orelse 0,
        .shrink = style.flex_shrink orelse 1,
        .order = style.order orelse 0,
        .alignment_override = if (style.align_self) |alignment| switch (alignment) {
            .auto => null,
            .normal, .stretch => .stretch,
            .start, .flex_start, .self_start => .start,
            .end, .flex_end, .self_end => .end,
            .center => .center,
            .baseline => .baseline,
        } else null,
    };
}

pub fn onlyFlexInlineAuto(style: cascade.Style) bool {
    for ([_]?cascade.MarginLength{ style.margin_top, style.margin_bottom }) |maybe| {
        if (maybe) |value| if (value != .px) return false;
    }
    for ([_]?cascade.MarginLength{ style.margin_left, style.margin_right }) |maybe| {
        if (maybe) |value| if (value != .px and value != .auto) return false;
    }
    return true;
}

pub fn onlyFlexBlockAuto(style: cascade.Style) bool {
    for ([_]?cascade.MarginLength{ style.margin_left, style.margin_right }) |maybe| {
        if (maybe) |value| if (value != .px) return false;
    }
    for ([_]?cascade.MarginLength{ style.margin_top, style.margin_bottom }) |maybe| {
        if (maybe) |value| if (value != .px and value != .auto) return false;
    }
    return true;
}

test "Flex projection preserves orientation, wrap and item overrides" {
    const t = @import("std").testing;
    const row = try mapFlexRow(.{ .flex_direction = .column_reverse, .flex_wrap = .wrap, .justify_content = .right, .align_items = .center });
    try t.expect(row.direction == .column_reverse and row.wrap and row.justify == .start);
    try t.expect(row.justify_physical and row.alignment == .center);
    const child = (try mapFlexItem(.{ .flex_basis = .{ .px = 21 }, .order = 2, .align_self = .end })).?;
    try t.expect(child.basis == .px and child.basis.px == 21 and child.order == 2 and child.alignment_override == .end);
    try t.expect((try mapFlexItem(.{})) == null);
    try t.expectError(error.UnsupportedFlexAlignment, mapFlexRow(.{ .flex_direction = .column, .align_items = .baseline }));
}

//! Local geometry for one editor-owned placeholder text run. Rectangles
//! are in physical px64; the active placeholder is a separate paint
//! object, never the editable value or accessible label.
const std = @import("std");
const Rect = @import("contained_preview.zig").Rect;
const Err = error{UnprovedPlaceholderGeometry};

pub const Text = struct {
    input_source: u16,
    owner_form: u16,
    label_source: u16,
    author_present: bool,
    empty_value: bool,
    shown: bool,
    independently_shaped: bool,
    line_block: i32,
    baseline: i32,
    advance: i32,
    ink_above: i32,
    ink_below: i32,
    ink_right: i32,
    left_pad: i32,
    right_pad: i32,
};
pub const Plan = struct { line: Rect, conservative_ink: Rect, baseline: i32, value_remains_empty: bool };

pub fn place(input: Rect, p: Text) Err!Plan {
    const err = error.UnprovedPlaceholderGeometry;
    if (p.owner_form == 0 or p.owner_form >= p.label_source or p.label_source >= p.input_source or
        !p.author_present or !p.empty_value or !p.shown or !p.independently_shaped) return err;
    if (input.w <= 0 or input.h <= 0 or input.w > 8192 * 64 or input.h > 1024 * 64 or
        @abs(input.x) > 1 << 24 or @abs(input.y) > 1 << 24 or
        p.line_block <= 0 or p.line_block > input.h or @rem(input.h - p.line_block, 2) != 0 or
        p.baseline <= 0 or p.baseline >= p.line_block or p.advance <= 0 or
        p.ink_above <= 0 or p.ink_above > p.baseline or p.ink_below < 0 or p.ink_below > p.line_block - p.baseline or
        p.ink_right <= 0 or p.left_pad < 0 or p.right_pad < 0 or p.left_pad > input.w or p.right_pad > input.w)
        return err;
    const available = input.w - p.left_pad - p.right_pad;
    if (@max(p.advance, p.ink_right) > available) return err;
    const x = input.x + p.left_pad;
    const top = input.y + @divExact(input.h - p.line_block, 2);
    return .{
        .line = .{ .x = x, .y = top, .w = p.advance, .h = p.line_block },
        .conservative_ink = .{ .x = x, .y = top + p.baseline - p.ink_above, .w = p.ink_right, .h = p.ink_above + p.ink_below },
        .baseline = top + p.baseline,
        .value_remains_empty = true,
    };
}

const typed: Text = .{
    .input_source = 9,
    .owner_form = 2,
    .label_source = 3,
    .author_present = true,
    .empty_value = true,
    .shown = true,
    .independently_shaped = true,
    .line_block = 1632,
    .baseline = 1184,
    .advance = 3400,
    .ink_above = 800,
    .ink_below = 35,
    .ink_right = 3350,
    .left_pad = 44 * 64,
    .right_pad = 0,
};
test "real input placeholder gets independent visible bounds without prefilled value" {
    const placed = try place(.{ .x = 1024, .y = 10336, .w = 35712, .h = 2560 }, typed);
    try std.testing.expectEqual(Rect{ .x = 3840, .y = 10800, .w = 3400, .h = 1632 }, placed.line);
    try std.testing.expectEqual(Rect{ .x = 3840, .y = 11184, .w = 3350, .h = 835 }, placed.conservative_ink);
    try std.testing.expect(placed.value_remains_empty);
}
test "a changed editor value or uncertified visible glyph does not borrow the placeholder" {
    var changed = typed;
    changed.empty_value = false;
    const b: Rect = .{ .x = 1024, .y = 10336, .w = 35712, .h = 2560 };
    try std.testing.expectError(error.UnprovedPlaceholderGeometry, place(b, changed));
    changed = typed;
    changed.ink_below = 1024;
    try std.testing.expectError(error.UnprovedPlaceholderGeometry, place(b, changed));
}

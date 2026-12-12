//! px64 offsets for a source-bound search form inside a demo scrollport.
//! No paint, image loading, action emission or content-visibility decision
//! follows merely from this geometry. The adapter owns those obligations.
const std = @import("std");
const contained = @import("contained_preview.zig");
pub const Rect = contained.Rect;
const Guard = error{ UnprovedSearchSource, UnprovedSearchGeometry, InactiveSearch };

pub const Source = struct {
    form: u16,
    label: u16,
    holder: u16,
    icon_shell: u16,
    svg: u16,
    input: u16,
    section: u16,
    label_bound: bool,
    label_ink_clipped: bool,
    icon_pointer_inert: bool,
    input_is_editable_text: bool,
};

pub const Props = struct {
    panel_width: i32,
    panel_height: i32,
    inner_margin_top: i32,
    heading_height: i32,
    heading_after: i32,
    subheading_height: i32,
    subheading_after: i32,
    search_top_margin: i32,
    section_remainder: i32,
    content_bottom_padding: i32,
    content_left_padding: i32,
    content_right_padding: i32,
    label_inline: i32,
    label_block: i32,
    label_margin: [2]i32,
    form_top_padding: i32,
    form_bottom_padding: i32,
    form_after: i32,
    input_height: i32,
    input_inline_leading_padding: i32,
    icon_inline_leading_padding: i32,
    icon_size: [2]i32,
};

pub const Measurement = struct {
    epoch: u32,
    scrollport_source: u16,
    panel_width: i32,
};

pub const Phase = union(enum) {
    current_active: Measurement,
    previously_measured_skipped: Measurement,
    unmeasured: void,
};

pub const Used = struct {
    form: Rect,
    label: Rect,
    input: Rect,
    icon_outer: Rect,
    icon: Rect,
    section: Rect,
    inner_content_height: i32,
    used_scroll: i32,
    max_scroll: i32,
    descendant_paint_possible: bool,
    label_visually_clipped: bool,
};

fn bounded(x: i32) bool {
    return x >= 0 and x <= 16384 * 64;
}
fn positive(x: i32) bool {
    return x != 0 and bounded(x);
}

pub fn place(source: Source, current: Measurement, phase: Phase, p: Props, requested_scroll: i32) Guard!Used {
    const err = error.UnprovedSearchGeometry;
    if (current.scrollport_source == 0 or current.scrollport_source >= source.form or current.epoch == 0 or
        !(source.form < source.label and source.label < source.holder and source.holder < source.icon_shell and
            source.icon_shell < source.svg and source.svg < source.input and source.input < source.section) or
        !source.label_bound or !source.label_ink_clipped or !source.icon_pointer_inert or !source.input_is_editable_text) return error.UnprovedSearchSource;
    const measured = switch (phase) {
        .current_active, .previously_measured_skipped => |seen| seen,
        .unmeasured => return error.InactiveSearch,
    };
    if (!std.meta.eql(current, measured) or current.panel_width != p.panel_width) return error.UnprovedSearchSource;
    for ([_]i32{
        p.panel_width,  p.panel_height, p.heading_height, p.subheading_height, p.section_remainder,
        p.label_inline, p.label_block,  p.input_height,   p.icon_size[0],      p.icon_size[1],
    }) |v| if (!positive(v)) return err;
    for ([_]i32{
        p.inner_margin_top,       p.heading_after,        p.subheading_after,             p.search_top_margin,
        p.content_bottom_padding, p.content_left_padding, p.content_right_padding,        p.form_top_padding,
        p.form_bottom_padding,    p.form_after,           p.input_inline_leading_padding, p.icon_inline_leading_padding,
    }) |v| if (!bounded(v)) return err;
    if (@abs(p.label_margin[0]) > 4096 or @abs(p.label_margin[1]) > 4096) return err;
    const form_inline = p.panel_width - p.content_left_padding - p.content_right_padding;
    const icon_outer_width = p.icon_inline_leading_padding + p.icon_size[0];
    if (form_inline <= 0 or p.input_inline_leading_padding >= form_inline or icon_outer_width > p.input_inline_leading_padding or
        p.icon_size[1] > p.input_height or @rem(p.input_height - p.icon_size[1], 2) != 0) return err;
    const form_block = p.form_top_padding + p.input_height + p.form_bottom_padding;
    const prefix = p.heading_height + p.heading_after + p.subheading_height + p.subheading_after + p.search_top_margin;
    const inner_block = prefix + form_block + p.form_after + p.section_remainder + p.content_bottom_padding;
    const scrollable = p.inner_margin_top + inner_block;
    if (!positive(scrollable)) return err;
    const max_scroll = @max(0, scrollable - p.panel_height);
    const scroll = std.math.clamp(requested_scroll, 0, max_scroll);
    const left = p.content_left_padding;
    const form_y = p.inner_margin_top + prefix - scroll;
    const input_y = form_y + p.form_top_padding;
    const icon_y = input_y + @divExact(p.input_height - p.icon_size[1], 2);
    return .{
        .form = .{ .x = left, .y = form_y, .w = form_inline, .h = form_block },
        .label = .{ .x = left + p.label_margin[0], .y = input_y + p.label_margin[1], .w = p.label_inline, .h = p.label_block },
        .input = .{ .x = left, .y = input_y, .w = form_inline, .h = p.input_height },
        .icon_outer = .{ .x = left, .y = input_y, .w = icon_outer_width, .h = p.input_height },
        .icon = .{ .x = left + p.icon_inline_leading_padding, .y = icon_y, .w = p.icon_size[0], .h = p.icon_size[1] },
        .section = .{ .x = left, .y = form_y + form_block + p.form_after, .w = form_inline, .h = p.section_remainder },
        .inner_content_height = inner_block,
        .used_scroll = scroll,
        .max_scroll = max_scroll,
        .descendant_paint_possible = phase == .current_active,
        .label_visually_clipped = true,
    };
}

const proven: Source = .{
    .form = 10,
    .label = 11,
    .holder = 13,
    .icon_shell = 14,
    .svg = 15,
    .input = 17,
    .section = 18,
    .label_bound = true,
    .label_ink_clipped = true,
    .icon_pointer_inert = true,
    .input_is_editable_text = true,
};
const fresh: Measurement = .{ .epoch = 1, .scrollport_source = 3, .panel_width = 590 * 64 };
const typed: Props = .{
    .panel_width = 590 * 64,
    .panel_height = 480 * 64,
    .inner_margin_top = 72 * 64,
    .heading_height = 42 * 64,
    .heading_after = 4 * 64,
    .subheading_height = 27 * 64 + 32,
    .subheading_after = 0,
    .search_top_margin = 12 * 64,
    .section_remainder = 512 * 64 + 32,
    .content_bottom_padding = 16 * 64,
    .content_left_padding = 16 * 64,
    .content_right_padding = 16 * 64,
    .label_inline = 64,
    .label_block = 64,
    .label_margin = .{ -64, -64 },
    .form_top_padding = 4 * 64,
    .form_bottom_padding = 4 * 64,
    .form_after = 12 * 64,
    .input_height = 40 * 64,
    .input_inline_leading_padding = 44 * 64,
    .icon_inline_leading_padding = 16 * 64,
    .icon_size = .{ 16 * 64, 17 * 64 },
};
test "a visually clipped label still belongs to the real editable input" {
    const g = try place(proven, fresh, .{ .current_active = fresh }, typed, 0);
    try std.testing.expectEqual(Rect{ .x = 1024, .y = 10080, .w = 35712, .h = 3072 }, g.form);
    try std.testing.expectEqual(Rect{ .x = 960, .y = 10272, .w = 64, .h = 64 }, g.label);
    try std.testing.expectEqual(Rect{ .x = 2048, .y = 11072, .w = 1024, .h = 1088 }, g.icon);
    try std.testing.expectEqual(@as(i32, 674 * 64), g.inner_content_height);
    try std.testing.expect(g.label_visually_clipped and g.descendant_paint_possible);
}
test "scroll moves descendant boxes, retains source geometry, and clamps on real extent" {
    const active = try place(proven, fresh, .{ .current_active = fresh }, typed, 9999 * 64);
    const retained = try place(proven, fresh, .{ .previously_measured_skipped = fresh }, typed, 9999 * 64);
    try std.testing.expectEqual(@as(i32, 266 * 64), active.used_scroll);
    try std.testing.expectEqual(Rect{ .x = 1024, .y = -6944, .w = 35712, .h = 3072 }, active.form);
    try std.testing.expectEqual(active.input, retained.input);
    try std.testing.expect(!retained.descendant_paint_possible);
    try std.testing.expectError(error.InactiveSearch, place(proven, fresh, .unmeasured, typed, 0));
}
test "new computed width, absent form association or pointer-active decoration refuse" {
    var unbound = proven;
    unbound.label_bound = false;
    try std.testing.expectError(error.UnprovedSearchSource, place(unbound, fresh, .{ .current_active = fresh }, typed, 0));
    unbound = proven;
    unbound.icon_pointer_inert = false;
    try std.testing.expectError(error.UnprovedSearchSource, place(unbound, fresh, .{ .current_active = fresh }, typed, 0));
    var resized = fresh;
    resized.panel_width -= 64;
    try std.testing.expectError(error.UnprovedSearchSource, place(proven, resized, .{ .current_active = fresh }, typed, 0));
}

//! Isolated geometry for the centered panel's text-bearing tab strip.
//! Metrics come from a trusted shaped run, not from reference rectangles.
const std = @import("std");
const cap = 16;
pub const Error = error{ InvalidStrip, MissingFont, UnprovedHorizontalClip, UnprovedCrossInk, OutputCapacity };
pub const Tab = struct {
    ids: struct { item: u32, wrapper: u32, link: u32 },
    label: []const u8,
    line_block_64: u32,
    padding_before_64: u32 = 0,
    padding_after_64: u32,
    border_after_64: u32,
    margin_after_64: i32,
    nowrap: bool,
};
pub const Style = struct {
    scrollport_width_64: u32,
    start_padding_64: u32,
    end_padding_64: u32,
    gap_64: u32,
    row_border_after_64: u32,
    row_margin_after_64: u32,
};
pub const Rect = struct { x: u32, y: u32 = 0, width: u32, height: u32 };
pub const UsedTab = struct {
    ids: @FieldType(Tab, "ids"),
    flex_item: Rect,
    wrapper: Rect,
    anchor: Rect,
};
pub const Result = struct {
    client_inline_64: u32,
    member_block_64: u32,
    intrinsic_row_inline_64: u32,
    row: Rect,
};
pub const Measurer = struct { ctx: *const anyopaque, width: *const fn (*const anyopaque, []const u8) ?u32 };

fn add(a: u32, b: u32) Error!u32 {
    return std.math.add(u32, a, b) catch error.InvalidStrip;
}

pub fn measure(style: Style, tabs: []const Tab, measure_text: Measurer, out: []UsedTab) Error!Result {
    if (tabs.len == 0 or tabs.len > cap or style.scrollport_width_64 == 0)
        return error.InvalidStrip;
    if (out.len < tabs.len) return error.OutputCapacity;
    const pad = try add(style.start_padding_64, style.end_padding_64);
    if (pad >= style.scrollport_width_64) return error.UnprovedHorizontalClip;
    const available = style.scrollport_width_64 - pad;
    var staged: [cap]UsedTab = undefined;
    var at: u32 = 0;
    var cross: u32 = 0;
    for (tabs, staged[0..tabs.len], 0..) |tab, *used, i| {
        const ids = tab.ids;
        if (!tab.nowrap or tab.label.len == 0 or ids.item == 0 or ids.item >= ids.wrapper or ids.wrapper >= ids.link or
            (i != 0 and ids.item <= tabs[i - 1].ids.link) or tab.line_block_64 == 0 or tab.margin_after_64 >= 0 or tab.border_after_64 == 0)
            return error.InvalidStrip;
        if (@abs(tab.margin_after_64) > style.row_border_after_64 or @abs(tab.margin_after_64) > tab.border_after_64)
            return error.UnprovedCrossInk;
        const ink = measure_text.width(measure_text.ctx, tab.label) orelse return error.MissingFont;
        if (ink == 0) return error.MissingFont;
        const anchor_h = try add(try add(try add(tab.line_block_64, tab.padding_before_64), tab.padding_after_64), tab.border_after_64);
        const hypothetical = anchor_h - @abs(tab.margin_after_64);
        if (i != 0) at = try add(at, style.gap_64);
        const x = try add(style.start_padding_64, at);
        used.* = .{ .ids = ids, .flex_item = .{ .x = x, .width = ink, .height = hypothetical }, .wrapper = .{ .x = x, .width = ink, .height = anchor_h }, .anchor = .{ .x = x, .width = ink, .height = anchor_h } };
        cross = @max(cross, hypothetical);
        at = try add(at, ink);
    }
    if (at > available) return error.UnprovedHorizontalClip;
    const row_h = try add(cross, style.row_border_after_64);
    for (staged[0..tabs.len]) |*used| {
        used.flex_item.height = cross; // normal cross-axis stretch, not anchor width stretch
        if (used.anchor.height > row_h) return error.UnprovedCrossInk;
    }
    const result: Result = .{
        .client_inline_64 = style.scrollport_width_64,
        .member_block_64 = try add(row_h, style.row_margin_after_64),
        .intrinsic_row_inline_64 = at,
        .row = .{ .x = style.start_padding_64, .width = available, .height = row_h },
    };
    @memcpy(out[0..tabs.len], staged[0..tabs.len]);
    return result;
}


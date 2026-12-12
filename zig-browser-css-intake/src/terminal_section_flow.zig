//! Shared CSS sizing for proved terminal home sections. All shapes and text
//! metrics are supplied from current source owners; no screenshot data,
//! geometry constants, assets, or paint permissions occur in this module.
const std = @import("std");
const fail = error.UnprovedTerminalSection;
const limit = 8192 * 64;

pub const Pair = struct { left: u32, right: u32 };
fn money(x: u32) bool {
    return x > 0 and x <= limit;
}
pub const Owner = struct {
    section: u16,
    stack: u16,
    revision: u32,
    current_revision: u32,
    stack_parent: u16,
    authored_paint_containment: bool,
    inline64: u32,
    border_top64: u32,
    stack_before64: u32,
    stack_after64: u32,
};
fn whole(o: Owner, body: u32) !u32 {
    if (o.section == 0 or o.stack <= o.section or o.stack_parent != o.section or
        o.revision == 0 or o.revision != o.current_revision or !o.authored_paint_containment or
        !money(o.inline64) or !money(body) or o.border_top64 > 64 * 16 or
        o.stack_before64 > 512 * 64 or o.stack_after64 > 512 * 64) return fail;
    const result = o.border_top64 + o.stack_before64 + body + o.stack_after64;
    if (!money(result)) return fail;
    return result;
}
/// Fixed border-box percentage bases, negative free space, no min/max freeze.
/// CSS scaled shrink weights use each actual inner flex base.
pub fn weightedHalfShrink(inline64: u32, gap64: u32, content_insets64: Pair, measured_mins64: Pair) !Pair {
    if (!money(inline64) or inline64 % 2 != 0 or gap64 == 0 or gap64 >= inline64) return fail;
    const half = inline64 / 2;
    if (content_insets64.left >= half or content_insets64.right >= half) return fail;
    const left_inner = half - content_insets64.left;
    const right_inner = half - content_insets64.right;
    const all = left_inner + right_inner;
    const left_shrink = @divTrunc(@as(u64, gap64) * left_inner + all / 2, all);
    if (left_shrink >= half or gap64 - left_shrink >= half) return fail;
    const left = half - @as(u32, @intCast(left_shrink));
    const right = inline64 - gap64 - left;
    if (left < measured_mins64.left or right < measured_mins64.right or
        left <= content_insets64.left or right <= content_insets64.right) return fail;
    return .{ .left = left, .right = right };
}
pub const Panels = struct {
    source: u16,
    intro: u16,
    pair: u16,
    concluding: u16,
    pair_parent: u16,
    current_owner: u16,
    intro_block64: u32,
    pair_before64: u32,
    panel_main64: Pair,
    pair_after64: u32,
    conclusion_block64: u32,
    clipping_retains_real_assets: bool,
};
pub fn platform(owner: Owner, p: Panels) !u32 {
    if (!(owner.stack < p.source and p.source < p.intro and p.intro < p.pair and p.pair < p.concluding) or
        p.pair_parent != p.source or p.current_owner != owner.section or !p.clipping_retains_real_assets) return fail;
    for ([_]u32{ p.intro_block64, p.panel_main64.left, p.panel_main64.right, p.conclusion_block64 }) |v|
        if (!money(v)) return fail;
    if (p.pair_before64 > 512 * 64 or p.pair_after64 > 512 * 64) return fail;
    return whole(owner, p.intro_block64 + p.pair_before64 + @max(p.panel_main64.left, p.panel_main64.right) +
        p.pair_after64 + p.conclusion_block64);
}
pub const News = struct {
    source: u16,
    news_owner: u16,
    text_lines: u16,
    text_strut64: u32,
    title_end_margin64: u32,
    meta_block64: u32,
    frame_pads64: u32,
    action_and_text_preserved: bool,
};
pub const Upgrade = struct {
    source: u16,
    left: u16,
    right: u16,
    actual_parent: u16,
    present_owner: u16,
    left_block64: u32,
    news_column_heading64: u32,
    heading_signed_margin64: i32,
    news_gap64: u32,
    grid_before64: u32,
    grid_after64: u32,
    four_cards: [4]News,
};
pub fn upgrade(owner: Owner, u: Upgrade) !u32 {
    if (!(owner.stack < u.source and u.source < u.left and u.left < u.right) or
        u.actual_parent != u.source or u.present_owner != owner.section or !money(u.left_block64) or
        !money(u.news_column_heading64) or @abs(u.heading_signed_margin64) > 256 * 64 or
        u.grid_before64 > 512 * 64 or u.grid_after64 > 512 * 64 or u.news_gap64 > 512 * 64)
        return fail;
    var previous = u.right;
    var used: [4]u32 = undefined;
    for (u.four_cards, 0..) |c, i| {
        if (c.source <= previous or c.news_owner != u.right or
            c.text_lines == 0 or c.text_lines > 16 or !money(c.text_strut64) or !money(c.meta_block64) or
            c.title_end_margin64 > 512 * 64 or c.frame_pads64 > 512 * 64 or !c.action_and_text_preserved) return fail;
        const height = c.text_strut64 * @as(u32, c.text_lines) + c.title_end_margin64 + c.meta_block64 + c.frame_pads64;
        if (!money(height)) return fail;
        used[i] = height;
        previous = c.source;
    }
    const card_flow = @max(used[0], used[1]) + u.news_gap64 + @max(used[2], used[3]);
    const right = @as(i64, u.news_column_heading64) + u.heading_signed_margin64 + u.grid_before64 + card_flow + u.grid_after64;
    if (right <= 0 or right > limit) return fail;
    return whole(owner, @max(u.left_block64, @as(u32, @intCast(right))));
}

test "actual 1200px horizontal offer applies scaled content-box shrink" {
    const p = try weightedHalfShrink(1200 * 64, 20 * 64, .{ .left = 60 * 64, .right = 0 }, .{ .left = 200 * 64, .right = 170 * 64 });
    try std.testing.expectEqual(Pair{ .left = 37794, .right = 37726 }, p);
    try std.testing.expectError(fail, weightedHalfShrink(1200 * 64, 20 * 64, .{ .left = 60 * 64, .right = 0 }, .{ .left = 600 * 64, .right = 170 * 64 }));
}
test "source-owned card ropes and signed heading margin determine full upgrade block" {
    const owner: Owner = .{ .section = 2, .stack = 3, .stack_parent = 2, .revision = 8, .current_revision = 8, .authored_paint_containment = true, .inline64 = 1280 * 64, .border_top64 = 64, .stack_before64 = 8192, .stack_after64 = 8192 };
    var cards: [4]News = undefined;
    const lines = [4]u16{ 1, 6, 3, 3 };
    for (&cards, 0..) |*c, i| c.* = .{
        .source = @intCast(8 + 4 * i),
        .news_owner = 6,
        .text_lines = lines[i],
        .text_strut64 = 2464,
        .title_end_margin64 = 1024,
        .meta_block64 = 1560,
        .frame_pads64 = 2560,
        .action_and_text_preserved = true,
    };
    const out = try upgrade(owner, .{
        .source = 4,
        .left = 5,
        .right = 6,
        .actual_parent = 4,
        .present_owner = 2,
        .left_block64 = 30182,
        .news_column_heading64 = 1920,
        .heading_signed_margin64 = -512,
        .news_gap64 = 1280,
        .grid_before64 = 1280,
        .grid_after64 = 1280,
        .four_cards = cards,
    });
    try std.testing.expectEqual(@as(u32, 54160), out);
}

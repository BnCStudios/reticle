const std = @import("std");

/// One normal-flow atomic inline grid, single unwrapped anonymous text
/// item in its implicit auto track. Values are signed CSS app units (1/64px).
/// The caller supplies native shaped min/max contributions and alphabetic
/// strut extents, never inferred from an element's tag or previous frame.
pub const Input = struct {
    available: i32,
    min_content: i32,
    max_content: i32,
    padding: [4]i32, // top, right, bottom, left; no border/margins in this slice
    inner: [2]i32, // ascent/descent of the anonymous child's sole line box
    outer: [2]i32, // ascent/descent of the enclosing inline formatting context
};

pub const Used = struct {
    inline_size: i32,
    block_size: i32,
    track_inline: i32,
    track_block: i32,
    box_top: i32,
    item_top: i32,
    item_left: i32,
    line_baseline: i32,
    next_block_top: i32,
    following_inline_left: i32,
};

pub fn solve(input: Input) ?Used {
    for ([_]i32{ input.available, input.min_content, input.max_content }) |x|
        if (x < 0 or x > 32768 * 64) return null;
    for (input.padding ++ input.inner ++ input.outer) |x|
        if (x < 0 or x > 32768 * 64) return null;
    if (input.min_content > input.max_content or input.inner[0] + input.inner[1] == 0) return null;
    const horizontal = input.padding[1] + input.padding[3];
    const available_content = @max(0, input.available - horizontal);
    const track_inline = @min(input.max_content, @max(input.min_content, available_content));
    if (track_inline < input.max_content or horizontal + track_inline > input.available) return null;
    const track_block = input.inner[0] + input.inner[1];
    const atom_ascent = input.padding[0] + input.inner[0];
    const atom_descent = input.padding[2] + input.inner[1];
    const baseline = @max(input.outer[0], atom_ascent);
    const top = baseline - atom_ascent;
    const line_bottom = baseline + @max(input.outer[1], atom_descent);
    return .{
        .inline_size = horizontal + track_inline,
        .block_size = atom_ascent + atom_descent,
        .track_inline = track_inline,
        .track_block = track_block,
        .box_top = top,
        .item_top = top + input.padding[0],
        .item_left = input.padding[3],
        .line_baseline = baseline,
        .next_block_top = line_bottom,
        .following_inline_left = horizontal + track_inline,
    };
}



/// Atomic box with no in-flow child baseline. Outside alignment and its
/// subsequent line advance are independent from the painted border box.
pub fn solveKnownAtomic(available: i32, width: i32, height: i32, outer: [2]i32) ?Used {
    if (width <= 0 or width > available or height <= 0 or height > 32768 * 64 or
        available > 32768 * 64 or outer[0] < 0 or outer[1] < 0 or
        outer[0] > 32768 * 64 or outer[1] > 32768 * 64) return null;
    const baseline = @max(height, outer[0]);
    const top = baseline - height;
    return .{
        .inline_size = width,
        .block_size = height,
        .track_inline = width,
        .track_block = height,
        .box_top = top,
        .item_top = top,
        .item_left = 0,
        .line_baseline = baseline,
        .next_block_top = baseline + outer[1],
        .following_inline_left = width,
    };
}

test "empty atom outward line includes the surrounding descender, not paint height" {
    const used = solveKnownAtomic(320 * 64, 100 * 64, 60 * 64, .{ 15 * 64, 4 * 64 }).?;
    try std.testing.expectEqual(@as(i32, 60 * 64), used.block_size);
    try std.testing.expectEqual(@as(i32, 64 * 64), used.next_block_top);
    try std.testing.expectEqual(@as(i32, 0), used.box_top);
    try std.testing.expectEqual(@as(i32, 5 * 64), solveKnownAtomic(320 * 64, 10 * 64, 10 * 64, .{ 15 * 64, 4 * 64 }).?.box_top);
    try std.testing.expectEqual(null, solveKnownAtomic(8 * 64, 10 * 64, 10 * 64, .{ 15 * 64, 4 * 64 }));
}

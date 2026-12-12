//! Source-bound normal-flow geometry for a clipped two-track gallery.
//! At a held image failure, the real alternate-text run determines the
//! intrinsic minimum of a nowrap replacement. The owner's CSS ratio
//! then resolves its block size. This module does not grant paint or drop
//! the repeated track, its animation/transform, or any image requests.
const std = @import("std");
const guard = error.UnprovedGalleryFallback;
const limit = 8192 * 64;

pub const Ratio = struct { w: u16, h: u16 };
pub const Tile = struct {
    source: u16,
    image: u16,
    source_route: []const u8,
    text: []const u8,
    shaped_alt_inline64: u32,
    fallback_icon_inline64: u32,
    ratio: Ratio,
    unavailable: bool,
};
pub const Track = struct {
    source: u16,
    parent: u16,
    scope: u32,
    laid_out_inline64: u32,
    top_padding64: u32,
    bottom_padding64: u32,
    minimum_tile_percent: u16,
    inner_inline_padding64: u32,
    nowrap: bool,
    both_unbroken_and_relative_clip: bool,
    tiles: []const Tile,
};
pub const Used = struct {
    inline64: u32,
    row_block64: u32,
    track_block64: u32,
    inline_minimum_tile64: u32,
    retains_repeat_absolutely_positioned: bool,
    used_tile_inline64: [16]u32,
};

fn acquired(tile: Tile) bool {
    return tile.unavailable and tile.shaped_alt_inline64 > 0 and tile.shaped_alt_inline64 <= limit and
        tile.fallback_icon_inline64 > 0 and tile.fallback_icon_inline64 <= 64 * 64 and
        tile.source_route.len > 1 and tile.source_route[0] == '/' and tile.text.len > 0 and tile.text.len <= 160 and
        tile.ratio.w > 0 and tile.ratio.h > 0;
}
pub fn place(primary: Track, repeated: Track) !Used {
    if (primary.parent == 0 or primary.source <= primary.parent or repeated.source <= primary.source or
        primary.parent != repeated.parent or primary.scope == 0 or primary.scope != repeated.scope or
        !primary.nowrap or !repeated.nowrap or !primary.both_unbroken_and_relative_clip or !repeated.both_unbroken_and_relative_clip or
        primary.laid_out_inline64 == 0 or primary.laid_out_inline64 > limit or
        primary.laid_out_inline64 != repeated.laid_out_inline64 or primary.top_padding64 != repeated.top_padding64 or
        primary.bottom_padding64 != repeated.bottom_padding64 or primary.top_padding64 > 512 * 64 or primary.bottom_padding64 > 512 * 64 or
        primary.minimum_tile_percent == 0 or primary.minimum_tile_percent > 100 or
        primary.minimum_tile_percent != repeated.minimum_tile_percent or
        primary.inner_inline_padding64 != repeated.inner_inline_padding64 or
        primary.tiles.len == 0 or primary.tiles.len > 16 or primary.tiles.len != repeated.tiles.len)
        return guard;
    const min_raw = primary.laid_out_inline64 * primary.minimum_tile_percent;
    if (@rem(min_raw, 100) != 0) return guard;
    const minimum = @divExact(min_raw, 100);
    if (primary.inner_inline_padding64 >= minimum) return guard;

    var previous_in = primary.source;
    var previous_repeat = repeated.source;
    var block: u32 = 0;
    var inline_used: [16]u32 = @splat(0);
    for (primary.tiles, repeated.tiles, 0..) |tile, duplicate, index| {
        if (!(previous_in < tile.source and tile.source < tile.image and tile.image < repeated.source and
            previous_repeat < duplicate.source and duplicate.source < duplicate.image) or
            !acquired(tile) or !acquired(duplicate) or
            !std.mem.eql(u8, tile.source_route, duplicate.source_route) or !std.mem.eql(u8, tile.text, duplicate.text) or
            tile.shaped_alt_inline64 != duplicate.shaped_alt_inline64 or tile.fallback_icon_inline64 != duplicate.fallback_icon_inline64 or !std.meta.eql(tile.ratio, duplicate.ratio))
            return guard;
        previous_in = tile.image;
        previous_repeat = duplicate.image;
        // The observed UA shadow replacement's floated icon contributes
        // to unbroken max-content, but the nowrap alternate-text run is
        // itself indivisible. Fit-content may use the available tile width
        // between those two intrinsic values, or overflow the tile.
        const available = minimum - primary.inner_inline_padding64;
        const width = std.math.clamp(available, tile.shaped_alt_inline64, tile.shaped_alt_inline64 + tile.fallback_icon_inline64);
        inline_used[index] = width;
        const height = @divTrunc(@as(u64, width) * tile.ratio.h, tile.ratio.w);
        if (height == 0 or height > limit) return guard;
        block = @max(block, @as(u32, @intCast(height)));
    }
    return .{
        .inline64 = primary.laid_out_inline64,
        .row_block64 = block,
        .track_block64 = primary.top_padding64 + block + primary.bottom_padding64,
        .inline_minimum_tile64 = minimum,
        .retains_repeat_absolutely_positioned = true,
        .used_tile_inline64 = inline_used,
    };
}

const authored = [_]Tile{
    .{ .source = 11, .image = 12, .source_route = "/a.webp", .text = "One", .shaped_alt_inline64 = 18968, .fallback_icon_inline64 = 16 * 64, .ratio = .{ .w = 4, .h = 3 }, .unavailable = true },
    .{ .source = 15, .image = 16, .source_route = "/b.webp", .text = "Two", .shaped_alt_inline64 = 29480, .fallback_icon_inline64 = 16 * 64, .ratio = .{ .w = 4, .h = 3 }, .unavailable = true },
};
test "normal track reserves genuine maximum alternate-content ratio with repeat out of flow" {
    const main: Track = .{
        .source = 10,
        .parent = 9,
        .scope = 15,
        .laid_out_inline64 = 1280 * 64,
        .top_padding64 = 80 * 64,
        .bottom_padding64 = 80 * 64,
        .minimum_tile_percent = 25,
        .inner_inline_padding64 = 40 * 64,
        .nowrap = true,
        .both_unbroken_and_relative_clip = true,
        .tiles = &authored,
    };
    var repeat = main;
    repeat.source = 18;
    var replica = authored;
    for (&replica) |*tile| {
        tile.source += 9;
        tile.image += 9;
    }
    repeat.tiles = &replica;
    const got = try place(main, repeat);
    try std.testing.expectEqual(@as(u32, 22110), got.row_block64);
    try std.testing.expectEqual(@as(u32, 32350), got.track_block64);
    try std.testing.expectEqual(@as(u32, 20480), got.inline_minimum_tile64);
    replica[1].unavailable = false;
    try std.testing.expectError(guard, place(main, repeat));
    replica[1].unavailable = true;
    replica[1].source_route = "/other.webp";
    try std.testing.expectError(guard, place(main, repeat));
}

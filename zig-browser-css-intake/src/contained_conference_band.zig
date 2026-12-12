//! Fixed block-size flex aperture for an authored replaced image.
//! Layout owns the cover band's normal-flow contribution independently of
//! intrinsic image availability. Asset state remains explicit; neither an
//! unloaded image nor an off-aperture box proves paint, interaction, or the
//! clip owner's own scroll extent.
const std = @import("std");
const Rect = @import("contained_preview.zig").Rect;

pub const Error = error{ UnprovedCoverBand, StaleCoverBand };
pub const Source = struct {
    scrollport: u16,
    band: u16,
    marker_wrapper: u16,
    image: u16,
    after: u16,
    marker_parent: u16,
    image_parent: u16,
    band_parent: u16,
    after_parent: u16,
};
pub const Offer = struct { epoch: u32, scrollport: u16, inline64: i32 };
pub const Ratio = struct { wide: u32, tall: u32 };
pub const ImageState = union(enum) {
    pending: void,
    authenticated_unavailable: void,
    // Real intrinsic metadata from the current authored image response.
    loaded: Ratio,
};
pub const Input = struct {
    live: Offer,
    measured: Offer,
    block_start64: i32,
    band_block64: i32,
    after_margin64: i32,
    fallback_ratio: Ratio,
    image: ImageState,
    // Membership, flex sizing, overflow and position must come from the
    // current computed declarations, not element names or reference boxes.
    fixed_centered_band: bool,
    independently_clipped: bool,
};
pub const Used = struct {
    band: Rect,
    after_start64: i32,
    image_box: ?Rect,
    source_state: std.meta.Tag(ImageState),
};

fn validRatio(r: Ratio) bool {
    return r.wide > 0 and r.wide <= 32768 and r.tall > 0 and r.tall <= 32768;
}
pub const Block = struct { start: i32, end: i32, after_start: i32 };
const limit = 8192 * 64;

pub fn blockExtent(source: Source, start: i32, block: i32, after_margin: i32) Error!Block {
    if (source.scrollport == 0 or !(source.scrollport < source.band and
        source.band < source.marker_wrapper and source.marker_wrapper < source.image and
        source.image < source.after) or source.marker_parent != source.band or
        source.image_parent != source.band or source.band_parent <= source.scrollport or
        source.band_parent != source.after_parent or source.band_parent >= source.band or
        start < 0 or start > limit or block <= 0 or block > limit or after_margin < 0 or after_margin > limit)
        return error.UnprovedCoverBand;
    return .{ .start = start, .end = start + block, .after_start = start + block + after_margin };
}
pub fn place(source: Source, input: Input) Error!Used {
    const block = try blockExtent(source, input.block_start64, input.band_block64, input.after_margin64);
    if (!input.fixed_centered_band or !input.independently_clipped or !validRatio(input.fallback_ratio))
        return error.UnprovedCoverBand;
    if (input.live.epoch == 0 or input.live.scrollport != source.scrollport or
        !std.meta.eql(input.live, input.measured)) return error.StaleCoverBand;
    const width = input.live.inline64;
    if (width <= 0 or width > limit) return error.UnprovedCoverBand;

    const ratio: ?Ratio = switch (input.image) {
        .pending => null,
        .authenticated_unavailable => input.fallback_ratio,
        .loaded => |native| native,
    };
    const image_box: ?Rect = if (ratio) |r| b: {
        if (!validRatio(r)) return error.UnprovedCoverBand;
        const size = @divTrunc(@as(i64, width) * r.tall, r.wide);
        if (size <= 0 or size > limit) return error.UnprovedCoverBand;
        const height: i32 = @intCast(size);
        // Signed truncation is part of the bounded px64 centered-flex
        // lane: retain negative translated coordinates above the clip.
        break :b .{ .x = 0, .y = input.block_start64 + @divTrunc(input.band_block64 - height, 2), .w = width, .h = height };
    } else null;
    return .{
        .band = .{ .x = 0, .y = input.block_start64, .w = width, .h = input.band_block64 },
        .after_start64 = block.after_start,
        .image_box = image_box,
        .source_state = input.image,
    };
}

const fixture_source: Source = .{
    .scrollport = 4,
    .band = 9,
    .marker_wrapper = 11,
    .image = 15,
    .after = 16,
    .marker_parent = 9,
    .image_parent = 9,
    .band_parent = 7,
    .after_parent = 7,
};
fn fixture(width: i32, state: ImageState) Input {
    const offer: Offer = .{ .epoch = 1, .scrollport = 4, .inline64 = width * 64 };
    return .{
        .live = offer,
        .measured = offer,
        .block_start64 = 56 * 64,
        .band_block64 = 160 * 64,
        .after_margin64 = 12 * 64,
        .fallback_ratio = .{ .wide = 500, .tall = 263 },
        .image = state,
        .fixed_centered_band = true,
        .independently_clipped = true,
    };
}
test "pending source does not alter fixed clip or after placement and does not produce an image rect" {
    const unknown = try place(fixture_source, fixture(590, .pending));
    try std.testing.expectEqual(Rect{ .x = 0, .y = 3584, .w = 37760, .h = 10240 }, unknown.band);
    try std.testing.expectEqual(@as(i32, 14592), unknown.after_start64);
    try std.testing.expectEqual(@as(?Rect, null), unknown.image_box);
    const tall = try place(fixture_source, fixture(590, .{ .loaded = .{ .wide = 100, .tall = 300 } }));
    const wide = try place(fixture_source, fixture(590, .{ .loaded = .{ .wide = 1000, .tall = 80 } }));
    try std.testing.expectEqual(unknown.band, tall.band);
    try std.testing.expectEqual(unknown.band, wide.band);
    try std.testing.expectEqual(unknown.after_start64, tall.after_start64);
    try std.testing.expectEqual(unknown.after_start64, wide.after_start64);
    try std.testing.expect(tall.image_box.?.y < unknown.band.y and wide.image_box.?.y > unknown.band.y);
}
test "the authenticated unavailable state's authored ratio fits the pinned 1024 and 1280 reference" {
    const wide = try place(fixture_source, fixture(590, .authenticated_unavailable));
    const narrow = try place(fixture_source, fixture(462, .authenticated_unavailable));
    try std.testing.expectEqual(Rect{ .x = 0, .y = -1226, .w = 37760, .h = 19861 }, wide.image_box.?);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 928, .w = 29568, .h = 15552 }, narrow.image_box.?);
}
test "lost clip, source membership or current offer cannot inherit an old measurement" {
    var updated = fixture(590, .pending);
    updated.live.inline64 -= 64;
    try std.testing.expectError(error.StaleCoverBand, place(fixture_source, updated));
    updated = fixture(590, .pending);
    updated.independently_clipped = false;
    try std.testing.expectError(error.UnprovedCoverBand, place(fixture_source, updated));
    updated.independently_clipped = true;
    var wrong = fixture_source;
    wrong.image_parent = 7;
    try std.testing.expectError(error.UnprovedCoverBand, place(wrong, updated));
}

//! Prove the closed single-table auto/auto scrollport has zero range on
//! both axes at used CSS layout precision. Never infer scrollability from
//! a snapped paint rectangle or a CSSOM integer scrollWidth equality.
const std = @import("std");

pub const Area = struct {
    inline_64: u32,
    block_64: u32,
};

pub const Child = struct {
    inline_start_64: i64,
    block_start_64: i64,
    extent: Area,
    /// A sole in-flow direct table in this profile starts at the padding
    /// origin. Its non-collapsing bottom margin is part of its outer flow.
    trailing_block_margin_64: u32,
};

pub const ZeroRange = struct {
    padding_box: Area,
    outer_end: Area,

    pub fn prove(padding_box: Area, child: Child) !ZeroRange {
        if (padding_box.inline_64 == 0 or padding_box.block_64 == 0 or
            child.inline_start_64 != 0 or child.block_start_64 != 0 or
            child.extent.inline_64 == 0 or child.extent.block_64 == 0)
            return error.UnprovedResponsiveScrollportExtent;
        const block_end = std.math.add(u32, child.extent.block_64, child.trailing_block_margin_64) catch
            return error.UnprovedResponsiveScrollportExtent;
        if (child.extent.inline_64 > padding_box.inline_64 or block_end > padding_box.block_64)
            return error.UnprovedResponsiveScrollportExtent;
        return .{ .padding_box = padding_box, .outer_end = .{ .inline_64 = child.extent.inline_64, .block_64 = block_end } };
    }
};

test "responsive table tracks and trailing margin confirm exact used containment" {
    const width = 1018 * 64 + 42;
    const padded: Area = .{ .inline_64 = width, .block_64 = 526 * 64 };
    const child: Child = .{
        .inline_start_64 = 0,
        .block_start_64 = 0,
        .extent = .{ .inline_64 = width, .block_64 = 510 * 64 },
        .trailing_block_margin_64 = 16 * 64,
    };
    try std.testing.expectEqual(padded, (try ZeroRange.prove(padded, child)).outer_end);
    var clip = padded;
    clip.inline_64 -= 1;
    try std.testing.expectError(error.UnprovedResponsiveScrollportExtent, ZeroRange.prove(clip, child));
    clip = padded;
    clip.block_64 -= 1;
    try std.testing.expectError(error.UnprovedResponsiveScrollportExtent, ZeroRange.prove(clip, child));
}

test "reject visually fitting snapped geometry with unproved offset or overflowing margin" {
    const padded: Area = .{ .inline_64 = 200 * 64, .block_64 = 500 * 64 };
    var child: Child = .{ .inline_start_64 = 0, .block_start_64 = 0, .extent = padded, .trailing_block_margin_64 = 0 };
    child.block_start_64 = -1;
    try std.testing.expectError(error.UnprovedResponsiveScrollportExtent, ZeroRange.prove(padded, child));
    child.block_start_64 = 0;
    child.trailing_block_margin_64 = 12;
    try std.testing.expectError(error.UnprovedResponsiveScrollportExtent, ZeroRange.prove(padded, child));
    child.trailing_block_margin_64 = std.math.maxInt(u32);
    try std.testing.expectError(error.UnprovedResponsiveScrollportExtent, ZeroRange.prove(padded, child));
}

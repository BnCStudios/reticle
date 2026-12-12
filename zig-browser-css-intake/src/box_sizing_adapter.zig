//! Sizing values crossing from computed CSS into layout. Percentage and
//! fractional author values stay distinct until the chosen box or axis
//! has a basis. This adapter owns no DOM, viewport-choice or paint policy.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");

pub const BlockMeasurement = struct { content_px: u32, border_box_px: u32 };

pub fn authoredMarginMayMove(value: ?cascade.MarginLength) bool {
    const length = value orelse return false;
    return length != .auto and !cascade.MarginLength.isZero(length);
}

pub fn marginIsAuto(value: ?cascade.MarginLength) bool {
    return if (value) |length| length == .auto else false;
}

pub fn marginIsNegative(value: ?cascade.MarginLength) bool {
    return switch (value orelse return false) {
        .px, .px64, .percent => |n| n < 0,
        .auto, .cqw, .ordinary_affine => false, // affine signs are checked after real inline sizing
    };
}

pub fn marginPercent(value: ?cascade.MarginLength) i32 {
    return switch (value orelse return 0) {
        .percent => |percent| percent,
        else => 0,
    };
}

pub fn nonPercentMargin(value: ?cascade.MarginLength) i32 {
    return switch (value orelse return 0) {
        .px => |px| px,
        else => 0,
    };
}

pub fn resolveMargin(value: ?cascade.MarginLength, fallback: i32, containing_width: ?u32) !i32 {
    return switch (value orelse return fallback) {
        .auto => 0,
        .px => |px| px,
        .px64 => error.UnsupportedFractionalMargin,
        .cqw => error.UnprovenContainerFrame,
        .ordinary_affine => error.UnsupportedMarginContainingBlock,
        .percent => |percent| blk: {
            if (percent == 0) break :blk 0;
            const width = containing_width orelse return error.UnsupportedMarginContainingBlock;
            const scaled = @as(i64, percent) * width;
            if (@mod(scaled, 100) != 0) return error.UnsupportedFractionalMargin;
            const used = @divExact(scaled, 100);
            if (@abs(used) > layout.max_viewport_axis) return error.UnsupportedMarginValue;
            break :blk @intCast(used);
        },
    };
}

pub fn preferredAspectRatio(style: cascade.Style) ?layout.AspectRatio {
    return switch (style.aspect_ratio orelse .auto) {
        .auto => null,
        .ratio => |ratio| .{ .wide = ratio.wide, .tall = ratio.tall, .content_basis = ratio.content_basis },
    };
}

pub fn stretchFor(style: cascade.Style) layout.StretchSizing {
    return .{
        .width = style.width != null and style.width.? == .stretch,
        .min_width = style.min_width != null and style.min_width.? == .stretch,
        .max_width = style.max_width != null and style.max_width.? == .stretch,
        .height = style.height != null and style.height.? == .stretch,
        .min_height = style.min_height != null and style.min_height.? == .stretch,
        .max_height = style.max_height != null and style.max_height.? == .stretch,
    };
}

// Report only a definite/percentage layout bound, never the used value
// of an intrinsic preferred height. Consumers must resolve or hold it.
pub fn heightBound(height: ?cascade.Height) ?layout.Width {
    return switch (height orelse return null) {
        .px => |n| .{ .px = n },
        .percent => |n| .{ .percent = n },
        .auto, .none, .fractional_px, .stretch, .container_length, .fit_content => null,
    };
}

pub fn projectBlockHeight(tentative: f64, min_height: ?cascade.Height, max_height: ?cascade.Height) !u32 {
    const minimum: u32 = if (min_height) |min| switch (min) {
        .px => |px| px,
        .auto => 0,
        else => return error.UnsupportedFractionalGeometry,
    } else 0;
    const maximum: ?u32 = if (max_height) |max| switch (max) {
        .px => |px| px,
        .none => null,
        else => return error.UnsupportedFractionalGeometry,
    } else null;
    if (maximum) |high| {
        if (tentative >= @as(f64, @floatFromInt(high))) return @max(minimum, high);
    }
    if (tentative <= @as(f64, @floatFromInt(minimum))) return minimum;
    return error.UnsupportedFractionalGeometry;
}

/// Same definite box and absolute bounds used by ordinary block layout.
/// The inline witness has already excluded percent padding and dependent
/// horizontal inputs. Never use available height or children as the basis.
pub fn measureDefiniteContainerBlock(block: layout.Block) !BlockMeasurement {
    const preferred = block.content_height orelse return error.UnprovenContainerFrame;
    if (block.percent_padding.any() or block.relative_height != null or
        (block.min_height != null and block.min_height.? != .px) or
        (block.max_height != null and block.max_height.? != .px))
        return error.UnprovenContainerFrame;
    const border = block.border_edges orelse layout.Insets{
        .top = block.border_width,
        .right = block.border_width,
        .bottom = block.border_width,
        .left = block.border_width,
    };
    const padding = block.padding orelse layout.Insets{};
    const inset = padding.top + padding.bottom + border.top + border.bottom;
    const bounds = try layout.HeightBounds.resolve(block.min_height, block.max_height, null, block.box_sizing, inset);
    const content = bounds.definite(try layout.resolveHeightBound(.{ .px = preferred }, null, block.box_sizing, inset)).?;
    return .{ .content_px = content, .border_box_px = content + inset };
}

pub fn fixedHeight(height: ?cascade.Height) ?u32 {
    return switch (height orelse return null) {
        .px => |n| n,
        else => null,
    };
}

pub fn percentHeight(height: ?cascade.Height) ?u32 {
    return switch (height orelse return null) {
        .percent => |n| n,
        else => null,
    };
}

pub fn requiresHeightFlow(style: cascade.Style) bool {
    return stretchFor(style).blockAxis() or percentHeight(style.height) != null or heightBound(style.min_height) != null or heightBound(style.max_height) != null;
}

pub fn fractionalWidth(w: ?cascade.Width) ?layout.FractionalWidth {
    return if (w) |value| switch (value) {
        .fractional_px => |d| .{ .significand = d.significand, .scale = d.scale, .unit = .px },
        .fractional_percent => |d| .{ .significand = d.significand, .scale = d.scale, .unit = .percent },
        else => null,
    } else null;
}

pub fn widthBound(width: ?cascade.Width) !?layout.Width {
    return switch (width orelse return null) {
        .px => |n| .{ .px = n },
        .percent => |n| .{ .percent = n },
        .min_content, .max_content, .fit_content => error.UnsupportedIntrinsicInlineSize,
        .fractional_px, .fractional_percent, .ordinary_affine => error.UnsupportedFractionalWidthScope,
        .stretch => null,
    };
}

pub fn paddingPixels(length: ?cascade.PaddingLength) ?u32 {
    return switch (length orelse return null) {
        .px => |value| value,
        .percent, .ordinary_affine => null,
    };
}

fn paddingPercent(length: ?cascade.PaddingLength) ?f64 {
    return switch (length orelse return null) {
        .percent => |value| value,
        .px, .ordinary_affine => null,
    };
}

pub fn percentagePaddingFor(style: cascade.Style) layout.PercentPadding {
    return .{
        .top = paddingPercent(style.padding_top),
        .right = paddingPercent(style.padding_right),
        .bottom = paddingPercent(style.padding_bottom),
        .left = paddingPercent(style.padding_left),
    };
}

pub fn paddingFor(style: cascade.Style, default_padding: u32) ?layout.Insets {
    if (style.padding_top == null and style.padding_right == null and style.padding_bottom == null and style.padding_left == null) return null;
    // The compositor default is per side. A longhand only replaces its
    // own side; an authored zero must still override the default.
    return .{
        .top = paddingPixels(style.padding_top) orelse default_padding,
        .right = paddingPixels(style.padding_right) orelse default_padding,
        .bottom = paddingPixels(style.padding_bottom) orelse default_padding,
        .left = paddingPixels(style.padding_left) orelse default_padding,
    };
}

test "size host witness reads post-border and bound-clamped content height" {
    const border: layout.Insets = .{ .top = 2, .bottom = 3, .left = 7, .right = 11 };
    var block: layout.Block = .{
        .id = 1,
        .text = "",
        .content_height = 120,
        .padding = .{ .top = 17, .bottom = 18, .left = 9, .right = 10 },
        .border_edges = border,
        .box_sizing = .border_box,
        .min_height = .{ .px = 110 },
        .max_height = .{ .px = 100 },
    };
    try std.testing.expectEqual(BlockMeasurement{ .content_px = 70, .border_box_px = 110 }, try measureDefiniteContainerBlock(block));
    block.box_sizing = .content_box;
    try std.testing.expectEqual(BlockMeasurement{ .content_px = 110, .border_box_px = 150 }, try measureDefiniteContainerBlock(block));
    block.content_height = null;
    try std.testing.expectError(error.UnprovenContainerFrame, measureDefiniteContainerBlock(block));
}

test "width kinds preserve fractional units and reject an unsupported bound" {
    try std.testing.expectEqual(layout.Width{ .px = 32 }, (try widthBound(.{ .px = 32 })).?);
    try std.testing.expectEqual(layout.Width{ .percent = 75 }, (try widthBound(.{ .percent = 75 })).?);
    try std.testing.expectEqual(@as(?layout.Width, null), try widthBound(.stretch));
    try std.testing.expectError(error.UnsupportedIntrinsicInlineSize, widthBound(.fit_content));
    const fraction: cascade.Width = .{ .fractional_percent = .{ .significand = 125, .scale = 1 } };
    try std.testing.expectEqual(layout.FractionalWidth{ .significand = 125, .scale = 1, .unit = .percent }, fractionalWidth(fraction).?);
    try std.testing.expectError(error.UnsupportedFractionalWidthScope, widthBound(fraction));
}

test "box padding keeps zero, omission and independent percentage evidence apart" {
    const style: cascade.Style = .{ .padding_top = .{ .percent = 12.5 }, .padding_left = .{ .px = 0 } };
    try std.testing.expectEqual(@as(?layout.Insets, null), paddingFor(.{}, 9));
    try std.testing.expectEqual(layout.Insets{ .top = 9, .right = 9, .bottom = 9, .left = 0 }, paddingFor(style, 9).?);
    const percentages = percentagePaddingFor(style);
    try std.testing.expectEqual(@as(?f64, 12.5), percentages.top);
    try std.testing.expectEqual(@as(?f64, null), percentages.left);
}

test "signed margin resolves only against an exact admitting width" {
    try std.testing.expectEqual(@as(i32, 3), try resolveMargin(null, 3, null));
    try std.testing.expectEqual(@as(i32, 0), try resolveMargin(.auto, 3, null));
    try std.testing.expectEqual(@as(i32, 0), try resolveMargin(.{ .percent = 0 }, 3, null));
    try std.testing.expectEqual(@as(i32, -12), try resolveMargin(.{ .percent = -25 }, 3, 48));
    try std.testing.expectError(error.UnsupportedFractionalMargin, resolveMargin(.{ .percent = -25 }, 3, 47));
    try std.testing.expectError(error.UnsupportedMarginContainingBlock, resolveMargin(.{ .percent = -25 }, 3, null));
    try std.testing.expectError(error.UnprovenContainerFrame, resolveMargin(.{ .cqw = 2.5 }, 3, 48));
}

test "continuous preferred height only crosses a dominating integral bound" {
    try std.testing.expectEqual(@as(u32, 13), try projectBlockHeight(3.5, .{ .px = 13 }, null));
    try std.testing.expectEqual(@as(u32, 17), try projectBlockHeight(37.5, null, .{ .px = 17 }));
    try std.testing.expectEqual(@as(u32, 18), try projectBlockHeight(37.5, .{ .px = 18 }, .{ .px = 17 }));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, projectBlockHeight(3.5, null, .{ .px = 17 }));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, projectBlockHeight(3.5, .{ .percent = 17 }, null));
    try std.testing.expect(requiresHeightFlow(.{ .max_height = .stretch }));
    try std.testing.expect(requiresHeightFlow(.{ .height = .{ .percent = 30 } }));
    try std.testing.expect(!requiresHeightFlow(.{ .height = .{ .px = 20 } }));
}

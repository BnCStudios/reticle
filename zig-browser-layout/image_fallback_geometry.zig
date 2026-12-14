//! Geometry for an edge-free static block IMG with no decoded natural size,
//! CSS height:auto and max-width:100%, and its independently ordered holder.
//! The caller owns resolved CSS/cascade and the resource terminal state.
//! Nothing here authorizes fetching, intrinsic dimensions or visible paint.
const std = @import("std");

pub const unit: u32 = 64;
const max_hint_axis_px: u32 = 4096;
const max_solved_axis_64: u32 = 32_768 * unit;
pub const Error = error{ UnprovedFallbackImageGeometry, RequiresFallbackContentLayout };

/// This describes an already established formatting choice, not the
/// text of ALT or HTTP status. Standards-mode alternate text can be
/// non-replaced and can size independently of presentational hints.
pub const Formatting = enum {
    proven_dimension_preserving_box,
    ordinary_alternate_text_flow,
    separately_proven_zero_box,
    unknown,
};

pub const Dimensions = struct {
    inline_px: u32,
    block_px: u32,

    fn valid(dims: Dimensions) bool {
        return dims.inline_px != 0 and dims.block_px != 0 and
            dims.inline_px <= max_hint_axis_px and dims.block_px <= max_hint_axis_px;
    }
};

/// SOURCE contributes both dimensions or neither in this subset. A single
/// authored axis is not the same state as an absent pair.
pub const SourceDimensions = union(enum) {
    neither,
    both: Dimensions,
    partial_or_invalid,
};

pub const Selection = union(enum) {
    source: SourceDimensions,
    img,
};

pub const Authority = enum { selected_source, img_for_absent_source_hints, selected_img };

pub const Hints = struct {
    axes: Dimensions,
    authority: Authority,

    /// A preferred size from authored hints, never a used block height.
    /// Non-replaced alternate content can exceed this in its block axis.
    pub fn preferredBox(hints: Hints, holder_inline_64: u32) Error!PreferredBox {
        if (!hints.axes.valid() or holder_inline_64 == 0 or holder_inline_64 > max_solved_axis_64)
            return error.UnprovedFallbackImageGeometry;
        const image_inline_64 = @min(hints.axes.inline_px * unit, holder_inline_64);
        const image_block_64 = @as(u64, image_inline_64) * hints.axes.block_px / hints.axes.inline_px;
        if (image_block_64 == 0 or image_block_64 > max_solved_axis_64)
            return error.UnprovedFallbackImageGeometry;
        return .{ .image_inline_64 = image_inline_64, .ratio_block_64 = @intCast(image_block_64) };
    }

    pub fn resolve(hints: Hints, formatting: Formatting, holder_inline_64: u32) Error!UsedImageAndHolder {
        switch (formatting) {
            .proven_dimension_preserving_box => {},
            .ordinary_alternate_text_flow => return error.RequiresFallbackContentLayout,
            .separately_proven_zero_box, .unknown => return error.UnprovedFallbackImageGeometry,
        }
        const preferred = try hints.preferredBox(holder_inline_64);
        // Only for the proved sole edge-free child with no vertical margin.
        // The child need not fill the parent's inline extent.
        return .{
            .authority = hints.authority,
            .image_inline_64 = preferred.image_inline_64,
            .image_block_64 = preferred.ratio_block_64,
            .holder_inline_64 = holder_inline_64,
            .holder_block_64 = preferred.ratio_block_64,
        };
    }
};

pub const PreferredBox = struct {
    image_inline_64: u32,
    ratio_block_64: u32,
};

pub const UsedImageAndHolder = struct {
    authority: Authority,
    image_inline_64: u32,
    image_block_64: u32,
    holder_inline_64: u32,
    holder_block_64: u32,
};

/// Parse/selection and cascade remain upstream. In particular, this is not
/// a late choice between network candidates, nor a fill-in missing axis.
pub fn dimensionHints(selection: Selection, img: Dimensions) Error!Hints {
    if (!img.valid()) return error.UnprovedFallbackImageGeometry;
    return switch (selection) {
        .img => .{ .axes = img, .authority = .selected_img },
        .source => |source| switch (source) {
            .both => |axes| if (axes.valid()) .{ .axes = axes, .authority = .selected_source } else error.UnprovedFallbackImageGeometry,
            .neither => .{ .axes = img, .authority = .img_for_absent_source_hints },
            .partial_or_invalid => error.UnprovedFallbackImageGeometry,
        },
    };
}

test "selected source can be narrower than its independently ordered holder" {
    const img: Dimensions = .{ .inline_px = 1400, .block_px = 980 };
    const selected = try dimensionHints(.{ .source = .{ .both = .{ .inline_px = 320, .block_px = 160 } } }, img);
    const used = try selected.resolve(.proven_dimension_preserving_box, 634 * unit);
    try std.testing.expectEqualDeep(UsedImageAndHolder{
        .authority = .selected_source,
        .image_inline_64 = 320 * unit,
        .image_block_64 = 160 * unit,
        .holder_inline_64 = 634 * unit,
        .holder_block_64 = 160 * unit,
    }, used);
}

test "matched SOURCE and absent SOURCE dimensions are different actual ratio authorities" {
    const img: Dimensions = .{ .inline_px = 1400, .block_px = 980 };
    const source = try dimensionHints(.{ .source = .{ .both = .{ .inline_px = 1400, .block_px = 700 } } }, img);
    const fallback = try dimensionHints(.{ .source = .neither }, img);
    const img_choice = try dimensionHints(.img, img);
    try std.testing.expectEqual(@as(u32, 317 * unit), (try source.resolve(.proven_dimension_preserving_box, 634 * unit)).image_block_64);
    try std.testing.expectEqual(@as(u32, 28403), (try fallback.resolve(.proven_dimension_preserving_box, 634 * unit)).image_block_64);
    try std.testing.expectEqual(Authority.img_for_absent_source_hints, fallback.authority);
    try std.testing.expectEqual(Authority.selected_img, img_choice.authority);
    try std.testing.expectError(error.UnprovedFallbackImageGeometry, dimensionHints(.{ .source = .partial_or_invalid }, img));
    try std.testing.expectError(error.UnprovedFallbackImageGeometry, dimensionHints(.img, .{ .inline_px = 0, .block_px = 10 }));
    try std.testing.expectError(error.UnprovedFallbackImageGeometry, source.resolve(.proven_dimension_preserving_box, 0));
}

test "source block height is preserved at fractional holder widths before paint" {
    const img: Dimensions = .{ .inline_px = 1400, .block_px = 980 };
    const source = try dimensionHints(.{ .source = .{ .both = .{ .inline_px = 1400, .block_px = 700 } } }, img);
    const a = try source.resolve(.proven_dimension_preserving_box, 610 * unit + 1);
    try std.testing.expectEqual(@as(u32, 610 * unit + 1), a.image_inline_64);
    try std.testing.expectEqual(@as(u32, 305 * unit), a.holder_block_64);
}

test "a settled image can format alternate text as ordinary flow rather than forced ratio" {
    const hints = try dimensionHints(.img, .{ .inline_px = 1600, .block_px = 900 });
    try std.testing.expectError(error.RequiresFallbackContentLayout, hints.resolve(.ordinary_alternate_text_flow, 420 * unit));
    try std.testing.expectError(error.UnprovedFallbackImageGeometry, hints.resolve(.unknown, 420 * unit));
    try std.testing.expectError(error.UnprovedFallbackImageGeometry, hints.resolve(.separately_proven_zero_box, 420 * unit));
}

/// Real non-replaced text/indicator size contribution to the ratio-dependent
/// axis. Created only after shaping the actual selected alternate content.
pub const AltBlockFit = struct {
    hints: Hints,
    minimum_inline_64: u32,
    minimum_block_64: u32,
    preferred_ratio_applies: bool,

    pub fn resolve(fit: AltBlockFit, actual_holder_inline_64: u32) Error!UsedImageAndHolder {
        const p = try fit.hints.preferredBox(actual_holder_inline_64);
        if (fit.minimum_inline_64 == 0 or fit.minimum_inline_64 > p.image_inline_64 or
            fit.minimum_block_64 == 0 or fit.minimum_block_64 > 128 * unit)
            return error.RequiresFallbackContentLayout;
        const block = if (fit.preferred_ratio_applies)
            @max(p.ratio_block_64, fit.minimum_block_64)
        else
            fit.minimum_block_64;
        return .{ .authority = fit.hints.authority, .image_inline_64 = p.image_inline_64,
            .holder_inline_64 = actual_holder_inline_64, .image_block_64 = block, .holder_block_64 = block };
    }
};

test "actual alternate line is a block minimum, not replacement natural height" {
    const source = try dimensionHints(.{ .source = .{ .both = .{ .inline_px = 320, .block_px = 160 } } },
        .{ .inline_px = 1400, .block_px = 700 });
    var fit: AltBlockFit = .{ .hints = source, .minimum_inline_64 = 40 * unit,
        .minimum_block_64 = 20 * unit, .preferred_ratio_applies = true };
    const main = try fit.resolve(634 * unit);
    try std.testing.expectEqual(@as(u32, 160 * unit), main.holder_block_64);
    try std.testing.expectEqual(@as(u32, 320 * unit), main.image_inline_64);
    fit.preferred_ratio_applies = false;
    try std.testing.expectEqual(@as(u32, 20 * unit), (try fit.resolve(634 * unit)).holder_block_64);
    try std.testing.expectError(error.RequiresFallbackContentLayout, fit.resolve(39 * unit));
}

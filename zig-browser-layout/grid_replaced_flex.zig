const std = @import("std");
const grid = @import("grid_tracks.zig");

/// A bounded Grid item holding one replacement with independently proved
/// inline cap and aspect ratio. The original Flex specialization preserves
/// its automatic inline-start margin; the ordinary block specialization is
/// a stretch-only carrier for a sole edge-less, potentially unpainted child.
pub const Fit = struct {
    max_inline_64: u32,
    ratio_inline: u16,
    ratio_block: u16,
    host_kind: enum { flex, ordinary_block } = .flex,
    inline_mode: enum { fit_end, stretch_box } = .fit_end,

    pub const Error = error{ UnsupportedGridReplacedFlex };
    pub const Sizing = struct {
        inline_64: u32,
        natural_block_64: u32,
        margin_start_64: u32,
    };

    pub fn measure(self: Fit, area_inline_64: u32) Error!Sizing {
        if (area_inline_64 == 0 or self.max_inline_64 == 0 or
            area_inline_64 > grid.max_extent or self.max_inline_64 > grid.max_extent or
            self.ratio_inline == 0 or self.ratio_block == 0)
            return error.UnsupportedGridReplacedFlex;
        if (self.inline_mode == .stretch_box and area_inline_64 > self.max_inline_64)
            return error.UnsupportedGridReplacedFlex;
        const inline_size = @min(self.max_inline_64, area_inline_64);
        const natural = @as(u64, inline_size) * self.ratio_block / self.ratio_inline;
        if (natural == 0 or natural > grid.max_extent) return error.UnsupportedGridReplacedFlex;
        return .{ .inline_64 = inline_size, .natural_block_64 = @intCast(natural), .margin_start_64 = area_inline_64 - inline_size };
    }

    pub const Use = struct {
        inline_64: u32,
        block_64: u32,
        margin_start_64: u32,
    };
    pub fn stretch(self: Fit, area_inline_64: u32, track_block_64: u32) Error!Use {
        const size = try self.measure(area_inline_64);
        if (track_block_64 < size.natural_block_64 or track_block_64 > grid.max_extent)
            return error.UnsupportedGridReplacedFlex;
        return .{ .inline_64 = size.inline_64, .block_64 = track_block_64, .margin_start_64 = size.margin_start_64 };
    }
};

test "single replaced flex fit keeps explicit cap, exact fractional size and start auto margin" {
    const fit: Fit = .{ .max_inline_64 = 216 * 64, .ratio_inline = 8, .ratio_block = 9 };
    try std.testing.expectEqualDeep(Fit.Sizing{ .inline_64 = 12502, .natural_block_64 = 14064, .margin_start_64 = 0 }, try fit.measure(12502));
    try std.testing.expectEqualDeep(Fit.Use{ .inline_64 = 12502, .block_64 = 15769, .margin_start_64 = 0 }, try fit.stretch(12502, 15769));
    try std.testing.expectEqualDeep(Fit.Use{ .inline_64 = 13824, .block_64 = 27596, .margin_start_64 = 192 }, try fit.stretch(14016, 27596));
    try std.testing.expectError(error.UnsupportedGridReplacedFlex, fit.stretch(12502, 14063));
    try std.testing.expectError(error.UnsupportedGridReplacedFlex, (Fit{ .max_inline_64 = 12, .ratio_inline = 0, .ratio_block = 3 }).measure(9));
}

test "a stretched Grid host refuses a narrower centered replacement without its child offset" {
    const fit: Fit = .{ .max_inline_64 = 216 * 64, .ratio_inline = 8, .ratio_block = 9, .inline_mode = .stretch_box };
    try std.testing.expectEqual(Fit.Use{ .inline_64 = 13824, .block_64 = 27596, .margin_start_64 = 0 }, try fit.stretch(13824, 27596));
    try std.testing.expectError(error.UnsupportedGridReplacedFlex, fit.stretch(13825, 27596));
}

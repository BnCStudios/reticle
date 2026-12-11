//! Out-of-flow, one-word sideways inline geometry in a real tile where
//! fixed positive insets resolve against the tile's known padding box.
const std = @import("std");
pub const Rect = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Used = struct { border: Rect, text: Rect, baseline: u32 };
pub const Spec = struct {
    left: u32,
    top: u32,
    padding_left: u32,
    padding_right: u32,
    block: u32,
    word: u32,
    strut: u32,
    baseline: u32,
    /// CSS absolute auto width = shrink-to-fit. A single unbreakable
    /// measured token has equal min-content/max-content inline widths.
    pub fn resolve(self: Spec, tile: Rect) !Used {
        if (self.word == 0 or self.strut == 0 or self.block < self.strut or self.baseline > self.strut or
            (self.block - self.strut) % 2 != 0)
            return error.UnsupportedOrderedBadgeGeometry;
        const w = @as(u64, self.padding_left) + self.word + self.padding_right;
        if (@as(u64, self.left) + w > tile.w or @as(u64, self.top) + self.block > tile.h)
            return error.UnsupportedOrderedBadgeGeometry;
        const x = @as(u64, tile.x) + self.left;
        const y = @as(u64, tile.y) + self.top;
        if (x + w > std.math.maxInt(u32) or y + self.block > std.math.maxInt(u32))
            return error.UnsupportedOrderedBadgeGeometry;
        const line = y + (self.block - self.strut) / 2;
        return .{
            .border = .{ .x = @intCast(x), .y = @intCast(y), .w = @intCast(w), .h = self.block },
            .text = .{ .x = @intCast(x + self.padding_left), .y = @intCast(line), .w = self.word, .h = self.strut },
            .baseline = @intCast(line + self.baseline),
        };
    }
};

test "positioned shrink-to-fit preserves fractional tile origin and centers the true line box" {
    const spec: Spec = .{ .left = 512, .top = 512, .padding_left = 512, .padding_right = 512, .block = 2048, .word = 3520, .strut = 1120, .baseline = 832 };
    const found = try spec.resolve(.{ .x = 1536 + 13, .y = 6400 + 29, .w = 39040, .h = 4000 });
    try std.testing.expectEqual(Rect{ .x = 2061, .y = 6941, .w = 4544, .h = 2048 }, found.border);
    try std.testing.expectEqual(Rect{ .x = 2573, .y = 7405, .w = 3520, .h = 1120 }, found.text);
    try std.testing.expectEqual(@as(u32, 8237), found.baseline);
    try std.testing.expectError(error.UnsupportedOrderedBadgeGeometry, spec.resolve(.{ .x = 0, .y = 0, .w = 5055, .h = 4000 }));
}

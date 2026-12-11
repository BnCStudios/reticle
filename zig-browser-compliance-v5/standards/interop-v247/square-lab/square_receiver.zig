//! Detached typed exact 2:1 opaque background candidate. Does not select CSS
//! sampling, prove placement/clip/paint order, or handle partial coverage.
const std = @import("std");
const q4 = @import("background_q4.zig");
const conic_png = @import("conic_png");

pub const Image = @FieldType(q4.Span, "image");
pub const Rect = q4.DeviceTile;
pub const Proof = struct { tile: Rect, clip: Rect };
const held = error.UnprovedSquareOpaqueTile;
pub const Paint = struct {
    rgb: [][3]u8,
    transport_png: []u8,
    pub fn deinit(self: Paint, a: std.mem.Allocator) void {
        a.free(self.rgb);
        a.free(self.transport_png);
    }
};

pub fn paint(a: std.mem.Allocator, source: Image, proof: Proof) !Paint {
    const t = proof.tile;
    if (t.width == 0 or t.height == 0 or t.width > 128 or t.height > 128 or
        t.width * t.height > 4096 or !std.meta.eql(t, proof.clip) or
        source.width != t.width * 2 or source.height != t.height * 2 or
        @abs(t.x) > 32768 or @abs(t.y) > 32768)
        return held;
    const rgb = try a.alloc([3]u8, t.width * t.height);
    errdefer a.free(rgb);
    for (0..t.height) |y| {
        const span: q4.Span = .{ .image = source, .tile = t, .first_x = t.x, .row_y = t.y + @as(i32, @intCast(y)) };
        for (0..t.width) |x| {
            rgb[y * t.width + x] = try span.sampleInterior(t.x + @as(i32, @intCast(x)));
        }
    }
    return .{ .rgb = rgb, .transport_png = try conic_png.encodeOpaqueTile(a, rgb, t.width, t.height) };
}

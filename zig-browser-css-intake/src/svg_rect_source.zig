//! Detached host-local SVG raster context. The caller must prove the computed
//! SVG topology, presentation, viewport and device mapping; nothing here
//! admits document syntax or substitutes a made-up source for a real node.
const std = @import("std");

pub const Error = error{ UnsupportedSvgSource, OutOfMemory };
pub const Box = struct { x: f64, y: f64, width: f64, height: f64 };
pub const Shape = union(enum) { opaque_white_rect: Box, unsupported };
pub const Filter = enum { none, black_0_1_sigma2_opacity_04, unsupported };
pub const Clip = enum { overflow_hidden_rectangle, unsupported };
pub const Scope = struct {
    // Authored host box mapped to device pixels; all coordinates are CSS px
    // only after the caller has proved a unit axis-preserving device mapping.
    host: Box,
    view_box: Box,
    clip: Clip,
    unit_identity_axes: bool,
    sole_flat_unstroked_group_primitive: bool,
    unmasked: bool,
    shape: Shape,
    filter: Filter,
};
const side = 24;
const pad = 32;
const work_side = side + 2 * pad;
const kernel = [_]u8{ 1, 3, 6, 10, 13, 14, 13, 10, 6, 3, 1 };
fn integral(x: f64) bool {
    return std.math.isFinite(x) and x == @floor(x);
}
const Prepared = struct {
    pixels: []u8,
    fn deinit(self: Prepared, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

fn prepare(a: std.mem.Allocator, s: Scope) Error!Prepared {
    if (!s.unit_identity_axes or !s.sole_flat_unstroked_group_primitive or !s.unmasked or
        s.clip != .overflow_hidden_rectangle or s.filter == .unsupported or
        !integral(s.host.x) or !integral(s.host.y) or
        s.host.width != side or s.host.height != side or
        s.view_box.x != 0 or s.view_box.y != 0 or s.view_box.width != side or s.view_box.height != side)
        return error.UnsupportedSvgSource;
    const r = switch (s.shape) {
        .opaque_white_rect => |r| r,
        .unsupported => return error.UnsupportedSvgSource,
    };
    if (!integral(r.x) or !integral(r.y) or !integral(r.width) or !integral(r.height) or
        r.width <= 0 or r.height <= 0 or r.x < -16 or r.y < -16 or
        r.x + r.width > 40 or r.y + r.height > 40)
        return error.UnsupportedSvgSource;
    const x0: usize = @intFromFloat(r.x + pad);
    const y0: usize = @intFromFloat(r.y + pad);
    const w: usize = @intFromFloat(r.width);
    const h: usize = @intFromFloat(r.height);
    const pixels = try a.alloc(u8, work_side * work_side);
    @memset(pixels, 0);
    // Rasterize the complete shape, including pixels outside the host.
    for (y0..y0 + h) |y| @memset(pixels[y * work_side + x0 ..][0..w], 255);
    return .{ .pixels = pixels };
}

pub const Raster = struct {
    // Premultiplied white source over black shadow. RGB are all white; the
    // channel below is the premultiplied byte. No destination composite.
    premultiplied_white: [side * side]u8,
    alpha: [side * side]u8,
};

pub fn raster(a: std.mem.Allocator, s: Scope) Error!Raster {
    const prepared = try prepare(a, s);
    defer prepared.deinit(a);
    const src = prepared.pixels;
    var x_buffer: ?[]u8 = null;
    defer if (x_buffer) |b| a.free(b);
    if (s.filter == .black_0_1_sigma2_opacity_04) {
        const x = try a.alloc(u8, work_side * work_side);
        x_buffer = x;
        // Shape bounds establish at least 16px of zero padding. Compute the
        // exact vertical tap support for the later host output, not a box
        // that clips the original source.
        for (pad - 6..pad + side + 4) |y| for (pad..pad + side) |i| {
            var sum: u32 = 0;
            for (kernel, 0..) |k, j| sum += @as(u32, k) * src[y * work_side + i + j - 5];
            x[y * work_side + i] = @intCast((sum + 39) / 80);
        };
    }
    var out: Raster = undefined;
    for (0..side) |y| for (0..side) |x| {
        const i = (pad + y) * work_side + pad + x;
        const white = src[i];
        const dest = y * side + x;
        out.premultiplied_white[dest] = white;
        if (white == 255) {
            out.alpha[dest] = 255;
        } else if (x_buffer) |b| {
            var sum: u32 = 0;
            for (kernel, 0..) |k, j| sum += @as(u32, k) * b[i + j * work_side - 6 * work_side];
            out.alpha[dest] = @intCast((((sum + 39) / 80) * 10 + 127) / 255);
        } else {
            out.alpha[dest] = 0;
        }
    };
    return out;
}

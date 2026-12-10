//! Narrow native device tile seam. Paint-tree collection and draw order
//! provenance are renderer obligations, not inferred by this helper.
const std = @import("std");
const intake = @import("intake");
const coverage = intake.SvgPathCoverage;
const svg = intake.SvgSymbols;
const backdrop = @import("backdrop_witness.zig");
const png = @import("conic_png.zig");

pub const Tile = struct {
    rect: backdrop.Rect,
    png_bytes: []const u8,
    rgb: []const [3]u8,
    pub fn deinit(self: Tile, a: std.mem.Allocator) void {
        a.free(self.png_bytes);
        a.free(self.rgb);
    }
};

pub const Picture = struct {
    viewport: svg.Band,
    viewbox: svg.Band,
    first: []const svg.PathSegment,
    fill_rule: svg.Rule,
    /// Bounds of all independently proven unfiltered/stroke-free later SVG
    /// paint in the same picture, in local source units. Unknown is refused.
    remaining_ink: ?[]const coverage.Hull,
    /// Typed color already converted but not quantized to device sRGB.
    source_srgb: [3]f64,
};

pub const Scene = struct {
    view_width: u32,
    view_height: u32,
    initial_canvas: ?backdrop.RGB,
    prior: []const backdrop.Draw,
    /// Only the caller may assert this, from the verified one-shot paint
    /// order, correct clip and no isolation/mixing/transform effects.
    exact_order_clip_and_root: bool,
};

fn proveRect(pic: Picture, scene: Scene, fit: svg.Band, hull: coverage.Hull) !backdrop.Rect {
    if (!scene.exact_order_clip_and_root or scene.view_width == 0 or scene.view_height == 0 or
        scene.view_width > 4096 or scene.view_height > 4096 or
        !std.math.isFinite(pic.viewport.x) or !std.math.isFinite(pic.viewport.y) or
        pic.viewport.x < 0 or pic.viewport.y < 0 or
        pic.viewport.x + pic.viewport.width > @as(f64, @floatFromInt(scene.view_width)) or
        pic.viewport.y + pic.viewport.height > @as(f64, @floatFromInt(scene.view_height)))
        return error.UnprovedNativeTileOwnership;
    const x = pic.viewport.x + fit.x;
    const y = pic.viewport.y + fit.y;
    const l = x + hull.left * fit.width;
    const t = y + hull.top * fit.width;
    const r = x + hull.right * fit.width;
    const b = y + hull.bottom * fit.width;
    if (!(l < r and t < b and l >= pic.viewport.x and t >= pic.viewport.y and
        r <= pic.viewport.x + pic.viewport.width and b <= pic.viewport.y + pic.viewport.height))
        return error.UnprovedNativeTileClip;
    const ix = @floor(l);
    const iy = @floor(t);
    const ir = @ceil(r);
    const ib = @ceil(b);
    for (pic.remaining_ink orelse return error.UnprovedNativeTileNeighbors) |other| {
        if (!(std.math.isFinite(other.left) and std.math.isFinite(other.top) and
            std.math.isFinite(other.right) and std.math.isFinite(other.bottom) and
            other.left <= other.right and other.top <= other.bottom)) return error.UnprovedNativeTileNeighbors;
        // Outward one-device-pixel fringe on the unrelated paint.
        if (x + other.left * fit.width - 1 >= ir or x + other.right * fit.width + 1 <= ix or
            y + other.top * fit.width - 1 >= ib or y + other.bottom * fit.width + 1 <= iy) continue;
        return error.UnprovedNativeTileNeighbors;
    }
    return .{ .left = @intFromFloat(ix), .top = @intFromFloat(iy), .right = @intFromFloat(ir), .bottom = @intFromFloat(ib) };
}

/// Prove source geometry, neighboring ink separation, and prior backing
/// before allocation. Build an owned finished raster only once all semantic
/// preconditions are established; never write partial output on failure.
pub fn build(a: std.mem.Allocator, pic: Picture, scene: Scene) !Tile {
    const basis: svg.Picture = .{ .view_box = pic.viewbox };
    if (!std.math.isFinite(pic.viewbox.x) or !std.math.isFinite(pic.viewbox.y) or
        !std.math.isFinite(pic.viewbox.width) or !std.math.isFinite(pic.viewbox.height) or
        pic.viewbox.width < 1.0 / 1024.0 or pic.viewbox.height < 1.0 / 1024.0)
        return error.UnprovedNativeTileClip;
    const fit = try basis.fit(pic.viewport.width, pic.viewport.height);
    const hull = try coverage.visualHull(pic.first);
    const rect = try proveRect(pic, scene, fit, hull);
    const w: u32 = @intCast(rect.right - rect.left);
    const h: u32 = @intCast(rect.bottom - rect.top);
    if (w > 128 or h > 128 or w * h > 4096) return error.NativeTileRasterLimit;
    const same = backdrop.uniformOpaque(.{ .domain = rect, .initial_canvas = scene.initial_canvas, .prior = scene.prior, .exact_order_and_root = scene.exact_order_clip_and_root }) orelse return error.UnprovedNativeTileBackdrop;
    const mask = try a.alloc(u16, w * h);
    defer a.free(mask);
    try coverage.rasterize(pic.first, .{ .x = pic.viewport.x + fit.x, .y = pic.viewport.y + fit.y, .scale = fit.width, .sx = rect.left, .sy = rect.top, .width = w, .height = h }, pic.fill_rule, mask);
    const rgb = try a.alloc([3]u8, w * h);
    errdefer a.free(rgb);
    @memset(rgb, same);
    try coverage.compositeOpaque(pic.source_srgb, mask, rgb);
    return .{ .rect = rect, .png_bytes = try png.encodeOpaqueTile(a, rgb, w, h), .rgb = rgb };
}

test "native tile backing is proven in the actual order, never magic white" {
    var typed: [16]svg.PathSegment = undefined;
    const path = try svg.decodePath("M2.5 2.5H4V4H2.5z", &typed);
    var pic: Picture = .{ .viewport = .{ .x = 10, .y = 5, .width = 20, .height = 15 }, .viewbox = .{ .x = 0, .y = 0, .width = 20, .height = 15 }, .first = path, .fill_rule = .nonzero, .remaining_ink = &.{.{ .left = 12, .top = 0, .right = 17, .bottom = 10 }}, .source_srgb = .{ -0.13131879148683365, 0.7364118594919185, 1.0042939221782003 } };
    const wide: backdrop.Rect = .{ .left = 0, .top = 0, .right = 80, .bottom = 40 };
    const a = std.testing.allocator;
    var scene: Scene = .{ .view_width = 80, .view_height = 40, .initial_canvas = null, .prior = &.{}, .exact_order_clip_and_root = true };
    try std.testing.expectError(error.UnprovedNativeTileBackdrop, build(a, pic, scene));
    // Unknown paint before a fresh opaque cover is immaterial.
    scene.prior = &.{ .{ .unproved = null }, .{ .opaque_integer_rect = .{ .bounds = wide, .ink = .{ 13, 128, 232 } } } };
    const tile = try build(a, pic, scene);
    defer tile.deinit(a);
    try std.testing.expectEqualDeep(backdrop.Rect{ .left = 12, .top = 7, .right = 14, .bottom = 9 }, tile.rect);
    try std.testing.expectEqualDeep([3]u8{ 10, 143, 238 }, tile.rgb[0]);
    try std.testing.expectEqualDeep([3]u8{ 0, 188, 255 }, tile.rgb[3]);
    scene.prior = &.{ .{ .opaque_integer_rect = .{ .bounds = wide, .ink = .{ 13, 128, 232 } } }, .{ .unproved = wide } };
    try std.testing.expectError(error.UnprovedNativeTileBackdrop, build(a, pic, scene));
    pic.remaining_ink = &.{.{ .left = 1, .top = 1, .right = 4, .bottom = 5 }};
    try std.testing.expectError(error.UnprovedNativeTileNeighbors, build(a, pic, scene));
}

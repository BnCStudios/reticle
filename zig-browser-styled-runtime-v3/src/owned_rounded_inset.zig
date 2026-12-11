//! Paint-only bounded rounded inset witness. No hit rectangles, layout or
//! generic shadow projection. Keep the negative hole and outer clip separate.
const std = @import("std");
pub const Error = error{UnprovedRoundedInset};
pub const Px64 = struct { x: u32, y: u32, width: u32, height: u32 };
pub const PixelBox = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Color = struct { r: u8, g: u8, b: u8, a: u8 };
pub const Coverage = struct {
    outer: PixelBox,
    hole: PixelBox,
    /// Twice the radii, preserving ordinary half-pixel CSS pill radii.
    outer_radius_x2: u32,
    hole_radius_x2: u32,
    ink: Color,
};
fn edge(p: u32) u32 {
    return (p + 32) / 64;
}
fn contains(clip: Px64, r: Px64) bool {
    return r.x >= clip.x and r.y >= clip.y and
        @as(u64, r.x) + r.width <= @as(u64, clip.x) + clip.width and
        @as(u64, r.y) + r.height <= @as(u64, clip.y) + clip.height;
}
pub const Pill = struct { contour: PixelBox, radius_x2: u32, ink: Color };

pub fn provePill(rect: Px64, clip: Px64, radius_css_px: u32, ink: Color) Error!Pill {
    if (ink.a != 255 or rect.width == 0 or rect.height == 0 or rect.x > 8192 * 64 or rect.y > 8192 * 64 or
        rect.width > 2048 * 64 or rect.height > 256 * 64 or !contains(clip, rect))
        return error.UnprovedRoundedInset;
    const l = edge(rect.x);
    const t = edge(rect.y);
    const w = edge(rect.x + rect.width) - l;
    const h = edge(rect.y + rect.height) - t;
    if (w < h or h < 3 or @as(u64, radius_css_px) * 2 < h or
        !contains(clip, .{ .x = l * 64, .y = t * 64, .width = w * 64, .height = h * 64 }))
        return error.UnprovedRoundedInset;
    return .{ .contour = .{ .x = l, .y = t, .w = w, .h = h }, .radius_x2 = h, .ink = ink };
}
pub fn prove(rect: Px64, clip: Px64, radius_css_px: u32, ink: Color, offset_x: i32, offset_y: i32, blur: u32, spread: u32) Error!Coverage {
    if (offset_x != 0 or offset_y != 0 or blur != 0 or spread != 1)
        return error.UnprovedRoundedInset;
    const pill = try provePill(rect, clip, radius_css_px, ink);
    const e = pill.contour;
    return .{
        .outer = e,
        .hole = .{ .x = e.x + 1, .y = e.y + 1, .w = e.w - 2, .h = e.h - 2 },
        .outer_radius_x2 = pill.radius_x2,
        .hole_radius_x2 = pill.radius_x2 - 2,
        .ink = ink,
    };
}
pub fn writePill(w: *std.Io.Writer, p: Pill) !void {
    const e = p.contour;
    try w.print("<rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" rx=\"{d:.1}\" fill=\"#{x:0>2}{x:0>2}{x:0>2}\"/>", .{
        e.x, e.y, e.w, e.h, @as(f64, @floatFromInt(p.radius_x2)) / 2, p.ink.r, p.ink.g, p.ink.b,
    });
}
fn capsule(w: *std.Io.Writer, b: PixelBox, r2: u32) !void {
    const r: f64 = @as(f64, @floatFromInt(r2)) / 2;
    const left = @as(f64, @floatFromInt(b.x)) + r;
    const right = @as(f64, @floatFromInt(b.x + b.w)) - r;
    try w.print("M{d:.1},{d} H{d:.1} A{d:.1},{d:.1} 0 0 1 {d:.1},{d} H{d:.1} A{d:.1},{d:.1} 0 0 1 {d:.1},{d} Z", .{
        left, b.y, right, r, r, right, b.y + b.h, left, r, r, left, b.y,
    });
}
/// Independent stock probe SVG syntax. Must not enable this backend in
/// production until all-channel causal raster comparison passes.
pub fn writeProbeSvg(w: *std.Io.Writer, c: Coverage, unique: u32, viewport_width: u32, viewport_height: u32) !void {
    const e = c.outer;
    try w.print("<defs><clipPath id=\"ri{d}\" clipPathUnits=\"userSpaceOnUse\"><rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" rx=\"{d:.1}\"/></clipPath></defs><path clip-path=\"url(#ri{d})\" fill=\"#{x:0>2}{x:0>2}{x:0>2}\" fill-rule=\"evenodd\" d=\"M0,0 H{d} V{d} H0 Z", .{
        unique, e.x, e.y, e.w, e.h, @as(f64, @floatFromInt(c.outer_radius_x2)) / 2, unique, c.ink.r, c.ink.g, c.ink.b, viewport_width, viewport_height,
    });
    try capsule(w, c.hole, c.hole_radius_x2);
    try w.writeAll("\"/>");
}
test "rounded inset is a clipped negative mask, not an ordinary evenodd ring" {
    const rect: Px64 = .{ .x = 40645, .y = 27667, .width = 10670, .height = 3032 };
    const clip: Px64 = .{ .x = 0, .y = 0, .width = 81920, .height = 51200 };
    const ink: Color = .{ .r = 188, .g = 193, .b = 205, .a = 255 };
    const c = try prove(rect, clip, 9999, ink, 0, 0, 0, 1);
    try std.testing.expectEqual(PixelBox{ .x = 635, .y = 432, .w = 167, .h = 48 }, c.outer);
    try std.testing.expectEqual(PixelBox{ .x = 636, .y = 433, .w = 165, .h = 46 }, c.hole);
    var buf: [1024]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buf);
    try writeProbeSvg(&out, c, 17, 1280, 800);
    const s = out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, s, "clip-path=\"url(#ri17)\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, s, " H1280 V800 H0 ZM") != null);
    try std.testing.expectError(error.UnprovedRoundedInset, prove(rect, clip, 20, ink, 0, 0, 0, 1));
    try std.testing.expectError(error.UnprovedRoundedInset, prove(rect, clip, 9999, ink, 1, 0, 0, 1));
    try std.testing.expectError(error.UnprovedRoundedInset, prove(rect, clip, 9999, ink, 0, 0, 1, 1));
    try std.testing.expectError(error.UnprovedRoundedInset, prove(rect, clip, 9999, ink, 0, 0, 0, 2));
    var tiny = clip;
    tiny.height = 30700;
    try std.testing.expectError(error.UnprovedRoundedInset, prove(rect, tiny, 9999, ink, 0, 0, 0, 1));
}

pub const Placement = struct {
    source: u32,
    parent_source: u32,
    owner_slot: usize,
    parent_slot: usize,
    rank: i64,
};
pub const Observed = struct {
    placement: Placement,
    parent_rank: i64,
    promoted: bool,
    actionable: bool,
    links_enabled: bool,
    scroll: u32,
    owner: Px64,
    visible: Px64,
};
pub fn verifyPlacement(approved: Placement, actual: Observed) Error!void {
    if (approved.source == 0 or approved.parent_source == 0 or approved.source <= approved.parent_source or
        approved.owner_slot <= approved.parent_slot or !std.meta.eql(approved, actual.placement) or
        actual.parent_rank != approved.rank or actual.promoted or actual.actionable or actual.links_enabled or
        actual.scroll != 0 or !std.meta.eql(actual.owner, actual.visible))
        return error.UnprovedRoundedInset;
}
test "same inset source slot and rank refuse parent, promotion, links, actions and effective clipping" {
    const exact: Placement = .{ .source = 200, .parent_source = 198, .owner_slot = 22, .parent_slot = 20, .rank = 0 };
    const box: Px64 = .{ .x = 40645, .y = 27667, .width = 10670, .height = 3032 };
    const ok: Observed = .{ .placement = exact, .parent_rank = 0, .promoted = false, .actionable = false, .links_enabled = false, .scroll = 0, .owner = box, .visible = box };
    try verifyPlacement(exact, ok);
    var bad = ok;
    bad.placement.parent_source = 197;
    try std.testing.expectError(error.UnprovedRoundedInset, verifyPlacement(exact, bad));
    bad = ok;
    bad.placement.rank = 1;
    try std.testing.expectError(error.UnprovedRoundedInset, verifyPlacement(exact, bad));
    bad = ok;
    bad.promoted = true;
    try std.testing.expectError(error.UnprovedRoundedInset, verifyPlacement(exact, bad));
    bad = ok;
    bad.actionable = true;
    try std.testing.expectError(error.UnprovedRoundedInset, verifyPlacement(exact, bad));
    bad = ok;
    bad.links_enabled = true;
    try std.testing.expectError(error.UnprovedRoundedInset, verifyPlacement(exact, bad));
    bad = ok;
    bad.visible.height -= 1;
    try std.testing.expectError(error.UnprovedRoundedInset, verifyPlacement(exact, bad));
}

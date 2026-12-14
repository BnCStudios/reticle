//! Ordinary owned search form: read the *same*, still-live ordered production
//! paint tape as the existing SVG exporter, never serialize or replay SVG.
const std = @import("std");
const instance = @import("burin").instance;
const font = @import("trusted_text");
const intake = @import("intake");
const masks = @import("native_glyph_mask.zig");
const pixels = @import("owned_form_native_bgra.zig");

const held = error.UnsupportedOwnedBurinMaterial;
const max_glyph_pixels = 4096;
const max_glyph_side = 128;

pub const Evidence = struct {
    frame: pixels.Frame,
    tape_instances: u32,
    tape_events: u32,
    empty_or_offscreen_glyphs: u32,
};

const Work = struct {
    words: []font.Segment,
    paths: []intake.SvgSymbols.PathSegment,
    commands: std.ArrayList(pixels.Draw) = .empty,
    ignored_glyphs: u32 = 0,
};

fn chroma(c: [4]f32) !pixels.Rgb {
    if (c[3] != 1) return held;
    var rgb: pixels.Rgb = undefined;
    for (&rgb, c[0..3]) |*out, scalar| {
        if (!std.math.isFinite(scalar) or scalar < 0 or scalar > 1) return held;
        out.* = @intFromFloat(@round(scalar * 255));
    }
    return rgb;
}

fn integer(v: f32) !i32 {
    if (!std.math.isFinite(v) or v != @trunc(v) or v < -1024 or v > 2048) return held;
    return @intFromFloat(v);
}

fn instanceRect(r: instance.Instance) !pixels.Draw {
    if (r.kind != @backingInt(instance.Kind.rect) or r.flags != 0 or r.border_width != 0 or
        r.shadow_blur != 0 or r.shadow_rgba[3] != 0 or !std.meta.eql(r.radii, [4]f32{ 0, 0, 0, 0 }))
        return held;
    const x, const y, const w, const h = r.rect;
    if (w <= 0 or h <= 0 or w > 1024 or h > 1024) return held;
    return .{ .rect = .{
        .bounds = .{ .x = try integer(x), .y = try integer(y), .w = @intCast(try integer(w)), .h = @intCast(try integer(h)) },
        .rgb = try chroma(r.fill_rgba),
    } };
}

fn borderRect(poly: anytype) !pixels.Draw {
    const p = poly.points;
    for (p) |xy| {
        if (@mod(xy.x, 64) != 0 or @mod(xy.y, 64) != 0 or xy.x < -1024 * 64 or
            xy.y < -1024 * 64 or xy.x > 2048 * 64 or xy.y > 2048 * 64) return held;
    }
    const sl = @min(p[0].x, p[1].x, p[2].x, p[3].x);
    const st = @min(p[0].y, p[1].y, p[2].y, p[3].y);
    const sr = @max(p[0].x, p[1].x, p[2].x, p[3].x);
    const sb = @max(p[0].y, p[1].y, p[2].y, p[3].y);
    if (sl == sr or st == sb) return held;
    var visited: u4 = 0;
    for (p, 0..) |xy, i| {
        if ((xy.x != sl and xy.x != sr) or (xy.y != st and xy.y != sb)) return held;
        const next = p[(i + 1) % 4];
        if ((xy.x == next.x) == (xy.y == next.y)) return held;
        const id: u2 = @as(u2, @intFromBool(xy.x == sr)) + @as(u2, @intFromBool(xy.y == sb)) * 2;
        const bit = @as(u4, 1) << id;
        if (visited & bit != 0) return held;
        visited |= bit;
    }
    if (visited != 15) return held;
    return .{ .rect = .{
        .bounds = .{ .x = @intCast(@divExact(sl, 64)), .y = @intCast(@divExact(st, 64)), .w = @intCast(@divExact(sr - sl, 64)), .h = @intCast(@divExact(sb - st, 64)) },
        .rgb = try chroma(poly.color),
    } };
}

fn glyph(a: std.mem.Allocator, work: *Work, g: anytype, fonts: *const font.FontSet, w: u32, h: u32) !void {
    const rgb = try chroma(g.color);
    const face = fonts.faceAt(g.face_id) orelse return held;
    if (face.metrics.units_per_em == 0 or !std.math.isFinite(g.font_px) or g.font_px < 1 or g.font_px > 128)
        return held;
    const id = g.glyph_id orelse try face.glyph(g.byte);
    const segments = try face.outlines.glyphSegments(id, work.words);
    if (segments.len == 0) {
        work.ignored_glyphs += 1;
        return;
    }
    const commands = try masks.plateCommands(segments, work.paths);
    const hull = try intake.SvgPathCoverage.visualHull(commands);
    const k = g.font_px / (@as(f64, @floatFromInt(face.metrics.units_per_em)) * 2);
    const px = @as(f64, @floatFromInt(g.x_64)) / 64 + @as(f64, @floatFromInt(g.x_sub64)) / 65536;
    const py = @as(f64, @floatFromInt(g.y_64)) / 64;
    const left = @max(0, @floor(px + hull.left * k) - 1);
    const top = @max(0, @floor(py + hull.top * k) - 1);
    const right = @min(@as(f64, @floatFromInt(w)), @ceil(px + hull.right * k) + 1);
    const bottom = @min(@as(f64, @floatFromInt(h)), @ceil(py + hull.bottom * k) + 1);
    if (!std.math.isFinite(left) or !std.math.isFinite(top) or !std.math.isFinite(right) or !std.math.isFinite(bottom))
        return held;
    if (right <= left or bottom <= top) {
        work.ignored_glyphs += 1;
        return;
    }
    if (right - left > max_glyph_side or bottom - top > max_glyph_side) return held;
    const bound: pixels.Bounds = .{ .x = @intFromFloat(left), .y = @intFromFloat(top), .w = @intFromFloat(right - left), .h = @intFromFloat(bottom - top) };
    const cells = @as(usize, bound.w) * bound.h;
    if (cells > max_glyph_pixels) return held;
    const coverage = try a.alloc(u16, cells);
    try masks.samplePlate(commands, .{
        .x_64 = g.x_64,
        .x_sub64 = g.x_sub64,
        .y_64 = g.y_64,
        .px = g.font_px,
        .units_per_em = face.metrics.units_per_em,
    }, bound.x, bound.y, bound.w, bound.h, coverage);
    try work.commands.append(a, .{ .glyph = .{ .bounds = bound, .rgb = rgb, .coverage = coverage } });
}

/// draw_events uses the private painter's event type; checked arm-by-arm,
/// borrowed in the original order while the one certified frame is alive.
pub fn stage(a: std.mem.Allocator, revision: pixels.Revision, w: u32, h: u32, canvas: [4]f32, rects: []const instance.Instance, draw_events: anytype, fonts: *const font.FontSet) !Evidence {
    const count = std.math.add(usize, rects.len, draw_events.len) catch return held;
    if (w != 420 or h != 260 or count == 0 or count > pixels.max_commands) return held;
    var private = std.heap.ArenaAllocator.init(a);
    defer private.deinit();
    const gpa = private.allocator();
    var work: Work = .{ .words = try gpa.alloc(font.Segment, 4096), .paths = try gpa.alloc(intake.SvgSymbols.PathSegment, masks.limit) };
    var event: usize = 0;
    for (0..rects.len + 1) |i| {
        if (event < draw_events.len and draw_events[event].before_rect < i) return held;
        while (event < draw_events.len and draw_events[event].before_rect == i) : (event += 1) {
            switch (draw_events[event].material) {
                .glyph => |g| try glyph(gpa, &work, g, fonts, w, h),
                .border => |border| try work.commands.append(gpa, try borderRect(border)),
                else => return held,
            }
        }
        if (i < rects.len) try work.commands.append(gpa, try instanceRect(rects[i]));
    }
    if (event != draw_events.len or work.commands.items.len + work.ignored_glyphs != count)
        return held;
    return .{
        .frame = try pixels.raster(a, revision, w, h, try chroma(canvas), work.commands.items, work.commands.items.len),
        .tape_instances = @intCast(rects.len),
        .tape_events = @intCast(draw_events.len),
        .empty_or_offscreen_glyphs = work.ignored_glyphs,
    };
}

test "only four ordered axial points can stand for an opaque border band" {
    const P = struct { x: i64, y: i64 };
    const B = struct { points: [4]P, color: [4]f32 };
    var band: B = .{ .points = .{ .{ .x = 0, .y = 64 }, .{ .x = 640, .y = 64 }, .{ .x = 640, .y = 192 }, .{ .x = 0, .y = 192 } }, .color = .{ 0.25, 0.5, 0.75, 1 } };
    const ok = (try borderRect(band)).rect;
    try std.testing.expectEqual(pixels.Bounds{ .x = 0, .y = 1, .w = 10, .h = 2 }, ok.bounds);
    band.points[2].x = 576;
    try std.testing.expectError(held, borderRect(band));
}

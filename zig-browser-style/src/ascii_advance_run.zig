//! Downloaded static TrueType font advances on the pinned stock Linux path.
//! This module requires already-proven ASCII glyph identity and PairPos.
const std = @import("std");
pub const limit = 256;
pub const Step = struct { hmtx_advance: u16, gpos_delta: i32 };
pub const Slot = struct { layout_advance_64: u32, draw_pen_65536: u32, caret_after_64: u32 };
pub const Error = error{UnsupportedAsciiAdvanceRun};
fn nearest(value: i64, divisor: i64) i64 {
    const rounded = @divTrunc(2 * @as(i64, @intCast(@abs(value))) + divisor, 2 * divisor);
    return if (value < 0) -rounded else rounded;
}
/// Pinned local Noto on Linux uses FreeType's linear 16.16 widths,
/// distinct from the downloaded face's whole-device-pixel metric route.
pub fn positionLocalNoto(steps: []const Step, units: u16, font_px: u16, out: []Slot) Error!u32 {
    return positionLocalTracked(steps, units, font_px, 0, out);
}

/// Stock local FreeType metrics use linear glyph advances. Tracking belongs
/// to the shaped cluster, not to a rounded whole-device-pixel glyph.
pub fn positionLocalTracked(steps: []const Step, units: u16, font_px: u16, spacing: f64, out: []Slot) Error!u32 {
    @setFloatMode(.strict);
    if (!std.math.isFinite(spacing) or @abs(spacing) > 16) return error.UnsupportedAsciiAdvanceRun;
    const tracking: f32 = @floatCast(spacing);
    if (steps.len == 0 or steps.len > limit or steps.len != out.len or units < 16 or units > 16384 or font_px == 0 or font_px > 256)
        return error.UnsupportedAsciiAdvanceRun;
    const px: i64 = font_px;
    const scale = nearest(px * 64 * 65536, units);
    var staged: [limit]Slot = undefined;
    var total: f32 = 0;
    var previous: u32 = 0;
    for (steps, 0..) |step, i| {
        const glyph = nearest(@as(i64, step.hmtx_advance) * scale, 64);
        const gpos = nearest(@as(i64, step.gpos_delta) * px * 65536, units);
        const advance = glyph + gpos;
        if (advance <= 0 or advance > 4096 * 65536) return error.UnsupportedAsciiAdvanceRun;
        const pen: u32 = @intFromFloat(total * 65536);
        const positioned = @as(f32, @floatFromInt(advance)) / 65536 + tracking;
        if (positioned <= 0) return error.UnsupportedAsciiAdvanceRun;
        total += positioned;
        if (!std.math.isFinite(total) or total > 16384) return error.UnsupportedAsciiAdvanceRun;
        const caret: u32 = @intFromFloat(@floor(total * 64));
        const end: u32 = if (i + 1 == steps.len) @intFromFloat(@ceil(total * 64)) else caret;
        if (end <= previous) return error.UnsupportedAsciiAdvanceRun;
        staged[i] = .{ .layout_advance_64 = end - previous, .draw_pen_65536 = pen, .caret_after_64 = caret };
        previous = end;
    }
    @memcpy(out, staged[0..steps.len]);
    return previous;
}

pub fn positionDownloaded(steps: []const Step, units: u16, font_px: u16, out: []Slot) Error!u32 {
    return positionTracked(steps, units, font_px, 0, out);
}

/// The whole-pixel glyph advances are independent from the author's signed
/// tracking. Keep separate CSS px64 caret endpoints and 16.16 drawing pens.
/// Fractional decimal terminal positions near a px64 boundary are not exact
/// (native and stock Chromium can disagree by one outward unit); refuse.
pub fn positionTracked(steps: []const Step, units: u16, font_px: u16, tracking_px: f64, out: []Slot) Error!u32 {
    if (!std.math.isFinite(tracking_px) or @abs(tracking_px) > 16) return error.UnsupportedAsciiAdvanceRun;
    if (steps.len == 0 or steps.len > limit or steps.len != out.len or units < 16 or units > 16384 or font_px == 0 or font_px > 256)
        return error.UnsupportedAsciiAdvanceRun;
    const px: i64 = font_px;
    var unspaced: i64 = 0;
    var pen: f32 = 0;
    var previous: u32 = 0;
    const tracking: f32 = @floatCast(tracking_px);
    var staged: [limit]Slot = undefined;
    for (steps, 0..) |step, i| {
        const advance_64 = nearest(@as(i64, step.hmtx_advance) * px * 64, units);
        const device = nearest(advance_64, 64) + nearest(@as(i64, step.gpos_delta) * px, units);
        if (device <= 0 or device > 4096 or @as(f32, @floatFromInt(device)) + tracking <= 0)
            return error.UnsupportedAsciiAdvanceRun;
        unspaced += device;
        const n = i + 1;
        const after = @as(f32, @floatFromInt(unspaced)) + @as(f32, @floatFromInt(n)) * tracking;
        if (after <= pen or after > 16384) return error.UnsupportedAsciiAdvanceRun;
        const caret: u32 = @intFromFloat(@floor(after * 64));
        const terminal = n == steps.len;
        if (terminal and tracking_px * 64 != @trunc(tracking_px * 64)) {
            const whole: f64 = @floatFromInt(unspaced);
            const shift = @as(f64, @floatFromInt(n)) * tracking_px;
            const ideal = (whole + shift) * 64;
            // Eight f32 rounding units is a conservative margin for the
            // separately rounded scale, product, sum, and compositor edge.
            const uncertainty = (whole + @abs(shift)) * 64 * 0x1p-20;
            if (@abs(ideal - @round(ideal)) <= uncertainty) return error.UnsupportedAsciiAdvanceRun;
        }
        const end: u32 = if (terminal) @intFromFloat(@ceil(after * 64)) else caret;
        if (end <= previous) return error.UnsupportedAsciiAdvanceRun;
        staged[i] = .{
            .layout_advance_64 = end - previous,
            .draw_pen_65536 = @intFromFloat(pen * 65536),
            .caret_after_64 = caret,
        };
        previous = end;
        pen = after;
    }
    @memcpy(out, staged[0..steps.len]);
    return previous;
}
test "round hmtx through the device grid separately from signed GPOS" {
    var out: [2]Slot = undefined;
    try std.testing.expectEqual(@as(u32, 23 * 64), try positionDownloaded(&.{
        .{ .hmtx_advance = 967, .gpos_delta = -33 },
        .{ .hmtx_advance = 591, .gpos_delta = 0 },
    }, 1000, 16, &out));
    try std.testing.expectEqual(@as(u32, 14 * 65536), out[1].draw_pen_65536);
    try std.testing.expectEqual(@as(u32, 10 * 64), try positionDownloaded(&.{.{ .hmtx_advance = 863, .gpos_delta = 0 }}, 1000, 11, out[0..1]));
    const before = out;
    try std.testing.expectError(error.UnsupportedAsciiAdvanceRun, positionDownloaded(&.{.{ .hmtx_advance = 40, .gpos_delta = -500 }}, 1000, 16, out[0..1]));
    try std.testing.expectEqualDeep(before, out);
}

test "decimal cluster endpoints with ambiguous outward width do not publish" {
    const steps: [5]Step = @splat(.{ .hmtx_advance = 500, .gpos_delta = 0 });
    var out: [5]Slot = @splat(.{ .layout_advance_64 = 3, .draw_pen_65536 = 4, .caret_after_64 = 5 });
    const old = out;
    try std.testing.expectError(error.UnsupportedAsciiAdvanceRun, positionTracked(&steps, 1000, 16, -0.8, &out));
    try std.testing.expectEqualDeep(old, out);
    try std.testing.expectEqual(@as(u32, 1831), try positionTracked(steps[0..4], 1000, 16, -0.85, out[0..4]));
    try std.testing.expectEqual(@as(u32, 457), out[0].caret_after_64);
}

test "linear local advances keep signed tracking independent of integer glyph-device rounding" {
    // 5.5px + a -0.5px pair adjustment; 5.5px.  -0.25 tracking
    // leaves a 4.75px pen for the second glyph and a final 10px width.
    const steps = [_]Step{ .{ .hmtx_advance = 550, .gpos_delta = -50 }, .{ .hmtx_advance = 550, .gpos_delta = 0 } };
    var result: [2]Slot = undefined;
    try std.testing.expectEqual(@as(u32, 640), try positionLocalTracked(&steps, 1000, 10, -0.25, &result));
    try std.testing.expectEqual(@as(u32, 304), result[0].caret_after_64);
    try std.testing.expectEqual(@as(u32, 311296), result[1].draw_pen_65536);
    try std.testing.expectEqual(@as(u32, 336), result[1].layout_advance_64);
    _ = try positionLocalNoto(&steps, 1000, 10, &result);
    const unspaced = result;
    _ = try positionLocalTracked(&steps, 1000, 10, 0, &result);
    try std.testing.expectEqualDeep(unspaced, result);
}

test "invalid local spacing and a collapsed final cluster leave output intact" {
    const steps = [_]Step{ .{ .hmtx_advance = 640, .gpos_delta = 0 }, .{ .hmtx_advance = 64, .gpos_delta = 0 } };
    var result: [2]Slot = @splat(.{ .caret_after_64 = 17, .draw_pen_65536 = 12, .layout_advance_64 = 7 });
    const old = result;
    for ([_]f64{ std.math.nan(f64), std.math.inf(f64), -17, -1 }) |spacing| {
        try std.testing.expectError(error.UnsupportedAsciiAdvanceRun, positionLocalTracked(&steps, 1024, 16, spacing, &result));
        try std.testing.expectEqualDeep(old, result);
    }
}

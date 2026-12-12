//! Isolated geometry probe for a bounded uniform circular exterior
//! box shadow. This is not a paint conformance or production admission gate.
const std = @import("std");

pub const Error = error{ InvalidContour, CollapsedCaster, UnprovedRadiusSpread, UnprovedExclusion };
pub const Contour = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    radius: i32,

    fn valid(self: Contour) bool {
        return self.x >= -8192 and self.x <= 8192 and self.y >= -8192 and self.y <= 8192 and
            self.width > 0 and self.width <= 2048 and self.height > 0 and self.height <= 2048 and
            self.radius >= 0 and self.radius * @as(i64, 2) <= @min(self.width, self.height);
    }
};

/// Bounds are the actual already-snapped used border contour. The caller
/// may not simply truncate fractional layout or use a content box here.
pub fn casterFor(original: Contour, spread: i32, x: i32, y: i32) Error!Contour {
    if (!original.valid() or @abs(spread) > 64 or @abs(x) > 64 or @abs(y) > 64) return error.InvalidContour;
    const w = original.width + spread * 2;
    const h = original.height + spread * 2;
    if (w <= 0 or h <= 0) return error.CollapsedCaster;
    // This cone has simple radii: a genuinely square corner stays square;
    // an existing radius at least as large as the positive spread extends
    // by that spread; negative spread shrinks the original used radius.
    if (spread > 0 and original.radius != 0 and original.radius < spread) return error.UnprovedRadiusSpread;
    const radius = if (original.radius == 0) 0 else @max(0, original.radius + spread);
    const cast: Contour = .{ .x = original.x + x - spread, .y = original.y + y - spread, .width = w, .height = h, .radius = radius };
    if (!cast.valid()) return error.InvalidContour;
    return cast;
}

pub const Plan = struct { caster: Contour, exclude: Contour };
pub const Exclusion = enum { full_border, diagnostic_inset_one };

/// For the positive-spread zero-offset case only. A translated or shrinking
/// caster is not necessarily a superset of this hole. Falling through to an
/// even-odd SVG ring then could add ink that the caster never owns.
pub fn zeroBlurPlan(original: Contour, spread: i32, offset_x: i32, offset_y: i32, exclusion: Exclusion) Error!Plan {
    const caster = try casterFor(original, spread, offset_x, offset_y);
    if (offset_x != 0 or offset_y != 0 or spread <= 0) return error.UnprovedExclusion;
    const exclude = switch (exclusion) {
        .full_border => original,
        // Compare the pinned opaque seam treatment independently; this is
        // a diagnostic switch, not a claim that CSS always uses this hole.
        .diagnostic_inset_one => try casterFor(original, -1, 0, 0),
    };
    return .{ .caster = caster, .exclude = exclude };
}

test "signed geometry derives distinct source, spread caster and seam hole" {
    const r: Contour = .{ .x = 40, .y = 64, .width = 610, .height = 363, .radius = 16 };
    const pos = try zeroBlurPlan(r, 1, 0, 0, .full_border);
    try std.testing.expectEqual(Contour{ .x = 39, .y = 63, .width = 612, .height = 365, .radius = 17 }, pos.caster);
    try std.testing.expectEqual(r, pos.exclude);
    const seam = try zeroBlurPlan(r, 1, 0, 0, .diagnostic_inset_one);
    try std.testing.expectEqual(Contour{ .x = 41, .y = 65, .width = 608, .height = 361, .radius = 15 }, seam.exclude);
    try std.testing.expectEqual(Contour{ .x = 56, .y = 96, .width = 578, .height = 331, .radius = 0 }, try casterFor(r, -16, 0, 16));
}
test "collapsed, nonlinear, disjoint or crossing contour hypotheses stay refused" {
    const r: Contour = .{ .x = 10, .y = 30, .width = 48, .height = 20, .radius = 4 };
    try std.testing.expectError(error.CollapsedCaster, casterFor(r, -10, 0, 0));
    try std.testing.expectError(error.UnprovedRadiusSpread, casterFor(r, 5, 0, 0));
    try std.testing.expectError(error.UnprovedExclusion, zeroBlurPlan(r, 1, 4, 0, .full_border));
    try std.testing.expectError(error.UnprovedExclusion, zeroBlurPlan(r, 1, 60, 0, .full_border));
    try std.testing.expectError(error.UnprovedExclusion, zeroBlurPlan(r, -1, 0, 0, .full_border));
    var square = r;
    square.radius = 0;
    try std.testing.expectEqual(@as(i32, 0), (try zeroBlurPlan(square, 4, 0, 0, .full_border)).caster.radius);
}

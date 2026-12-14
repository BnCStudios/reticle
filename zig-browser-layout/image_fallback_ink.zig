//! A paint-debt gate for an independently measured fallback IMG. Rectangle
//! geometry alone isn't ink evidence, and paint proof grants no AX claim.
//! Coordinates are signed 1/64 CSS px in final document/viewport space.
const std = @import("std");

pub const Error = error{ UnprovedFallbackImageInk, InvalidFallbackImageOwner };

pub const Owner = struct {
    /// Real IMG source id, not its holder, selected SOURCE or a paint id.
    source: u32,
    /// A host frame generation covering style, layout, scroll and effects.
    generation: u64,

    fn matches(a: Owner, b: Owner) bool {
        return a.source != 0 and a.generation != 0 and a.source == b.source and a.generation == b.generation;
    }
};

pub const Rect = struct {
    left: i64,
    top: i64,
    right: i64,
    bottom: i64,

    fn valid(a: Rect) bool {
        return a.left < a.right and a.top < a.bottom;
    }

    fn intersects(a: Rect, b: Rect) bool {
        return a.left < b.right and a.right > b.left and a.top < b.bottom and a.bottom > b.top;
    }
};

/// The final certified painter may use either geometry representation.
pub const Bounds = struct {
    precise: Rect,
    integer_pixel: Rect,

    fn valid(v: Bounds) bool {
        return v.precise.valid() and v.integer_pixel.valid();
    }

    fn intersects(v: Bounds, aperture: Rect) bool {
        return v.precise.intersects(aperture) or v.integer_pixel.intersects(aperture);
    }
};

const max_ink_parts = 32;
pub const Projection = union(enum) {
    /// Used IMG/holder bounds, opacity and neutral ancestor geometry alone
    /// cannot pay fallback ink debt.
    unresolved,
    /// A painter-proved actual clip on *all* internal fallback drawing.
    /// A layout box isn't a clip, and this gate never installs a new clip.
    existing_clip: Bounds,
    /// Complete mapped icon/frame/positioned-text/decorations, after any
    /// effects, prepared by an admitted fallback formatter.
    all_primitives: []const Bounds,
};

pub const Ink = struct {
    owner: Owner,
    projection: Projection,
};

pub const Decision = enum {
    /// This aperture alone is clear of proven paint. The normal layout and
    /// source topology remain binding; a later viewport must prove anew.
    outside_aperture,
    /// Layout can still be reported in a geometry-only inspection. A product
    /// screenshot or agent frame requires real fallback paint.
    paint_required,
};

pub fn decide(owner: Owner, aperture: Rect, ink: Ink) Error!Decision {
    if (!owner.matches(ink.owner)) return error.InvalidFallbackImageOwner;
    if (!aperture.valid()) return error.UnprovedFallbackImageInk;
    return switch (ink.projection) {
        .unresolved => error.UnprovedFallbackImageInk,
        .existing_clip => |clip| if (!clip.valid())
            error.UnprovedFallbackImageInk
        else if (clip.intersects(aperture))
            .paint_required
        else
            .outside_aperture,
        .all_primitives => |parts| assessment: {
            // A real no-ink result (e.g. a proved decorative nonvisual
            // branch) is separate work. Empty arrays cannot forge it.
            if (parts.len == 0 or parts.len > max_ink_parts) return error.UnprovedFallbackImageInk;
            var crosses = false;
            for (parts) |part| {
                if (!part.valid()) return error.UnprovedFallbackImageInk;
                crosses = crosses or part.intersects(aperture);
            }
            break :assessment if (crosses) .paint_required else .outside_aperture;
        },
    };
}

fn band(top: i64, bottom: i64) Rect {
    return .{ .left = 0, .top = top * 64, .right = 64, .bottom = bottom * 64 };
}

test "IMG box outside isn't alt ink outside; both actual projections matter" {
    const owner: Owner = .{ .source = 42, .generation = 2 };
    const aperture = band(0, 800);
    try std.testing.expectError(error.UnprovedFallbackImageInk, decide(owner, aperture, .{ .owner = owner, .projection = .unresolved }));
    const at_end = Bounds{ .precise = band(800, 802), .integer_pixel = band(800, 802) };
    try std.testing.expectEqual(Decision.outside_aperture, try decide(owner, aperture, .{ .owner = owner, .projection = .{ .existing_clip = at_end } }));
    const alt = Bounds{ .precise = band(800, 802), .integer_pixel = band(799, 802) };
    try std.testing.expectEqual(Decision.paint_required, try decide(owner, aperture, .{ .owner = owner, .projection = .{ .all_primitives = &.{ at_end, alt } } }));
}

test "paint debt cannot reuse a box from a different IMG or frame" {
    const owner: Owner = .{ .source = 42, .generation = 2 };
    const clipping = Projection{ .existing_clip = .{ .precise = band(810, 850), .integer_pixel = band(810, 850) } };
    try std.testing.expectError(error.InvalidFallbackImageOwner, decide(owner, band(0, 800), .{ .owner = .{ .source = 42, .generation = 1 }, .projection = clipping }));
    try std.testing.expectError(error.InvalidFallbackImageOwner, decide(owner, band(0, 800), .{ .owner = .{ .source = 41, .generation = 2 }, .projection = clipping }));
    try std.testing.expectError(error.UnprovedFallbackImageInk, decide(owner, band(0, 800), .{ .owner = owner, .projection = .{ .all_primitives = &.{} } }));
}

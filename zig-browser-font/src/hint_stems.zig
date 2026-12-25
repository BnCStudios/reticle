//! How thick a stroke becomes on the pixel grid.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const hint_metrics = @import("hint_metrics.zig");
const hint_outline = @import("hint_outline.zig");
const Edge = @import("hint_segments.zig").Edge;

const multiply = hint_outline.multiply;

pub const Stems = struct {
    axis: *const hint_metrics.Axis,
    scale: i32,
    size: f32,
    /// Whether strokes change their thickness at all.
    adjust: bool,
    /// For heights, not widths.
    vertical: bool,
    ideographic: bool,

    /// Places the other side of the stroke that starts at `base`.
    pub fn alignLinked(self: Stems, base: *const Edge, stem: *Edge) void {
        stem.pos = base.pos +| self.fit(stem.opos -| base.opos, base.pos -| base.opos, base, stem);
    }

    /// The new width. `base_delta` is how far `base` moved.
    pub fn fit(self: Stems, width: i32, base_delta: i32, base: *const Edge, stem: *const Edge) i32 {
        if (!self.adjust or (!self.ideographic and self.extraLight())) return width;
        const fitted = self.thickness(@intCast(@min(@abs(width), 1 << 30)), if (width < 0) 0 -| base_delta else base_delta, base, stem);
        return if (width < 0) -fitted else fitted;
    }

    fn extraLight(self: Stems) bool {
        return multiply(self.axis.standard, self.scale) < 32 + 8;
    }

    fn thickness(self: Stems, width: i32, base_delta: i32, base: *const Edge, stem: *const Edge) i32 {
        var d = width;
        if (!self.ideographic) {
            if (stem.has_serif and self.vertical and d < 3 * 64) return d;
            if (base.round) {
                if (d < 80) d = 64;
            } else d = @max(d, 56);
        }
        if (self.axis.count > 0) {
            // FreeType leaves the usual widths of ideographs unscaled at zero.
            const usual = if (self.ideographic) 0 else multiply(self.axis.widths[0], self.scale);
            if (@abs(d -| usual) < 40) return @max(usual, 48);
            if (!self.ideographic) {
                if (d < 3 * 64) return withinPixel(d, 32, 10);
                const taken = if (base_delta <= 0 or self.size >= 30)
                    0
                else if (self.size < 10)
                    base_delta
                else
                    @divTrunc(base_delta *| @as(i32, @intFromFloat(30.0 - self.size)), 20);
                return (d -| taken +| 32) & ~@as(i32, 63);
            }
        }
        if (!self.ideographic) return d;
        if (d < 54) return d + @divTrunc(54 - d, 2);
        return if (d < 3 * 64) withinPixel(d, 22, 42) else d;
    }

    /// Keeps the part of a pixel away from the middle: from 10 up to `low` it
    /// becomes 10, and from `high` to 54 it becomes 54.
    fn withinPixel(d: i32, low: i32, high: i32) i32 {
        const part = d & 63;
        const whole = d - part;
        if (part >= 10 and part < low) return whole + 10;
        if (part >= @max(low, high) and part < 54) return whole + 54;
        return d;
    }
};

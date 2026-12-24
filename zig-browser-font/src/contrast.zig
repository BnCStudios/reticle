//! Adjusts glyph coverage to the text colour, so that thin strokes look equally
//! heavy in dark and in light text.
//!
//! Derived from Skia (SkMaskGamma.cpp), Copyright 2012 Google Inc.; see
//! LICENSE.skia beside this package's sources.

const std = @import("std");

const levels = 8;

pub const Tables = struct {
    /// One table for each brightness of the text colour.
    of: [levels][256]u8,

    pub fn init(contrast: f32, gamma: f32) Tables {
        var self: Tables = undefined;
        for (&self.of, 0..) |*table, level| fill(table, spread(@intCast(level)), contrast, gamma);
        return self;
    }

    pub fn forColor(self: *const Tables, r: u8, g: u8, b: u8) *const [256]u8 {
        const sum = @as(u32, spread(@intCast(r >> 5))) * 54 + @as(u32, spread(@intCast(g >> 5))) * 183 + @as(u32, spread(@intCast(b >> 5))) * 19;
        return &self.of[sum >> 8 >> 5];
    }
};

/// Three bits to eight.
fn spread(v: u3) u8 {
    const high = @as(u8, v) << 5;
    return high | high >> 3 | high >> 6;
}

fn fill(table: *[256]u8, brightness: u8, contrast: f32, gamma: f32) void {
    const text = @as(f32, @floatFromInt(brightness)) / 255.0;
    // The background is not known; the opposite of the text is a good guess.
    const background = 1.0 - text;
    const text_light = std.math.pow(f32, text, gamma);
    const background_light = std.math.pow(f32, background, gamma);
    const extra = contrast * background_light;
    for (table, 0..) |*out, i| {
        const raw = @as(f32, @floatFromInt(i)) / 255.0;
        const alpha = raw + (1.0 - raw) * extra * raw;
        const result = if (@abs(text - background) < 1.0 / 256.0)
            alpha
        else
            (std.math.pow(f32, text_light * alpha + (1.0 - alpha) * background_light, 1.0 / gamma) - background) / (text - background);
        out.* = @intFromFloat(std.math.clamp(@floor(255.0 * result + 0.5), 0.0, 255.0));
    }
}

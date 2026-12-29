//! The colours of borders that look raised or sunken, and the lines of those that have several.

const std = @import("std");
const layout_mod = @import("layout");
const border_style = @import("border_style.zig");

const Color = layout_mod.Color;

pub const Side = enum {
    top,
    right,
    bottom,
    left,

    /// Whether light from the upper left falls on this side of what is raised.
    fn isLit(self: Side) bool {
        return self == .top or self == .left;
    }
};

/// A line of a border, by the distance from its outer edge.
pub const Line = struct { from: f32, to: f32, color: Color };

pub const Lines = struct {
    items: [2]Line = undefined,
    len: usize = 0,

    pub fn slice(self: *const Lines) []const Line {
        return self.items[0..self.len];
    }

    fn add(self: *Lines, from: f32, to: f32, color: Color) void {
        if (to <= from or color.a == 0) return;
        self.items[self.len] = .{ .from = from, .to = to, .color = color };
        self.len += 1;
    }
};

/// What an unbroken border of a whole `width` consists of. The colours are those of Chrome.
pub fn linesOf(style: border_style.BorderLineStyle, side: Side, width: f32, color: Color) Lines {
    var out: Lines = .{};
    switch (style) {
        .none, .hidden => {},
        .solid, .dashed, .dotted => out.add(0, width, color),
        .double => if (width < 3) out.add(0, width, color) else {
            const third = @round(width / 3);
            out.add(0, third, color);
            out.add(width - third, width, color);
        },
        .inset => out.add(0, width, shaded(color, !side.isLit())),
        .outset => out.add(0, width, shaded(color, side.isLit())),
        .groove, .ridge => {
            // What lies to the left or at the top gets the pixel that is too much, if there are others.
            const first = if (width <= 1) 0 else @ceil(width / 2);
            const upper = if (side.isLit()) first else width - first;
            const outer_is_lit = side.isLit() == (style == .ridge);
            out.add(0, upper, shaded(color, outer_is_lit));
            out.add(upper, width, shaded(color, !outer_is_lit));
        },
    }
    return out;
}

/// Whether the parts of such a border differ in colour, or leave a gap.
pub fn isShaded(style: border_style.BorderLineStyle) bool {
    return style.isUnbroken() and style != .solid;
}

/// The lit or the dark side of something. Both are lighter if the colour is too dark for a darker one.
fn shaded(color: Color, is_lit: bool) Color {
    const luminance = luminanceOf(color);
    const is_dark = luminance <= comptime luminanceOf(.{ .r = 32, .g = 32, .b = 32, .a = 255 });
    if (!is_lit) return if (is_dark) changed(color, step) else changed(color, -step);
    if (is_dark) return changed(changed(color, step), step);
    if (luminance > comptime luminanceOf(.{ .r = 235, .g = 235, .b = 235, .a = 255 })) return color;
    return changed(color, step);
}

const step = 0.33;

/// Scales the colour so that its strongest part is stronger by `by`, if it can be.
fn changed(color: Color, by: f32) Color {
    const r, const g, const b = .{ part(color.r), part(color.g), part(color.b) };
    const most = @max(r, g, b);
    const wanted = std.math.clamp(most + by, 0, 1);
    if (most == 0) return .{ .r = byte(wanted), .g = byte(wanted), .b = byte(wanted), .a = color.a };
    const scale = wanted / most;
    return .{ .r = byte(r * scale), .g = byte(g * scale), .b = byte(b * scale), .a = color.a };
}

fn part(v: u8) f32 {
    return @as(f32, @floatFromInt(v)) / 255;
}

fn byte(v: f32) u8 {
    return @intFromFloat(@min(255, @floor(std.math.clamp(v, 0, 1) * 256)));
}

fn luminanceOf(color: Color) f32 {
    return 0.2126 * linear(part(color.r)) + 0.7152 * linear(part(color.g)) + 0.0722 * linear(part(color.b));
}

fn linear(v: f32) f32 {
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

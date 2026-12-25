const std = @import("std");

pub const max_nodes: usize = 16384;
pub const max_children_per_node: usize = 4096;
pub const max_depth: usize = 128;
/// Grid lines farther out count as the farthest one.
pub const max_grid_tracks: usize = 1000;
pub const max_grid_cells: usize = 1 << 18;
pub const max_table_cols: usize = 64;
pub const max_table_rows: usize = 2048;
pub const max_floats_per_bfc: usize = 256;
pub const max_inline_items: usize = 16384;
pub const max_line_runs: usize = 65536;
pub const max_display_commands: usize = 65536;
pub const unbounded_clip_min: f32 = -1.0e6;
pub const unbounded_clip_size: f32 = 2.0e6;

pub const NodeId = u32;
pub const invalid_node: NodeId = std.math.maxInt(u32);

pub const LayoutError = error{
    TooManyNodes,
    TooManyChildren,
    MaxDepthExceeded,
    InvalidNode,
    InvalidTrackSpec,
    TooManyTracks,
    TooManyCells,
    TooManyCommands,
    OutOfMemory,
};

pub const Rect = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,

    pub fn right(self: Rect) f32 {
        return self.x + self.w;
    }

    pub fn bottom(self: Rect) f32 {
        return self.y + self.h;
    }

    pub fn contains(self: Rect, px: f32, py: f32) bool {
        return px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h;
    }

    pub fn intersect(self: Rect, other: Rect) Rect {
        const x0 = @max(self.x, other.x);
        const y0 = @max(self.y, other.y);
        const x1 = @min(self.x + self.w, other.x + other.w);
        const y1 = @min(self.y + self.h, other.y + other.h);
        if (x1 <= x0 or y1 <= y0) return .{ .x = x0, .y = y0, .w = 0, .h = 0 };
        return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
    }

    pub fn expand(self: Rect, e: Edges) Rect {
        return .{
            .x = self.x - e.left,
            .y = self.y - e.top,
            .w = @max(0.0, self.w + e.left + e.right),
            .h = @max(0.0, self.h + e.top + e.bottom),
        };
    }

    pub fn inset(self: Rect, e: Edges) Rect {
        return .{
            .x = self.x + e.left,
            .y = self.y + e.top,
            .w = @max(0.0, self.w - e.left - e.right),
            .h = @max(0.0, self.h - e.top - e.bottom),
        };
    }
};

/// Builds a clip rectangle for independent `overflow-x` / `overflow-y` clipping.
/// Unclipped axes remain unbounded within `[-1e6, 1e6]` so parent intersections
/// and downstream integer clippers preserve single-axis clipping cleanly.
pub fn buildAxisClipRect(pad: Rect, clip_x: bool, clip_y: bool) Rect {
    return .{
        .x = if (clip_x) pad.x else unbounded_clip_min,
        .y = if (clip_y) pad.y else unbounded_clip_min,
        .w = if (clip_x) pad.w else unbounded_clip_size,
        .h = if (clip_y) pad.h else unbounded_clip_size,
    };
}

pub const Edges = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    pub fn all(v: f32) Edges {
        return .{ .top = v, .right = v, .bottom = v, .left = v };
    }

    pub fn symmetric(v: f32, h: f32) Edges {
        return .{ .top = v, .right = h, .bottom = v, .left = h };
    }

    pub fn horiz(self: Edges) f32 {
        return self.left + self.right;
    }

    pub fn vert(self: Edges) f32 {
        return self.top + self.bottom;
    }

    pub fn any(self: Edges) bool {
        return self.top != 0 or self.right != 0 or self.bottom != 0 or self.left != 0;
    }
};

pub const Size = struct {
    w: f32 = 0,
    h: f32 = 0,
};

pub const Color = struct {
    r: u8 = 0,
    g: u8 = 0,
    b: u8 = 0,
    a: u8 = 255,

    pub const transparent: Color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const black: Color = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    pub const white: Color = .{ .r = 255, .g = 255, .b = 255, .a = 255 };

    pub fn isVisible(self: Color) bool {
        return self.a > 0;
    }
};

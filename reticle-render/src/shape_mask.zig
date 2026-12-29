//! The coverage of a rounded rectangle, kept for clips and for borders, which
//! need two shapes at once. Only the pixels at the edges are stored.

const std = @import("std");
const layout_mod = @import("layout");
const corner_radii = @import("corner_radii.zig");
const aa_fill = @import("aa_fill.zig");
const box_sdf = @import("box_sdf.zig");
const pixel_ops = @import("pixel_ops.zig");

pub const ShapeMask = struct {
    y0: i32 = 0,
    rows: std.ArrayList(Row) = .empty,
    alphas: std.ArrayList(u8) = .empty,

    const Row = struct {
        x0: i32,
        full_start: i32,
        full_end: i32,
        end: i32,
        /// Where this row's pixels start in `alphas`, left ones first.
        alphas: u32,
    };

    /// Keeps the rows from `y0` up to `y1`. Requires `aa_fill.supports(rect)`.
    pub fn init(
        allocator: std.mem.Allocator,
        rect: layout_mod.Rect,
        radii: corner_radii.ResolvedCornerRadii,
        y0: i32,
        y1: i32,
    ) error{OutOfMemory}!ShapeMask {
        var collector: Collector = .{ .allocator = allocator, .y1 = y1, .mask = .{ .y0 = y0 } };
        errdefer collector.mask.deinit(allocator);
        aa_fill.fill(rect, radii, .runs, &collector);
        if (collector.failed) return error.OutOfMemory;
        return collector.mask;
    }

    pub fn deinit(self: *ShapeMask, allocator: std.mem.Allocator) void {
        self.rows.deinit(allocator);
        self.alphas.deinit(allocator);
        self.* = undefined;
    }

    pub fn row(self: *const ShapeMask, y: i32) aa_fill.Row {
        const none: aa_fill.Row = .{ .y = y, .x0 = 0, .left = &.{}, .full_end = 0, .right = &.{} };
        if (y < self.y0 or @as(usize, @intCast(y - self.y0)) >= self.rows.items.len) return none;
        const r = self.rows.items[@intCast(y - self.y0)];
        const left_len: usize = @intCast(r.full_start - r.x0);
        const right_len: usize = @intCast(r.end - r.full_end);
        const stored = self.alphas.items[r.alphas..][0 .. left_len + right_len];
        return .{ .y = y, .x0 = r.x0, .left = stored[0..left_len], .full_end = r.full_end, .right = stored[left_len..] };
    }

    /// Multiplies the coverage of the pixels from `x0` on by this shape's.
    pub fn apply(self: *const ShapeMask, y: i32, x0: i32, coverage: []u8) void {
        const r = self.row(y);
        for (coverage, 0..) |*c, i| {
            const x = x0 + @as(i32, @intCast(i));
            if (x >= r.fullStart() and x < r.full_end) continue;
            c.* = pixel_ops.mulDiv255(c.*, r.at(x));
        }
    }

    const Collector = struct {
        allocator: std.mem.Allocator,
        y1: i32,
        mask: ShapeMask,
        failed: bool = false,

        pub fn row(self: *Collector, r: aa_fill.Row) void {
            if (self.failed or r.y < self.mask.y0 or r.y >= self.y1) return;
            self.append(r) catch {
                self.failed = true;
            };
        }

        fn append(self: *Collector, r: aa_fill.Row) !void {
            const mask = &self.mask;
            while (mask.rows.items.len < @as(usize, @intCast(r.y - mask.y0))) {
                try mask.rows.append(self.allocator, .{ .x0 = 0, .full_start = 0, .full_end = 0, .end = 0, .alphas = 0 });
            }
            const start: u32 = @intCast(mask.alphas.items.len);
            try mask.alphas.appendSlice(self.allocator, r.left);
            try mask.alphas.appendSlice(self.allocator, r.right);
            try mask.rows.append(self.allocator, .{
                .x0 = r.x0,
                .full_start = r.fullStart(),
                .full_end = r.full_end,
                .end = r.end(),
                .alphas = start,
            });
        }
    };
};

/// A box outline whose coverage can be asked for pixel by pixel.
pub const Outline = struct {
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    mask: ?ShapeMask,

    /// Knows the rows from `y0` up to `y1`.
    pub fn init(allocator: std.mem.Allocator, rect: layout_mod.Rect, radii: corner_radii.ResolvedCornerRadii, y0: i32, y1: i32) error{OutOfMemory}!Outline {
        return .{
            .rect = rect,
            .radii = radii,
            .mask = if (aa_fill.supports(rect)) try .init(allocator, rect, radii, y0, y1) else null,
        };
    }

    pub fn deinit(self: *Outline, allocator: std.mem.Allocator) void {
        if (self.mask) |*m| m.deinit(allocator);
    }

    pub fn row(self: *const Outline, y: i32) ?aa_fill.Row {
        return if (self.mask) |*m| m.row(y) else null;
    }

    pub fn at(self: *const Outline, r: ?aa_fill.Row, x: i32, y: i32) u8 {
        if (r) |known| return known.at(x);
        if (self.rect.w <= 0 or self.rect.h <= 0) return 0;
        const px = @as(f32, @floatFromInt(x)) + 0.5;
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        return pixel_ops.unitToByte(0.5 - box_sdf.roundedRectSdf(px, py, self.rect, self.radii));
    }
};

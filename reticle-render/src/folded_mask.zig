//! The coverage of a box whose middle is the same everywhere, stored once.

const std = @import("std");
const IntClip = @import("clip_state.zig").IntClip;

pub const Mask = struct {
    alphas: []u8,
    /// Which pixels lie under an edge that crosses exactly two of them; empty if that is not known.
    pairs: []const bool = &.{},
    /// Where `alphas` belongs if nothing is repeated.
    bounds: IntClip,
    visible: IntClip,
    stretch: ?Stretch = null,

    /// The column and row that fill the middle, and how much larger it makes the mask.
    pub const Stretch = struct {
        column: i32,
        row: i32,
        wider: i32,
        higher: i32,

        /// Whether each pixel of the larger mask has one in `bounds`. A middle that is not
        /// repeated is never asked for, so it may lie outside.
        pub fn fits(self: Stretch, bounds: IntClip) bool {
            return inside(self.column, self.wider, bounds.width()) and inside(self.row, self.higher, bounds.height());
        }

        fn inside(middle: i32, longer: i32, size: u32) bool {
            return middle >= 0 and longer >= 0 and (longer == 0 or middle < size);
        }
    };

    pub const Pixel = struct { alpha: u8, repeated: bool, paired: bool };

    pub fn deinit(self: *Mask, allocator: std.mem.Allocator) void {
        allocator.free(self.alphas);
        allocator.free(self.pairs);
        self.* = undefined;
    }

    /// Where the columns end that all have what is in `Stretch.column`.
    pub fn repeatEnd(self: *const Mask) i32 {
        const s = self.stretch orelse return self.bounds.x0;
        return self.bounds.x0 + s.column + s.wider + 1;
    }

    /// Requires a pixel of `visible`.
    pub fn at(self: *const Mask, x: i32, y: i32) Pixel {
        var column = x - self.bounds.x0;
        var row = y - self.bounds.y0;
        var repeated = false;
        if (self.stretch) |s| {
            column, const middle = folded(column, s.column, s.wider);
            row, _ = folded(row, s.row, s.higher);
            repeated = middle;
        }
        const width = self.bounds.x1 - self.bounds.x0;
        const i: usize = @intCast(row * width + column);
        return .{ .alpha = self.alphas[i], .repeated = repeated, .paired = self.pairs.len > 0 and self.pairs[i] };
    }

    fn folded(at_: i32, middle: i32, longer: i32) struct { i32, bool } {
        if (at_ < middle) return .{ at_, false };
        if (at_ > middle + longer) return .{ at_ - longer, false };
        return .{ middle, true };
    }
};

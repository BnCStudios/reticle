//! Which way lines and text go. All layout works in a `Frame`: x runs along a line from where it
//! starts, y from one line to the next. Only here does it say what that means on the page.

const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");

const Edges = box.Edges;
const LayoutStyle = style_mod.LayoutStyle;
const Rect = box.Rect;

pub const WritingMode = enum(u3) {
    horizontal_tb,
    vertical_rl,
    vertical_lr,
    sideways_rl,
    sideways_lr,

    pub fn isVertical(self: WritingMode) bool {
        return self != .horizontal_tb;
    }
};

pub const TextOrientation = enum(u2) { mixed, upright, sideways };

/// How the letters of a text stand in its line.
pub const Letters = enum(u2) {
    /// The line lies, or is turned as a whole.
    along,
    /// In a line from top to bottom, letters of scripts that are written so stand upright.
    mixed,
    upright,
};

/// Counted clockwise, as the shorthands do.
pub const Side = enum(u2) {
    top,
    right,
    bottom,
    left,

    pub fn opposite(self: Side) Side {
        return @fromBackingInt(@backingInt(self) ^ 2);
    }

    fn isAcross(self: Side) bool {
        return self == .left or self == .right;
    }
};

pub const Frame = packed struct(u4) {
    mode: WritingMode = .horizontal_tb,
    /// `direction: rtl`: lines start where they would end.
    rtl: bool = false,

    /// The page as it is.
    pub const page: Frame = .{};

    pub fn isVertical(self: Frame) bool {
        return self.mode.isVertical();
    }

    /// Whether lines start at the right or at the bottom.
    fn flipsLine(self: Frame) bool {
        return self.rtl != (self.mode == .sideways_lr);
    }

    /// Whether each line stands to the left of the one before.
    pub fn flipsBlock(self: Frame) bool {
        return self.mode == .vertical_rl or self.mode == .sideways_rl;
    }

    /// Whether positions, and the left and right side of lines, mean the same in both.
    pub fn same(a: Frame, b: Frame) bool {
        return a.rtl == b.rtl and a.isVertical() == b.isVertical() and a.flipsLine() == b.flipsLine() and a.flipsBlock() == b.flipsBlock();
    }

    pub fn isTurnedFrom(a: Frame, b: Frame) bool {
        return a.isVertical() != b.isVertical();
    }

    /// Whether a box of one frame in the other stays where its lines are when its size changes.
    pub fn sharesBlockAxis(a: Frame, b: Frame) bool {
        return a.isVertical() == b.isVertical() and a.flipsBlock() == b.flipsBlock();
    }

    /// Where a line starts on the page.
    pub fn lineStart(self: Frame) Side {
        const usual: Side = if (self.isVertical()) .top else .left;
        return if (self.flipsLine()) usual.opposite() else usual;
    }

    /// Where the first line is on the page.
    pub fn blockStart(self: Frame) Side {
        if (!self.isVertical()) return .top;
        return if (self.flipsBlock()) .right else .left;
    }

    /// The sides of the page that are the top, right, bottom and left ones of the frame.
    fn sides(self: Frame) [4]Side {
        const top = self.blockStart();
        const left = self.lineStart();
        return .{ top, left.opposite(), top.opposite(), left };
    }

    /// From the page into the frame. Both have the same origin.
    pub fn from(self: Frame, r: Rect) Rect {
        const t: Rect = if (self.isVertical()) .{ .x = r.y, .y = r.x, .w = r.h, .h = r.w } else r;
        return self.mirrored(t);
    }

    /// From the frame to the page.
    pub fn toPage(self: Frame, r: Rect) Rect {
        const t = self.mirrored(r);
        return if (self.isVertical()) .{ .x = t.y, .y = t.x, .w = t.h, .h = t.w } else t;
    }

    fn mirrored(self: Frame, r: Rect) Rect {
        var out = r;
        // Not a negation, which would make a negative zero.
        if (self.flipsLine()) out.x = 0 - (r.x + r.w);
        if (self.flipsBlock()) out.y = 0 - (r.y + r.h);
        return out;
    }

    /// Four values for the top, right, bottom and left of the page, by the sides of the frame.
    pub fn fromSides(self: Frame, comptime T: type, on_page: [4]T) [4]T {
        var out: [4]T = undefined;
        for (&out, self.sides()) |*to, side| to.* = on_page[@backingInt(side)];
        return out;
    }

    pub fn toSides(self: Frame, comptime T: type, in_frame: [4]T) [4]T {
        var out: [4]T = undefined;
        for (self.sides(), in_frame) |side, v| out[@backingInt(side)] = v;
        return out;
    }

    /// Whether the start of `other` along the x axis or the y axis of this frame is also the start here.
    pub fn agrees(self: Frame, other: Frame, axis: Axis) bool {
        const start = if (axis == .x) self.lineStart() else self.blockStart();
        const across = start.isAcross();
        return start == if (other.lineStart().isAcross() == across) other.lineStart() else other.blockStart();
    }
};

pub const Axis = enum { x, y };

/// Takes a rectangle from one frame to another.
pub fn between(from: Frame, to: Frame, r: Rect) Rect {
    return to.from(from.toPage(r));
}

fn sidesOf(e: Edges) [4]f32 {
    return .{ e.top, e.right, e.bottom, e.left };
}

fn edgesOf(v: [4]f32) Edges {
    return .{ .top = v[0], .right = v[1], .bottom = v[2], .left = v[3] };
}

/// Says the same of a box in another frame.
pub fn restate(s: *LayoutStyle, to: Frame) void {
    const from = s.frame;
    s.frame = to;
    if (from.same(to)) return;
    inline for (.{ "margin", "padding", "border" }) |name| {
        const e = &@field(s, name);
        e.* = edgesOf(to.fromSides(f32, from.toSides(f32, sidesOf(e.*))));
    }
    s.top, s.right, s.bottom, s.left = to.fromSides(style_mod.Length, from.toSides(style_mod.Length, .{ s.top, s.right, s.bottom, s.left }));
    if (from.isTurnedFrom(to)) {
        std.mem.swap(style_mod.Length, &s.width, &s.height);
        std.mem.swap(style_mod.Length, &s.min_width, &s.min_height);
        std.mem.swap(style_mod.Length, &s.max_width, &s.max_height);
        std.mem.swap(style_mod.Overflow, &s.overflow_x, &s.overflow_y);
    }
    if (from.rtl != to.rtl) {
        s.float = switch (s.float) {
            .none => .none,
            .left => .right,
            .right => .left,
        };
        s.clear = switch (s.clear) {
            .left => .right,
            .right => .left,
            else => |clear| clear,
        };
        s.text_align = switch (s.text_align) {
            .left => .right,
            .center => .center,
            .right => .left,
        };
    }
}

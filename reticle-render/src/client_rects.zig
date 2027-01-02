//! Where the boxes of an element are in the viewport, for scripts: after scrolling and transforms
//! (CSSOM View, section 6). Lengths are in the units that Chrome lays out in, 1/64 of a pixel.

const std = @import("std");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");
const transform = @import("transform.zig");

const NodeId = layout_mod.NodeId;
const PageContext = page_mod.PageContext;
const Rect = layout_mod.Rect;

pub const Space = enum {
    viewport,
    /// Where layout puts the box, before scrolling and transforms.
    document,
};

/// One for each line of an inline element, one for every other box, none without a box.
pub fn ofBox(allocator: std.mem.Allocator, page: *const PageContext, id: NodeId, space: Space) std.mem.Allocator.Error![]Rect {
    var out: std.ArrayList(Rect) = .empty;
    errdefer out.deinit(allocator);
    const tree = &page.tree;
    if (id >= tree.nodes.items.len) return &.{};
    const node = &tree.nodes.items[id];
    if (node.style.display == .none) return &.{};
    if (node.style.display == .inline_flow and node.kind == .element) {
        const own = page.textMeasurer().measure("", node.style.textFont());
        const all = own.ascent + own.descent;
        const in_line: [2]f32 = if (node.style.hasMiddleBaseline()) .{ all - @floor(all / 2), @floor(all / 2) } else .{ own.ascent, own.descent };
        var part = id;
        while (part != layout_mod.invalid_node) : (part = tree.nodes.items[part].next_fragment) {
            const fragment = &tree.nodes.items[part];
            const before = out.items.len;
            try addLines(allocator, tree, part, in_line, &out, 0);
            if (out.items.len == before and !isEmpty(fragment.geom.border)) try out.append(allocator, inUnits(fragment.geom.border));
            const between = fragment.intervening_block;
            if (between != layout_mod.invalid_node) try out.append(allocator, inUnits(tree.nodes.items[between].geom.border));
        }
    }
    if (out.items.len == 0) try out.append(allocator, inUnits(node.geom.border));
    if (space == .viewport) {
        const to_viewport = matrixOf(page, id);
        for (out.items) |*rect| rect.* = to_viewport.boundsOf(rect.*);
    }
    return out.toOwnedSlice(allocator);
}

/// Include lifted blocks and continuations when a single border box is insufficient.
pub fn bounds(page: *const PageContext, id: NodeId, space: Space) !Rect {
    const node = &page.tree.nodes.items[id];
    if (node.next_fragment == layout_mod.invalid_node) {
        return if (space == .document) node.geom.border else shown(page, id, node.geom.border);
    }
    const rects = try ofBox(page.allocator, page, id, space);
    defer page.allocator.free(rects);
    return around(rects, .not_empty);
}

/// Where the viewport shows a rectangle of the box `id`.
pub fn shown(page: *const PageContext, id: NodeId, rect: Rect) Rect {
    return matrixOf(page, id).boundsOf(inUnits(rect));
}

/// The smallest rectangle around all, or around those that are not empty. If all of these are, it is
/// the last one, as in Chrome.
pub fn around(rects: []const Rect, which: enum { all, not_empty }) Rect {
    if (rects.len == 0) return .{};
    var out = rects[0];
    for (rects[1..]) |r| {
        if (which == .not_empty) {
            if (isEmpty(out)) out = r;
            if (isEmpty(r)) continue;
        }
        const x = @min(out.x, r.x);
        const y = @min(out.y, r.y);
        out = .{ .x = x, .y = y, .w = @max(out.right(), r.right()) - x, .h = @max(out.bottom(), r.bottom()) - y };
    }
    return out;
}

fn isEmpty(r: Rect) bool {
    return r.w == 0 or r.h == 0;
}

/// Rounded down to 1/64 of a pixel. What single precision is off by does not count.
pub fn unit(px: f32) f32 {
    return @floor(px * 64 + 1.0 / 32.0) / 64;
}

fn inUnits(r: Rect) Rect {
    return .{ .x = unit(r.x), .y = unit(r.y), .w = unit(r.w), .h = unit(r.h) };
}

/// Adds the lines of an inline element from the text and boxes in `id`. Each is as high as text of
/// the element itself, which reaches as far up and down from the baseline as `own` says.
fn addLines(allocator: std.mem.Allocator, tree: *const layout_mod.LayoutTree, id: NodeId, own: [2]f32, out: *std.ArrayList(Rect), depth: usize) std.mem.Allocator.Error!void {
    if (depth > layout_mod.box.max_depth) return;
    for (tree.nodes.items[id].children.items) |child| {
        const node = &tree.nodes.items[child];
        const s = &node.style;
        if (s.display == .none or s.position == .absolute or s.position == .fixed or s.float != .none) continue;
        if (node.kind == .text) {
            var runs = tree.runsOf(child);
            while (runs.next()) |run| {
                if (run.stands) {
                    const right = if (run.mode == .sideways_lr) own[1] else own[0];
                    try out.append(allocator, inUnits(.{ .x = run.baseline + right - own[0] - own[1], .y = run.y, .w = own[0] + own[1], .h = run.height }));
                } else try addToLine(allocator, out, run.x, run.width, run.baseline, own);
            }
        } else if (s.display == .inline_flow and node.kind == .element) {
            try addLines(allocator, tree, child, own, out, depth + 1);
        } else if (tree.nodes.items[id].style.writing.isVertical()) {
            try out.append(allocator, inUnits(node.geom.margin));
        } else {
            const m = node.geom.margin;
            try addToLine(allocator, out, m.x, m.w, m.y + node.geom.line_ascent, own);
        }
    }
}

fn addToLine(allocator: std.mem.Allocator, out: *std.ArrayList(Rect), x: f32, width: f32, baseline: f32, own: [2]f32) std.mem.Allocator.Error!void {
    const part = inUnits(.{ .x = x, .y = baseline - own[0], .w = width, .h = own[0] + own[1] });
    if (out.items.len > 0) {
        const line = &out.items[out.items.len - 1];
        const beside = part.x >= line.right() - 0.5 or part.right() <= line.x + 0.5;
        if (beside and part.y == line.y) {
            const start = @min(line.x, part.x);
            line.w = @max(line.right(), part.right()) - start;
            line.x = start;
            return;
        }
    }
    try out.append(allocator, part);
}

/// Like `transform.Affine2D`, in double precision: positions far from the origin keep their fractions.
const Matrix = struct {
    a: f64 = 1,
    b: f64 = 0,
    c: f64 = 0,
    d: f64 = 1,
    e: f64 = 0,
    f: f64 = 0,

    fn of(m: transform.Affine2D) Matrix {
        return .{ .a = m.a, .b = m.b, .c = m.c, .d = m.d, .e = m.e, .f = m.f };
    }

    /// Everything that `self` moves moves on by this much.
    fn moved(self: Matrix, x: f64, y: f64) Matrix {
        var out = self;
        out.e += x;
        out.f += y;
        return out;
    }

    /// First `self`, then `next`.
    fn then(self: Matrix, next: Matrix) Matrix {
        return .{
            .a = next.a * self.a + next.c * self.b,
            .b = next.b * self.a + next.d * self.b,
            .c = next.a * self.c + next.c * self.d,
            .d = next.b * self.c + next.d * self.d,
            .e = next.a * self.e + next.c * self.f + next.e,
            .f = next.b * self.e + next.d * self.f + next.f,
        };
    }

    fn boundsOf(self: Matrix, r: Rect) Rect {
        const x = [2]f64{ r.x, @as(f64, r.x) + r.w };
        const y = [2]f64{ r.y, @as(f64, r.y) + r.h };
        // Each term takes its own corner.
        const left = @min(self.a * x[0], self.a * x[1]) + @min(self.c * y[0], self.c * y[1]) + self.e;
        const right = @max(self.a * x[0], self.a * x[1]) + @max(self.c * y[0], self.c * y[1]) + self.e;
        const top = @min(self.b * x[0], self.b * x[1]) + @min(self.d * y[0], self.d * y[1]) + self.f;
        const bottom = @max(self.b * x[0], self.b * x[1]) + @max(self.d * y[0], self.d * y[1]) + self.f;
        const out: Rect = .{ .x = @floatCast(left), .y = @floatCast(top), .w = @floatCast(right - left), .h = @floatCast(bottom - top) };
        return if (std.math.isFinite(out.x + out.y + out.w + out.h)) out else .{};
    }
};

/// From where layout put the box to where the viewport shows it.
fn matrixOf(page: *const PageContext, id: NodeId) Matrix {
    const nodes = page.tree.nodes.items;
    var out: Matrix = .{};
    var cur = id;
    var steps: usize = 0;
    while (steps <= layout_mod.box.max_depth) : (steps += 1) {
        const node = &nodes[cur];
        if (page.nodeExtra(cur)) |extra| if (!extra.transforms.isEmpty()) {
            const box = node.geom.border;
            const origin = extra.transform_origin.resolve(box);
            const own = extra.transforms.resolve(.{ .w = box.w, .h = box.h }, .{ .x = .{ .pct = 0 }, .y = .{ .pct = 0 } });
            out = out.moved(-@as(f64, origin.x), -@as(f64, origin.y)).then(.of(own)).moved(origin.x, origin.y);
        };
        var above = node.parent;
        if (node.style.position == .fixed) {
            // Only a box that holds what is fixed moves it.
            while (above < nodes.len and !nodes[above].style.establishesFixedContainingBlock()) above = nodes[above].parent;
        }
        if (above >= nodes.len) break;
        out = out.moved(-@as(f64, nodes[above].scroll_x), -@as(f64, nodes[above].scroll_y));
        cur = above;
    }
    return out;
}

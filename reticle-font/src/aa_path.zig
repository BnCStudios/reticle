//! Coverage of a path made of lines and quadratic curves, filled by its
//! winding number, as Skia's analytic antialiasing computes it.
//!
//! Derived from Skia (SkScan_AAAPath.cpp, SkEdgeBuilder.cpp, SkGeometry.cpp),
//! Copyright 2016 The Android Open Source Project; see LICENSE.skia beside this
//! package's sources.

const std = @import("std");
const aa_edge = @import("aa_edge.zig");
const aa_convex = @import("aa_convex.zig");
const trapezoid = @import("aa_trapezoid.zig");

const Edge = aa_edge.Edge;
const Fixed = aa_edge.Fixed;
const Point = aa_edge.Point;
const one = aa_edge.one;
const floorInt = aa_edge.floorInt;
const fromInt = aa_edge.fromInt;
const partOf = trapezoid.partOf;

pub const Path = struct {
    verbs: std.ArrayList(Verb) = .empty,
    points: std.ArrayList(Point) = .empty,

    pub const Verb = enum { move, line, quad };

    pub fn deinit(self: *Path, allocator: std.mem.Allocator) void {
        self.verbs.deinit(allocator);
        self.points.deinit(allocator);
        self.* = .{};
    }

    pub fn moveTo(self: *Path, allocator: std.mem.Allocator, p: Point) !void {
        try self.points.append(allocator, p);
        try self.verbs.append(allocator, .move);
    }

    pub fn lineTo(self: *Path, allocator: std.mem.Allocator, p: Point) !void {
        try self.points.append(allocator, p);
        try self.verbs.append(allocator, .line);
    }

    pub fn quadTo(self: *Path, allocator: std.mem.Allocator, control: Point, p: Point) !void {
        try self.points.appendSlice(allocator, &.{ control, p });
        try self.verbs.append(allocator, .quad);
    }

    /// The whole pixels that contain every point, or null for no area.
    pub fn bounds(self: Path) ?Bounds {
        if (self.points.items.len == 0) return null;
        var lo = self.points.items[0];
        var hi = lo;
        for (self.points.items) |p| {
            if (!std.math.isFinite(p.x) or !std.math.isFinite(p.y)) return null;
            lo = .{ .x = @min(lo.x, p.x), .y = @min(lo.y, p.y) };
            hi = .{ .x = @max(hi.x, p.x), .y = @max(hi.y, p.y) };
        }
        if (lo.x < -limit or lo.y < -limit or hi.x > limit or hi.y > limit) return null;
        const b: Bounds = .{
            .x0 = @intFromFloat(@floor(lo.x)),
            .y0 = @intFromFloat(@floor(lo.y)),
            .x1 = @intFromFloat(@ceil(hi.x)),
            .y1 = @intFromFloat(@ceil(hi.y)),
        };
        return if (b.x1 > b.x0 and b.y1 > b.y0) b else null;
    }

    const limit = aa_edge.max_coordinate / 2;

    pub fn translate(self: *Path, dx: f32, dy: f32) void {
        for (self.points.items) |*p| p.* = .{ .x = p.x + dx, .y = p.y + dy };
    }

    /// The corners in order if the path is one axis-aligned rectangle.
    fn rect(self: Path) ?[2]Point {
        var corners: [5]Point = undefined;
        var n: usize = 0;
        for (self.verbs.items, 0..) |verb, i| if (verb == .quad or (verb == .move) != (i == 0)) return null;
        for (self.points.items) |p| {
            if (n > 0 and corners[n - 1].x == p.x and corners[n - 1].y == p.y) continue;
            if (n == 5) return null;
            corners[n] = p;
            n += 1;
        }
        if (n == 5 and std.meta.eql(corners[0], corners[4])) n = 4;
        if (n != 4) return null;
        const c = corners;
        const upright = c[0].x == c[1].x and c[1].y == c[2].y and c[2].x == c[3].x and c[3].y == c[0].y;
        const flat = c[0].y == c[1].y and c[1].x == c[2].x and c[2].y == c[3].y and c[3].x == c[0].x;
        if (!upright and !flat) return null;
        return .{
            .{ .x = @min(c[0].x, c[2].x), .y = @min(c[0].y, c[2].y) },
            .{ .x = @max(c[0].x, c[2].x), .y = @max(c[0].y, c[2].y) },
        };
    }

    /// One contour that turns only one way, once around.
    fn isConvex(self: Path) bool {
        for (self.verbs.items, 0..) |verb, i| if ((verb == .move) != (i == 0)) return false;
        const pts = self.points.items;
        if (pts.len < 3) return false;
        var turn: f32 = 0;
        var flips: [2]u32 = .{ 0, 0 };
        var last: ?Point = null;
        var first: ?Point = null;
        var signs: [2]f32 = .{ 0, 0 };
        for (0..pts.len + 2) |i| {
            const v = if (i < pts.len) blk: {
                const a = pts[i];
                const b = pts[(i + 1) % pts.len];
                break :blk Point{ .x = b.x - a.x, .y = b.y - a.y };
            } else first orelse return false;
            if (v.x == 0 and v.y == 0) continue;
            if (first == null) first = v;
            inline for (.{ v.x, v.y }, 0..) |component, axis| if (component != 0 and i < pts.len) {
                if (signs[axis] != 0 and (component < 0) != (signs[axis] < 0)) flips[axis] += 1;
                signs[axis] = component;
            };
            if (last) |l| {
                const cross = l.x * v.y - l.y * v.x;
                if (cross == 0) {
                    if (l.x * v.x + l.y * v.y < 0) return false;
                } else {
                    if (turn != 0 and (cross < 0) != (turn < 0)) return false;
                    turn = cross;
                }
            }
            last = v;
            if (i >= pts.len) break;
        }
        return turn != 0 and flips[0] <= 3 and flips[1] <= 3;
    }
};

pub const Bounds = struct {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,

    pub fn width(self: Bounds) u32 {
        return @intCast(self.x1 - self.x0);
    }

    pub fn height(self: Bounds) u32 {
        return @intCast(self.y1 - self.y0);
    }
};

/// Writes the coverage of the path into `pixels`, one byte for each pixel of
/// `area`, row by row. The area may leave out parts of the path.
pub fn fill(allocator: std.mem.Allocator, path: Path, area: Bounds, pixels: []u8) error{OutOfMemory}!void {
    return fillMarking(allocator, path, area, pixels, &.{});
}

/// Like `fill`. Marks in `pairs`, unless it is empty, the pixels under an edge that crosses exactly
/// two of them, which Skia blends in another way. Only shapes that are not convex are marked.
pub fn fillMarking(allocator: std.mem.Allocator, path: Path, area: Bounds, pixels: []u8, pairs: []bool) error{OutOfMemory}!void {
    std.debug.assert(pairs.len == 0 or pairs.len == pixels.len);
    @memset(pairs, false);
    std.debug.assert(pixels.len == @as(usize, area.width()) * area.height());
    @memset(pixels, 0);
    if (area.width() > trapezoid.max_width) return;
    const masked = area.width() <= 32 and std.mem.alignForward(u32, area.width(), 4) * area.height() <= 1024;
    if (masked and area.width() >= 3) if (path.rect()) |r| return fillRect(r, area, pixels);

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const convex = path.isConvex();
    const nodes = try buildNodes(arena.allocator(), path, !convex);
    if (nodes.len == 0) return;

    if (convex and nodes.len >= 2) {
        const edges = try arena.allocator().alloc(Edge, nodes.len + 1);
        for (nodes, edges[0..nodes.len]) |node, *edge| edge.* = node.edge;
        std.mem.sortUnstable(Edge, edges[0..nodes.len], {}, Edge.before);
        edges[nodes.len] = .tail;
        var writer: RowWriter = .{ .area = area, .pixels = pixels };
        return aa_convex.walk(&writer, edges, .{ .left = area.x0, .right = area.x1, .bottom = area.y1 }, masked);
    }
    var walker: Walker = .{
        .area = area,
        .pixels = pixels,
        .pairs = pairs,
        .masked = masked,
        .y = area.y0,
        .sums = if (masked) &.{} else try arena.allocator().alloc(u8, area.width()),
        // Many points already give enough rows between the pixel rows.
        .find_crossings = path.points.items.len <= @as(usize, area.height()) * 2,
        .nodes = try arena.allocator().alloc(Node, nodes.len + 2),
    };
    @memset(walker.sums, 0);
    std.mem.sortUnstable(Node, nodes, {}, Node.before);
    walker.link(nodes);
    walker.run();
    walker.flush();
}

const RowWriter = struct {
    area: Bounds,
    pixels: []u8,

    pub fn row(self: *RowWriter, r: aa_convex.Row) void {
        if (r.y < self.area.y0 or r.y >= self.area.y1) return;
        const line = @as(usize, @intCast(r.y - self.area.y0)) * self.area.width();
        var x = @max(r.x0, self.area.x0);
        const end = @min(r.end(), self.area.x1);
        while (x < end) : (x += 1) self.pixels[line + @as(usize, @intCast(x - self.area.x0))] = r.at(x);
    }
};

fn fillRect(r: [2]Point, area: Bounds, pixels: []u8) void {
    const w = area.width();
    const h = area.height();
    const left = @as(f32, @floatFromInt(area.x0 + 1)) - r[0].x;
    const right = r[1].x - @as(f32, @floatFromInt(area.x1 - 1));
    const top = if (h == 1) r[1].y - r[0].y else @as(f32, @floatFromInt(area.y0 + 1)) - r[0].y;
    const bottom = r[1].y - @as(f32, @floatFromInt(area.y1 - 1));
    for (0..h) |y| {
        const line = pixels[y * w ..][0..w];
        const part = if (y == 0) top else if (y == h - 1) bottom else 1.0;
        @memset(line, partAlpha(part));
        line[0] = partAlpha(left * part);
        line[w - 1] = partAlpha(right * part);
    }
}

fn partAlpha(part: f32) u8 {
    const alpha: u8 = @intFromFloat(std.math.clamp(part * 255.0, 0.0, 255.0));
    return snapped(alpha);
}

/// Skia rounds sums of parts to nothing or all near the ends.
fn snapped(alpha: u8) u8 {
    return if (alpha > 247) 255 else if (alpha < 8) 0 else alpha;
}

const Node = struct {
    edge: Edge,
    winding: i8 = 0,
    straight: bool = false,
    prev: u32 = 0,
    next: u32 = 0,

    fn before(_: void, a: Node, b: Node) bool {
        return Edge.before({}, a.edge, b.edge);
    }
};

fn buildNodes(arena: std.mem.Allocator, path: Path, merge: bool) error{OutOfMemory}![]Node {
    var nodes: std.ArrayList(Node) = .empty;
    const pts = path.points.items;
    var at: usize = 0;
    var start: usize = 0;
    for (path.verbs.items, 0..) |verb, i| {
        switch (verb) {
            .move => start = at,
            .line => try addLine(arena, &nodes, pts[at - 1], pts[at], merge),
            .quad => for (monotonic(pts[at - 1 ..][0..3].*)) |half| if (half) |q| {
                const edge = Edge.quad(q) orelse continue;
                try nodes.append(arena, .{ .edge = edge, .winding = if (scaledBelow(q[0].y, q[2].y)) -1 else 1 });
            },
        }
        at += if (verb == .quad) 2 else 1;
        const last = i + 1 == path.verbs.items.len or path.verbs.items[i + 1] == .move;
        if (last) try addLine(arena, &nodes, pts[at - 1], pts[start], merge);
    }
    return nodes.items;
}

fn scaledBelow(a: f32, b: f32) bool {
    return aa_edge.scaled(a) > aa_edge.scaled(b);
}

fn addLine(arena: std.mem.Allocator, nodes: *std.ArrayList(Node), a: Point, b: Point, merge: bool) error{OutOfMemory}!void {
    const edge = Edge.line(a, b) orelse return;
    const node: Node = .{ .edge = edge, .winding = if (scaledBelow(a.y, b.y)) -1 else 1, .straight = true };
    if (edge.dx == 0 and nodes.items.len > 0) switch (joined(node, &nodes.items[nodes.items.len - 1], merge)) {
        .no => {},
        .partly => return,
        .wholly => {
            _ = nodes.pop();
            return;
        },
    };
    try nodes.append(arena, node);
}

/// Merges a vertical edge into the one before it where they touch or cancel.
fn joined(node: Node, last: *Node, cancel: bool) enum { no, partly, wholly } {
    const e = node.edge;
    const l = &last.edge;
    if (!last.straight or l.dx != 0 or e.x != l.x) return .no;
    if (node.winding == last.winding) {
        if (e.lower_y == l.upper_y) {
            l.upper_y = e.upper_y;
            l.y = l.upper_y;
            return .partly;
        }
        if (near(e.upper_y, l.lower_y)) {
            l.lower_y = e.lower_y;
            return .partly;
        }
        return .no;
    }
    if (!cancel) return .no;
    if (near(e.upper_y, l.upper_y)) {
        if (near(e.lower_y, l.lower_y)) return .wholly;
        if (e.lower_y < l.lower_y) {
            l.upper_y = e.lower_y;
        } else {
            l.upper_y = l.lower_y;
            l.lower_y = e.lower_y;
            last.winding = node.winding;
        }
        l.y = l.upper_y;
        return .partly;
    }
    if (near(e.lower_y, l.lower_y)) {
        if (e.upper_y > l.upper_y) {
            l.lower_y = e.upper_y;
            return .partly;
        }
        l.lower_y = l.upper_y;
        l.upper_y = e.upper_y;
        l.y = l.upper_y;
        last.winding = node.winding;
        return .partly;
    }
    return .no;
}

fn near(a: Fixed, b: Fixed) bool {
    return @abs(a - b) < 0x100;
}

/// Cuts a curve at its highest or lowest point.
fn monotonic(src: [3]Point) [2]?[3]Point {
    const a = src[0].y;
    var b = src[1].y;
    const c = src[2].y;
    const ab = a - b;
    const bc = if (ab < 0) c - b else b - c;
    if (ab == 0 or bc < 0) {
        if (unitDivide(a - b, a - b - b + c)) |t| {
            var p01 = mix(src[0], src[1], t);
            var p12 = mix(src[1], src[2], t);
            const mid = mix(p01, p12, t);
            p01.y = mid.y;
            p12.y = mid.y;
            return .{ .{ src[0], p01, mid }, .{ mid, p12, src[2] } };
        }
        b = if (@abs(a - b) < @abs(b - c)) a else c;
    }
    return .{ .{ src[0], .{ .x = src[1].x, .y = b }, src[2] }, null };
}

fn mix(a: Point, b: Point, t: f32) Point {
    return .{ .x = a.x + (b.x - a.x) * t, .y = a.y + (b.y - a.y) * t };
}

fn unitDivide(numerator: f32, denominator: f32) ?f32 {
    const n = if (numerator < 0) -numerator else numerator;
    const d = if (numerator < 0) -denominator else denominator;
    if (d == 0 or n == 0 or n >= d) return null;
    const r = n / d;
    return if (std.math.isNan(r) or r == 0) null else r;
}

const Walker = struct {
    area: Bounds,
    pixels: []u8,
    pairs: []bool,
    masked: bool,
    find_crossings: bool,
    /// Sums of the parts of the current row, for shapes too large for a mask.
    sums: []u8,
    /// A list sorted by x of the edges in reach: the head is the first node and
    /// the tail the last.
    nodes: []Node,
    y: i32,
    /// Whether the current part may be written instead of added.
    direct: bool = false,

    fn link(self: *Walker, sorted: []const Node) void {
        const tail = self.nodes.len - 1;
        self.nodes[0] = .{ .edge = .{
            .x = fromInt(self.area.x0 - 1),
            .dx = 0,
            .upper_x = fromInt(self.area.x0),
            .y = -aa_edge.max_fixed,
            .upper_y = -aa_edge.max_fixed,
            .lower_y = -aa_edge.max_fixed,
            .dy = aa_edge.max_fixed,
        } };
        @memcpy(self.nodes[1..tail], sorted);
        self.nodes[tail] = .{ .edge = .tail };
        self.nodes[tail].edge.x = fromInt(self.area.x1);
        for (self.nodes, 0..) |*node, i| {
            node.prev = @intCast(i -| 1);
            node.next = @intCast(@min(i + 1, tail));
        }
    }

    fn run(self: *Walker) void {
        const nodes = self.nodes;
        // Rounding moves an edge a little past the box of the shape, which Skia only prevents in a mask.
        const drift = @intFromBool(!self.masked);
        const min_x = fromInt(self.area.x0 - drift);
        const max_x = fromInt(self.area.x1 + drift);
        const stop = fromInt(self.area.y1);
        var y = @max(nodes[nodes[0].next].edge.upper_y, fromInt(self.area.y0));
        var soonest: Soonest = .{ .after = y };
        var i = nodes[0].next;
        while (nodes[i].edge.upper_y <= y) {
            const next = nodes[i].next;
            const edge = &nodes[i].edge;
            // The path may start above the area. What ends there is left out,
            // and what does not may have changed places.
            while (edge.lower_y <= y and edge.advance()) {}
            if (edge.lower_y > y) {
                edge.goTo(y);
                soonest.offer(edge.lower_y);
                self.moveBack(i);
            } else self.remove(i);
            i = next;
        }
        soonest.offer(nodes[i].edge.upper_y);

        while (y < stop) {
            var next_y = @min(soonest.y, aa_edge.ceilFixed(y + 1));
            var shift: u5 = 0;
            if ((next_y - y) & (one >> 2) != 0) {
                shift = 2;
                next_y = y + (one >> 2);
            } else if ((next_y - y) & (one >> 1) != 0) {
                shift = 1;
                next_y = y + (one >> 1);
            }
            const full = partOf(255, next_y - y);
            soonest = .{ .after = next_y };
            self.begin(floorInt(y));

            var winding: i32 = 0;
            var left: Fixed = min_x;
            var left_dy: Fixed = 0;
            var left_node: u32 = 0;
            var previous_x = nodes[0].edge.x;
            var previous_right = floorInt(min_x);
            i = nodes[0].next;
            while (nodes[i].edge.upper_y <= y) {
                const node = &nodes[i];
                const inside = winding != 0;
                winding += node.winding;
                if (inside and winding == 0) {
                    const right = @min(max_x, node.edge.x);
                    step(&node.edge, next_y, shift);
                    const next_left = nodes[left_node].edge.x;
                    self.direct = full == 255 and
                        previous_right <= floorInt(left) and previous_right <= floorInt(next_left) and
                        !self.touching(i, node.next, next_y);
                    trapezoid.draw(self, .{
                        .ul = left,
                        .ur = right,
                        .ll = @max(min_x, next_left),
                        .lr = @min(max_x, node.edge.x),
                        .left_dy = left_dy,
                        .right_dy = node.edge.dy,
                        .full = full,
                    });
                    previous_right = aa_edge.ceilInt(@max(right, node.edge.x));
                } else {
                    if (!inside and winding != 0) {
                        left = @max(node.edge.x, min_x);
                        left_dy = node.edge.dy;
                        left_node = i;
                    }
                    step(&node.edge, next_y, shift);
                }

                const next = node.next;
                while (node.edge.lower_y <= next_y and node.edge.curve.count > 0) {
                    // The next line starts where this one is, so that the list stays sorted.
                    node.edge.curve.snapped_x = node.edge.x;
                    node.edge.curve.snapped_y = node.edge.y;
                    if (!node.edge.advance()) break;
                }
                if (node.edge.lower_y <= next_y) {
                    self.remove(i);
                } else {
                    soonest.offer(node.edge.lower_y);
                    if (node.edge.x < previous_x) self.moveBack(i) else previous_x = node.edge.x;
                    if (self.find_crossings and self.crossesPrevious(i)) soonest.offer(next_y + (one >> 2));
                }
                i = next;
            }
            if (winding != 0) {
                self.direct = full == 255 and !self.touching(nodes[left_node].prev, left_node, next_y);
                trapezoid.draw(self, .{
                    .ul = left,
                    .ur = max_x,
                    .ll = @max(min_x, nodes[left_node].edge.x),
                    .lr = max_x,
                    .left_dy = left_dy,
                    .right_dy = 0,
                    .full = full,
                });
            }
            y = next_y;
            self.insertFrom(i, y, &soonest);
        }
    }

    const Soonest = struct {
        after: Fixed,
        y: Fixed = aa_edge.max_fixed,

        fn offer(self: *Soonest, y: Fixed) void {
            if (y > self.after) self.y = @min(self.y, y);
        }
    };

    fn step(edge: *Edge, y: Fixed, shift: u5) void {
        edge.y = y;
        edge.x +|= edge.dx >> shift;
    }

    /// Whether two edges come within a pixel of each other in this row.
    fn touching(self: *const Walker, a: u32, b: u32, lower_y: Fixed) bool {
        const next = &self.nodes[b].edge;
        return next.upper_y < lower_y and self.nodes[a].edge.x +| one >= next.x -| @as(Fixed, @intCast(@min(@abs(next.dx), aa_edge.max_fixed)));
    }

    fn crossesPrevious(self: *const Walker, i: u32) bool {
        const p = self.nodes[i].prev;
        return p != 0 and self.crosses(p, i);
    }

    fn crosses(self: *const Walker, a: u32, b: u32) bool {
        const ea = &self.nodes[a].edge;
        const eb = &self.nodes[b].edge;
        return ea.x +| ea.dx > eb.x +| eb.dx;
    }

    fn remove(self: *Walker, i: u32) void {
        const node = self.nodes[i];
        self.nodes[node.prev].next = node.next;
        self.nodes[node.next].prev = node.prev;
    }

    fn insertAfter(self: *Walker, i: u32, after: u32) void {
        const next = self.nodes[after].next;
        self.nodes[i].prev = after;
        self.nodes[i].next = next;
        self.nodes[after].next = i;
        self.nodes[next].prev = i;
    }

    /// The last node from `i` back that is not right of `x`.
    fn notRightOf(self: *const Walker, i: u32, x: Fixed) u32 {
        var at = i;
        while (at != 0 and self.nodes[at].edge.x > x) at = self.nodes[at].prev;
        return at;
    }

    fn moveBack(self: *Walker, i: u32) void {
        const after = self.notRightOf(self.nodes[i].prev, self.nodes[i].edge.x);
        if (after == self.nodes[i].prev) return;
        self.remove(i);
        self.insertAfter(i, after);
    }

    /// Sorts in the edges that start at `y`, from `first` on.
    fn insertFrom(self: *Walker, first: u32, y: Fixed, soonest: *Soonest) void {
        const nodes = self.nodes;
        var i = first;
        const unsorted = nodes[nodes[first].prev].edge.x > nodes[first].edge.x;
        while (nodes[i].edge.upper_y <= y) {
            const next = nodes[i].next;
            self.moveBack(i);
            if (self.crossesPrevious(i)) soonest.offer(y + (one >> 2));
            const following = nodes[i].next;
            if (unsorted and following != nodes.len - 1 and self.crosses(i, following)) soonest.offer(y + (one >> 2));
            soonest.offer(nodes[i].edge.lower_y);
            i = next;
        }
        soonest.offer(nodes[i].edge.upper_y);
    }

    fn begin(self: *Walker, y: i32) void {
        if (y != self.y) self.flush();
        self.y = y;
    }

    fn line(self: *Walker) []u8 {
        if (self.y < self.area.y0 or self.y >= self.area.y1) return &.{};
        const w = self.area.width();
        return self.pixels[@as(usize, @intCast(self.y - self.area.y0)) * w ..][0..w];
    }

    fn flush(self: *Walker) void {
        if (self.masked) return;
        const row = self.line();
        for (row, self.sums[0..row.len]) |*out, sum| {
            const a: u32 = snapped(sum);
            out.* = @intCast(a + out.* - (a * out.* + 127) / 255);
        }
        @memset(self.sums, 0);
    }

    fn put(self: *Walker, x: i32, alpha: u8, add: bool) void {
        if (x < self.area.x0 or x >= self.area.x1) return;
        const at: usize = @intCast(x - self.area.x0);
        const target = if (self.masked or !add) self.line() else self.sums;
        if (at >= target.len) return;
        target[at] = if (add) target[at] +| alpha else alpha;
    }

    pub fn single(self: *Walker, x: i32, alpha: u8, full: u8) void {
        if (self.direct) return self.put(x, alpha, false);
        self.put(x, trapezoid.scaledBy(alpha, full), true);
    }

    pub fn pair(self: *Walker, x: i32, a: u8, b: u8, _: u8) void {
        self.put(x, a, self.masked or !self.direct);
        self.put(x + 1, b, self.masked or !self.direct);
        if (self.masked or !self.direct or self.pairs.len == 0 or self.y < self.area.y0 or self.y >= self.area.y1) return;
        const row = self.pairs[@as(usize, @intCast(self.y - self.area.y0)) * self.area.width() ..][0..self.area.width()];
        for ([_]i32{ x, x + 1 }) |cell| if (cell >= self.area.x0 and cell < self.area.x1) {
            row[@intCast(cell - self.area.x0)] = true;
        };
    }

    pub fn covered(self: *Walker, x0: i32, x1: i32, full: u8) void {
        var x = @max(x0, self.area.x0);
        const end = @min(x1, self.area.x1);
        while (x < end) : (x += 1) self.put(x, full, self.masked or !self.direct);
    }

    pub fn cells(self: *Walker, start: i32, alphas: []const u8, _: u8) void {
        for (alphas, 0..) |a, i| self.put(start + @as(i32, @intCast(i)), a, self.masked or !self.direct);
    }
};

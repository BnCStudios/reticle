//! Where one page ends and the next one starts.

const std = @import("std");

/// What must not be cut, from top to bottom.
pub const Whole = struct {
    top: f32,
    bottom: f32,

    fn above(_: void, a: Whole, b: Whole) bool {
        return a.top < b.top;
    }
};

pub const Pages = struct {
    /// Where each page starts, and where the last one ends.
    edges: []const f32,
    /// Whether there was more than that.
    truncated: bool,

    pub fn count(self: Pages) usize {
        return self.edges.len - 1;
    }

    /// The page that shows what is at `y`.
    pub fn at(self: Pages, y: f32) usize {
        var page: usize = 0;
        var after = self.count();
        while (after - page > 1) {
            const middle = page + (after - page) / 2;
            if (y >= self.edges[middle]) page = middle else after = middle;
        }
        return page;
    }
};

/// A page never becomes shorter than this part of its height, so what is cut then has to be.
const least = 0.5;

/// Sorts `wholes`. Pages end at whole pixels if `page_height` is one. The caller frees `edges`.
pub fn find(gpa: std.mem.Allocator, height: f32, page_height: f32, max_pages: usize, wholes: []Whole) error{OutOfMemory}!Pages {
    std.mem.sort(Whole, wholes, {}, Whole.above);
    var edges: std.ArrayList(f32) = .empty;
    errdefer edges.deinit(gpa);
    try edges.append(gpa, 0);
    var top: f32 = 0;
    var next: usize = 0;
    while (edges.items.len <= max_pages) {
        var edge = top + page_height;
        // What reaches a hair further, as sizes in layout do, is no reason for a page.
        if (edge + 0.5 >= height) {
            try edges.append(gpa, edge);
            return .{ .edges = try edges.toOwnedSlice(gpa), .truncated = false };
        }
        while (next < wholes.len and wholes[next].top < edge) next += 1;
        var i = next;
        while (i > 0) {
            i -= 1;
            const whole = wholes[i];
            if (whole.top <= top + page_height * least) break;
            if (whole.bottom > edge and whole.bottom - whole.top <= page_height) edge = @min(edge, @floor(whole.top));
        }
        // Far down, numbers are coarse.
        top = if (edge > top) edge else std.math.nextAfter(f32, top, std.math.inf(f32));
        try edges.append(gpa, top);
    }
    return .{ .edges = try edges.toOwnedSlice(gpa), .truncated = true };
}

test find {
    const gpa = std.testing.allocator;
    var wholes = [_]Whole{
        .{ .top = 210, .bottom = 230 },
        .{ .top = 95, .bottom = 105 },
        .{ .top = 90, .bottom = 96 },
        .{ .top = 20, .bottom = 300 },
        .{ .top = 105, .bottom = 115 },
    };
    const pages = try find(gpa, 260, 100, 10, &wholes);
    defer gpa.free(pages.edges);
    // The line at 95 goes on, and the one beside it that it overlaps does too.
    try std.testing.expectEqualSlices(f32, &.{ 0, 90, 190, 290 }, pages.edges);
    try std.testing.expect(!pages.truncated);
    try std.testing.expectEqual(0, pages.at(-5));
    try std.testing.expectEqual(1, pages.at(90));
    try std.testing.expectEqual(2, pages.at(900));

    const cut = try find(gpa, 1000, 100, 3, &.{});
    defer gpa.free(cut.edges);
    try std.testing.expectEqualSlices(f32, &.{ 0, 100, 200, 300 }, cut.edges);
    try std.testing.expect(cut.truncated);
}

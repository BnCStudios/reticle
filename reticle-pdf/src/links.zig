//! The links of a page: where they are, and where they lead.

const std = @import("std");
const html = @import("html");
const layout = @import("layout");
const render = @import("render");

const Allocator = std.mem.Allocator;
const Rect = layout.Rect;

pub const Target = union(enum) {
    /// The whole address.
    address: []const u8,
    /// The name of a place in the same document. Empty for its start.
    place: []const u8,
};

/// Knows what an address on the page stands for.
pub const Resolver = struct {
    ctx: *anyopaque,
    /// Null for one that leads nowhere. The answer has to live in `arena` or as long as the page.
    resolve: *const fn (ctx: *anyopaque, arena: Allocator, href: []const u8) anyerror!?Target,
};

/// What no document nests as deep.
const max_depth = 1024;

/// The link that a box belongs to.
pub fn of(page: *const render.PageContext, box: layout.NodeId) ?html.tree.NodeId {
    var node = page.domNodeOf(box);
    for (0..max_depth) |_| {
        if (node >= page.doc.nodes.items.len) return null;
        if (std.ascii.eqlIgnoreCase(page.doc.nodes.items[node].tag, "a") and page.doc.getAttr(node, "href") != null) return node;
        node = page.doc.nodes.items[node].parent;
    }
    return null;
}

/// Only what a reader may open without harm.
pub fn isAllowed(address: []const u8) bool {
    if (address.len > 8192) return false;
    for ([_][]const u8{ "http://", "https://", "mailto:", "tel:" }) |start| {
        if (std.ascii.startsWithIgnoreCase(address, start)) return true;
    }
    return false;
}

/// As a text of the file, where an address has only plain letters.
pub fn appendAddress(gpa: Allocator, out: *std.ArrayList(u8), address: []const u8) error{OutOfMemory}!void {
    try out.append(gpa, '(');
    for (address) |c| switch (c) {
        '(', ')', '\\' => try out.appendSlice(gpa, &.{ '\\', c }),
        0...' ', 0x7F...0xFF => try out.print(gpa, "%{X:0>2}", .{c}),
        else => try out.append(gpa, c),
    };
    try out.append(gpa, ')');
}

pub const Area = struct { link: html.tree.NodeId, rect: Rect };

/// How many of the last parts another one can belong to.
const max_near = 256;

/// Adds a part of a link. Parts that touch on one line are one.
pub fn add(gpa: Allocator, areas: *std.ArrayList(Area), link: html.tree.NodeId, rect: Rect) error{OutOfMemory}!void {
    // Boxes come before texts, so the part beside this one can be further back.
    var i = areas.items.len;
    while (i > areas.items.len -| max_near) {
        i -= 1;
        const last = &areas.items[i];
        const before = last.rect;
        const shared = @min(before.y + before.h, rect.y + rect.h) - @max(before.y, rect.y);
        const apart = @max(before.x, rect.x) - @min(before.x + before.w, rect.x + rect.w);
        if (last.link == link and shared > @min(before.h, rect.h) / 2 and apart < @max(before.h, rect.h)) {
            const x = @min(before.x, rect.x);
            const y = @min(before.y, rect.y);
            last.rect = .{
                .x = x,
                .y = y,
                .w = @max(before.x + before.w, rect.x + rect.w) - x,
                .h = @max(before.y + before.h, rect.y + rect.h) - y,
            };
            return;
        }
    }
    try areas.append(gpa, .{ .link = link, .rect = rect });
}

test appendAddress {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try appendAddress(gpa, &out, "https://a.example/(b)\\\n\u{e9}");
    try std.testing.expectEqualStrings("(https://a.example/\\(b\\)\\\\%0A%C3%A9)", out.items);
    try std.testing.expect(isAllowed("HTTPS://a.example/"));
    try std.testing.expect(!isAllowed("javascript:alert(1)"));
    try std.testing.expect(!isAllowed("file:///etc/passwd"));
}

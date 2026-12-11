const std = @import("std");
const collector = @import("steps_grid_collector.zig");

pub const max_sections: usize = 24;
pub const max_links: usize = 256;
pub const max_visible_boxes: usize = 96;

pub const Error = error{
    MalformedNav,
    CapacityExceeded,
    InvalidGeometry,
    GeometryOverflow,
};

pub const Rect64 = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const LinkEntry = struct {
    section_index: u8 = 0,
    depth: u8 = 0,
    li_node: u16 = 0,
    anchor_node: u16 = 0,
    text_node: u16 = 0,
};

pub const Section = struct {
    div_node: u16 = 0,
    heading_node: u16 = 0,
    heading_text: u16 = 0,
    list_node: u16 = 0,
    first_link: u16 = 0,
    link_count: u16 = 0,
};

pub const NavTree = struct {
    nav_node: u16,
    subtree_end: u16,
    section_count: u8 = 0,
    sections: [max_sections]Section = @splat(.{}),
    link_count: u16 = 0,
    links: [max_links]LinkEntry = @splat(.{}),
};

pub const Spec = struct {
    width_64: u32,
    section_gap_64: u32,
    heading_gap_64: u32,
    heading_block_64: u32,
    item_gap_64: u32,
    item_block_64: u32,
    rail_width_64: u32,
    link_pad_left_64: u32,
    nested_pad_left_64: u32,
    scroll_y_64: u32,
    viewport_h_64: u32,
};

pub const BoxKind = enum {
    heading,
    rail,
    link,
};

pub const VisibleBox = struct {
    kind: BoxKind,
    source_node: u16,
    text_node: u16 = 0,
    section_index: u8,
    link_index: u16 = 0,
    rect: Rect64,
};

pub const Layout = struct {
    scroll_height_64: u32 = 0,
    visible_count: usize = 0,
    visible: [max_visible_boxes]VisibleBox = undefined,

    fn push(self: *Layout, item: VisibleBox) Error!void {
        if (self.visible_count >= max_visible_boxes) return error.CapacityExceeded;
        self.visible[self.visible_count] = item;
        self.visible_count += 1;
    }
};

fn addU32(a: u32, b: u32) Error!u32 {
    return std.math.add(u32, a, b) catch error.GeometryOverflow;
}

fn isWhitespace(s: []const u8) bool {
    for (s) |b| if (!std.ascii.isWhitespace(b)) return false;
    return true;
}

fn eqTag(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn findSubtreeEnd(nodes: []const collector.Node, root: usize) usize {
    var idx = root + 1;
    while (idx < nodes.len) : (idx += 1) {
        var cur = nodes[idx].parent;
        var inside = false;
        var depth: usize = 0;
        while (cur) |p| : (depth += 1) {
            if (p == root) {
                inside = true;
                break;
            }
            if (p < root or depth > 64) break;
            cur = nodes[p].parent;
        }
        if (!inside) break;
    }
    return idx - 1;
}

fn appendListLinks(
    nodes: []const collector.Node,
    ul_node: usize,
    section_index: u8,
    depth: u8,
    out: *NavTree,
) Error!void {
    const ul_end = findSubtreeEnd(nodes, ul_node);
    for (ul_node + 1 .. ul_end + 1) |li| {
        if (nodes[li].parent != @as(u16, @intCast(ul_node))) continue;
        if (nodes[li].kind == .text) {
            if (!isWhitespace(nodes[li].value)) return error.MalformedNav;
            continue;
        }
        if (nodes[li].kind != .element or !eqTag(nodes[li].value, "li")) return error.MalformedNav;

        const li_end = findSubtreeEnd(nodes, li);
        var anchor: u16 = 0;
        var text_node: u16 = 0;
        var nested_ul: u16 = 0;
        for (li + 1 .. li_end + 1) |k| {
            if (nodes[k].parent == @as(u16, @intCast(li))) {
                if (nodes[k].kind == .element and eqTag(nodes[k].value, "a")) {
                    if (anchor != 0) return error.MalformedNav;
                    anchor = @intCast(k);
                } else if (nodes[k].kind == .element and eqTag(nodes[k].value, "ul")) {
                    if (depth != 0 or nested_ul != 0) return error.MalformedNav;
                    nested_ul = @intCast(k);
                } else if (nodes[k].kind != .text or !isWhitespace(nodes[k].value)) {
                    return error.MalformedNav;
                }
            } else if (anchor != 0 and nodes[k].parent == anchor) {
                if (nodes[k].kind == .text and !isWhitespace(nodes[k].value)) {
                    if (text_node != 0) return error.MalformedNav;
                    text_node = @intCast(k);
                }
            }
        }
        if (anchor == 0 or text_node == 0) return error.MalformedNav;
        if (out.link_count >= max_links) return error.CapacityExceeded;
        out.links[out.link_count] = .{
            .section_index = section_index,
            .depth = depth,
            .li_node = @intCast(li),
            .anchor_node = anchor,
            .text_node = text_node,
        };
        out.link_count += 1;

        if (nested_ul != 0) {
            const sub_end = findSubtreeEnd(nodes, nested_ul);
            for (@as(usize, nested_ul) + 1 .. sub_end + 1) |sub_li| {
                if (nodes[sub_li].parent != nested_ul) continue;
                if (nodes[sub_li].kind != .element or !eqTag(nodes[sub_li].value, "li")) continue;
                const sub_li_end = findSubtreeEnd(nodes, sub_li);
                var sub_a: u16 = 0;
                var sub_t: u16 = 0;
                for (sub_li + 1 .. sub_li_end + 1) |m| {
                    if (nodes[m].parent == @as(u16, @intCast(sub_li)) and nodes[m].kind == .element and eqTag(nodes[m].value, "a")) {
                        if (sub_a != 0) return error.MalformedNav;
                        sub_a = @intCast(m);
                    } else if (sub_a != 0 and nodes[m].parent == sub_a and nodes[m].kind == .text and !isWhitespace(nodes[m].value)) {
                        if (sub_t != 0) return error.MalformedNav;
                        sub_t = @intCast(m);
                    }
                }
                if (sub_a == 0 or sub_t == 0) return error.MalformedNav;
                if (out.link_count >= max_links) return error.CapacityExceeded;
                out.links[out.link_count] = .{
                    .section_index = section_index,
                    .depth = 1,
                    .li_node = @intCast(sub_li),
                    .anchor_node = sub_a,
                    .text_node = sub_t,
                };
                out.link_count += 1;
            }
        }
    }
}

pub fn collect(nodes: []const collector.Node, nav_node: u16) Error!NavTree {
    if (@as(usize, nav_node) >= nodes.len) return error.MalformedNav;
    if (nodes[nav_node].kind != .element or !eqTag(nodes[nav_node].value, "nav")) return error.MalformedNav;

    const nav_end = findSubtreeEnd(nodes, nav_node);
    var out: NavTree = .{
        .nav_node = nav_node,
        .subtree_end = @intCast(nav_end),
    };

    for (@as(usize, nav_node) + 1 .. nav_end + 1) |div_i| {
        if (nodes[div_i].parent != nav_node) continue;
        if (nodes[div_i].kind == .text) {
            if (!isWhitespace(nodes[div_i].value)) return error.MalformedNav;
            continue;
        }
        if (nodes[div_i].kind != .element or !eqTag(nodes[div_i].value, "div")) return error.MalformedNav;
        if (out.section_count >= max_sections) return error.CapacityExceeded;

        const sec_idx = out.section_count;
        var sec: Section = .{
            .div_node = @intCast(div_i),
            .first_link = out.link_count,
        };
        const div_end = findSubtreeEnd(nodes, div_i);
        for (div_i + 1 .. div_end + 1) |k| {
            if (nodes[k].parent == @as(u16, @intCast(div_i))) {
                if (nodes[k].kind == .element and eqTag(nodes[k].value, "h3")) {
                    if (sec.heading_node != 0) return error.MalformedNav;
                    sec.heading_node = @intCast(k);
                } else if (nodes[k].kind == .element and eqTag(nodes[k].value, "ul")) {
                    if (sec.list_node != 0) return error.MalformedNav;
                    sec.list_node = @intCast(k);
                } else if (nodes[k].kind != .text or !isWhitespace(nodes[k].value)) {
                    return error.MalformedNav;
                }
            } else if (sec.heading_node != 0 and nodes[k].parent == sec.heading_node) {
                if (nodes[k].kind == .text and !isWhitespace(nodes[k].value)) {
                    if (sec.heading_text != 0) return error.MalformedNav;
                    sec.heading_text = @intCast(k);
                }
            }
        }
        if (sec.heading_node == 0 or sec.heading_text == 0 or sec.list_node == 0) return error.MalformedNav;
        try appendListLinks(nodes, sec.list_node, sec_idx, 0, &out);
        sec.link_count = out.link_count - sec.first_link;
        if (sec.link_count == 0) return error.MalformedNav;
        out.sections[sec_idx] = sec;
        out.section_count += 1;
    }

    if (out.section_count == 0) return error.MalformedNav;
    return out;
}

pub fn measureVisible(origin_x_64: u32, origin_y_64: u32, tree: *const NavTree, spec: Spec, out: *Layout) Error!void {
    if (tree.section_count == 0 or tree.section_count > max_sections) return error.MalformedNav;
    if (spec.width_64 == 0 or spec.heading_block_64 == 0 or spec.item_block_64 == 0 or spec.viewport_h_64 == 0)
        return error.InvalidGeometry;
    if (spec.link_pad_left_64 >= spec.width_64 or spec.nested_pad_left_64 >= spec.width_64)
        return error.InvalidGeometry;

    const view_top = spec.scroll_y_64;
    const view_bot = try addU32(spec.scroll_y_64, spec.viewport_h_64);
    out.* = .{};

    var y: u32 = 0;
    for (tree.sections[0..tree.section_count], 0..) |sec, si| {
        if (si > 0) y = try addU32(y, spec.section_gap_64);
        const head_top = y;
        const head_bot = try addU32(y, spec.heading_block_64);
        if (head_bot > view_top and head_top < view_bot) {
            try out.push(.{
                .kind = .heading,
                .source_node = sec.heading_node,
                .text_node = sec.heading_text,
                .section_index = @intCast(si),
                .rect = .{
                    .x = origin_x_64,
                    .y = try addU32(origin_y_64, head_top - view_top),
                    .w = spec.width_64,
                    .h = spec.heading_block_64,
                },
            });
        }
        y = try addU32(head_bot, spec.heading_gap_64);

        const rail_top = y;
        const first: usize = sec.first_link;
        const count: usize = sec.link_count;
        for (0..count) |offset| {
            if (offset > 0) y = try addU32(y, spec.item_gap_64);
            const li_idx = first + offset;
            const entry = tree.links[li_idx];
            const item_top = y;
            const item_bot = try addU32(y, spec.item_block_64);
            if (item_bot > view_top and item_top < view_bot) {
                const pad = if (entry.depth == 0) spec.link_pad_left_64 else spec.nested_pad_left_64;
                try out.push(.{
                    .kind = .link,
                    .source_node = entry.anchor_node,
                    .text_node = entry.text_node,
                    .section_index = @intCast(si),
                    .link_index = @intCast(li_idx),
                    .rect = .{
                        .x = try addU32(origin_x_64, pad),
                        .y = try addU32(origin_y_64, item_top - view_top),
                        .w = spec.width_64 - pad,
                        .h = spec.item_block_64,
                    },
                });
            }
            y = item_bot;
        }
        const rail_bot = y;
        if (spec.rail_width_64 > 0 and rail_bot > view_top and rail_top < view_bot) {
            const clip_top = @max(rail_top, view_top);
            const clip_bot = @min(rail_bot, view_bot);
            try out.push(.{
                .kind = .rail,
                .source_node = sec.list_node,
                .section_index = @intCast(si),
                .rect = .{
                    .x = origin_x_64,
                    .y = try addU32(origin_y_64, clip_top - view_top),
                    .w = spec.rail_width_64,
                    .h = clip_bot - clip_top,
                },
            });
        }
    }
    out.scroll_height_64 = y;
}

test "sidebar nav collects nested links and clips visible viewport boxes" {
    const p: u32 = 64;
    const nodes = [_]collector.Node{
        .{ .kind = .element, .parent = null, .value = "nav" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 1, .value = "h3" },
        .{ .kind = .text, .parent = 2, .value = "Getting started" },
        .{ .kind = .element, .parent = 1, .value = "ul" },
        .{ .kind = .element, .parent = 4, .value = "li" },
        .{ .kind = .element, .parent = 5, .value = "a" },
        .{ .kind = .text, .parent = 6, .value = "Installation" },
        .{ .kind = .element, .parent = 5, .value = "ul" },
        .{ .kind = .element, .parent = 8, .value = "li" },
        .{ .kind = .element, .parent = 9, .value = "a" },
        .{ .kind = .text, .parent = 10, .value = "Using Vite" },
        .{ .kind = .element, .parent = 4, .value = "li" },
        .{ .kind = .element, .parent = 12, .value = "a" },
        .{ .kind = .text, .parent = 13, .value = "Editor setup" },
    };
    const tree = try collect(&nodes, 0);
    try std.testing.expectEqual(@as(u8, 1), tree.section_count);
    try std.testing.expectEqual(@as(u16, 3), tree.link_count);
    try std.testing.expectEqual(@as(u8, 1), tree.links[1].depth);

    var lay: Layout = undefined;
    try measureVisible(24 * p, 81 * p, &tree, .{
        .width_64 = 240 * p,
        .section_gap_64 = 32 * p,
        .heading_gap_64 = 12 * p,
        .heading_block_64 = 24 * p,
        .item_gap_64 = 8 * p,
        .item_block_64 = 24 * p,
        .rail_width_64 = 1 * p,
        .link_pad_left_64 = 16 * p,
        .nested_pad_left_64 = 32 * p,
        .scroll_y_64 = 0,
        .viewport_h_64 = 695 * p,
    }, &lay);
    try std.testing.expectEqual(@as(usize, 5), lay.visible_count);
    try std.testing.expectEqual(124 * p, lay.scroll_height_64);
}

test "sidebar nav refuses non-nav root or empty section" {
    const bad = [_]collector.Node{
        .{ .kind = .element, .parent = null, .value = "div" },
    };
    try std.testing.expectError(error.MalformedNav, collect(&bad, 0));
}

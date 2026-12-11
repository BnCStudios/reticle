const std = @import("std");
const collector = @import("steps_grid_collector.zig");

pub const max_columns: usize = 4;
pub const max_links_per_col: usize = 8;

pub const Error = error{
    MalformedFooter,
    InvalidGeometry,
    GeometryOverflow,
};

pub const Rect64 = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const LinkItem = struct {
    li_node: u16 = 0,
    anchor_node: u16 = 0,
    text_node: u16 = 0,
};

pub const Column = struct {
    box_node: u16 = 0,
    heading_node: u16 = 0,
    heading_text: u16 = 0,
    list_node: u16 = 0,
    link_count: u8 = 0,
    links: [max_links_per_col]LinkItem = @splat(.{}),
};

pub const DesktopFooter = struct {
    footer_node: u16,
    desktop_grid: u16,
    subtree_end: u16,
    col_count: u8,
    columns: [max_columns]Column = @splat(.{}),
};

pub const Spec = struct {
    width_64: u32,
    max_width_64: u32,
    col_gap_64: u32,
    col_pad_top_64: u32,
    col_pad_bottom_64: u32,
    col_pad_left_64: u32,
    heading_block_64: u32,
    list_mt_64: u32,
    link_block_64: u32,
    link_gap_64: u32,
};

pub const ColumnLayout = struct {
    box: Rect64,
    heading: Rect64,
    link_count: u8 = 0,
    links: [max_links_per_col]Rect64 = undefined,
};

pub const Layout = struct {
    total_height_64: u32,
    grid_rect: Rect64,
    col_count: u8,
    columns: [max_columns]ColumnLayout = undefined,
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

pub fn collectDesktop(nodes: []const collector.Node, footer_node: u16, desktop_grid: u16) Error!DesktopFooter {
    if (@as(usize, footer_node) >= nodes.len or @as(usize, desktop_grid) >= nodes.len) return error.MalformedFooter;
    if (nodes[footer_node].kind != .element or !eqTag(nodes[footer_node].value, "footer")) return error.MalformedFooter;
    if (nodes[desktop_grid].kind != .element or !eqTag(nodes[desktop_grid].value, "div")) return error.MalformedFooter;
    if (nodes[desktop_grid].parent != footer_node) return error.MalformedFooter;

    const footer_end = findSubtreeEnd(nodes, footer_node);
    const grid_end = findSubtreeEnd(nodes, desktop_grid);
    var out: DesktopFooter = .{
        .footer_node = footer_node,
        .desktop_grid = desktop_grid,
        .subtree_end = @intCast(footer_end),
        .col_count = 0,
    };

    for (@as(usize, desktop_grid) + 1 .. grid_end + 1) |ci| {
        if (nodes[ci].parent != desktop_grid) continue;
        if (nodes[ci].kind == .text) {
            if (!isWhitespace(nodes[ci].value)) return error.MalformedFooter;
            continue;
        }
        if (nodes[ci].kind != .element or !eqTag(nodes[ci].value, "div")) return error.MalformedFooter;
        if (out.col_count >= max_columns) return error.MalformedFooter;

        var col: Column = .{ .box_node = @intCast(ci) };
        const col_end = findSubtreeEnd(nodes, ci);
        for (ci + 1 .. col_end + 1) |k| {
            if (nodes[k].parent == @as(u16, @intCast(ci))) {
                if (nodes[k].kind == .element and eqTag(nodes[k].value, "h3")) {
                    if (col.heading_node != 0) return error.MalformedFooter;
                    col.heading_node = @intCast(k);
                } else if (nodes[k].kind == .element and eqTag(nodes[k].value, "ul")) {
                    if (col.list_node != 0) return error.MalformedFooter;
                    col.list_node = @intCast(k);
                } else if (nodes[k].kind != .text or !isWhitespace(nodes[k].value)) {
                    return error.MalformedFooter;
                }
            } else if (col.heading_node != 0 and nodes[k].parent == col.heading_node) {
                if (nodes[k].kind == .text and !isWhitespace(nodes[k].value)) {
                    if (col.heading_text != 0) return error.MalformedFooter;
                    col.heading_text = @intCast(k);
                }
            } else if (col.list_node != 0 and nodes[k].parent == col.list_node) {
                if (nodes[k].kind == .element and eqTag(nodes[k].value, "li")) {
                    if (col.link_count >= max_links_per_col) return error.MalformedFooter;
                    var item: LinkItem = .{ .li_node = @intCast(k) };
                    const li_end = findSubtreeEnd(nodes, k);
                    for (k + 1 .. li_end + 1) |m| {
                        if (nodes[m].parent == @as(u16, @intCast(k)) and nodes[m].kind == .element and eqTag(nodes[m].value, "a")) {
                            if (item.anchor_node != 0) return error.MalformedFooter;
                            item.anchor_node = @intCast(m);
                        } else if (item.anchor_node != 0 and nodes[m].parent == item.anchor_node and nodes[m].kind == .text and !isWhitespace(nodes[m].value)) {
                            if (item.text_node != 0) return error.MalformedFooter;
                            item.text_node = @intCast(m);
                        }
                    }
                    if (item.anchor_node == 0 or item.text_node == 0) return error.MalformedFooter;
                    col.links[col.link_count] = item;
                    col.link_count += 1;
                }
            }
        }
        if (col.heading_node == 0 or col.heading_text == 0 or col.list_node == 0 or col.link_count == 0)
            return error.MalformedFooter;
        out.columns[out.col_count] = col;
        out.col_count += 1;
    }

    if (out.col_count == 0) return error.MalformedFooter;
    return out;
}

pub fn measureLayout(origin_x_64: u32, origin_y_64: u32, footer: *const DesktopFooter, spec: Spec) Error!Layout {
    if (footer.col_count == 0 or footer.col_count > max_columns) return error.MalformedFooter;
    if (spec.width_64 == 0 or spec.heading_block_64 == 0 or spec.link_block_64 == 0) return error.InvalidGeometry;

    const used_w = if (spec.max_width_64 > 0) @min(spec.width_64, spec.max_width_64) else spec.width_64;
    const grid_x = try addU32(origin_x_64, (spec.width_64 - used_w) / 2);
    const n: u32 = footer.col_count;
    const total_gaps = try addU32(0, (n - 1) * spec.col_gap_64);
    if (total_gaps >= used_w) return error.InvalidGeometry;
    const col_w = (used_w - total_gaps) / n;
    if (spec.col_pad_left_64 >= col_w) return error.InvalidGeometry;

    var max_h: u32 = 0;
    var out: Layout = .{
        .total_height_64 = 0,
        .grid_rect = .{ .x = grid_x, .y = origin_y_64, .w = used_w, .h = 0 },
        .col_count = footer.col_count,
    };

    for (footer.columns[0..footer.col_count], 0..) |col, idx| {
        const cx = try addU32(grid_x, @as(u32, @intCast(idx)) * (col_w + spec.col_gap_64));
        const inner_x = try addU32(cx, spec.col_pad_left_64);
        const inner_w = col_w - spec.col_pad_left_64;
        const head_y = try addU32(origin_y_64, spec.col_pad_top_64);
        var y = try addU32(try addU32(head_y, spec.heading_block_64), spec.list_mt_64);

        out.columns[idx].heading = .{ .x = inner_x, .y = head_y, .w = inner_w, .h = spec.heading_block_64 };
        out.columns[idx].link_count = col.link_count;
        for (0..col.link_count) |li| {
            out.columns[idx].links[li] = .{ .x = inner_x, .y = y, .w = inner_w, .h = spec.link_block_64 };
            y = try addU32(y, spec.link_block_64);
            if (li + 1 < col.link_count) y = try addU32(y, spec.link_gap_64);
        }
        const col_h = try addU32(y - origin_y_64, spec.col_pad_bottom_64);
        if (col_h > max_h) max_h = col_h;
        out.columns[idx].box = .{ .x = cx, .y = origin_y_64, .w = col_w, .h = col_h };
    }

    for (0..footer.col_count) |idx| {
        out.columns[idx].box.h = max_h;
    }
    _ = try addU32(origin_y_64, max_h);
    out.total_height_64 = max_h;
    out.grid_rect.h = max_h;
    return out;
}

test "desktop footer collects 3 columns and computes equal-height tracks" {
    const p: u32 = 64;
    const nodes = [_]collector.Node{
        .{ .kind = .element, .parent = null, .value = "footer" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 2, .value = "div" },
        .{ .kind = .element, .parent = 3, .value = "h3" },
        .{ .kind = .text, .parent = 4, .value = "Tailwind CSS" },
        .{ .kind = .element, .parent = 3, .value = "ul" },
        .{ .kind = .element, .parent = 6, .value = "li" },
        .{ .kind = .element, .parent = 7, .value = "a" },
        .{ .kind = .text, .parent = 8, .value = "Documentation" },
        .{ .kind = .element, .parent = 6, .value = "li" },
        .{ .kind = .element, .parent = 10, .value = "a" },
        .{ .kind = .text, .parent = 11, .value = "Blog" },
        .{ .kind = .element, .parent = 2, .value = "div" },
        .{ .kind = .element, .parent = 13, .value = "h3" },
        .{ .kind = .text, .parent = 14, .value = "Community" },
        .{ .kind = .element, .parent = 13, .value = "ul" },
        .{ .kind = .element, .parent = 16, .value = "li" },
        .{ .kind = .element, .parent = 17, .value = "a" },
        .{ .kind = .text, .parent = 18, .value = "GitHub" },
    };
    const f = try collectDesktop(&nodes, 0, 2);
    try std.testing.expectEqual(@as(u8, 2), f.col_count);
    try std.testing.expectEqual(@as(u8, 2), f.columns[0].link_count);
    try std.testing.expectEqual(@as(u8, 1), f.columns[1].link_count);

    const lay = try measureLayout(100 * p, 2000 * p, &f, .{
        .width_64 = 960 * p,
        .max_width_64 = 960 * p,
        .col_gap_64 = 32 * p,
        .col_pad_top_64 = 40 * p,
        .col_pad_bottom_64 = 40 * p,
        .col_pad_left_64 = 8 * p,
        .heading_block_64 = 28 * p,
        .list_mt_64 = 16 * p,
        .link_block_64 = 28 * p,
        .link_gap_64 = 16 * p,
    });
    try std.testing.expectEqual(lay.columns[0].box.h, lay.columns[1].box.h);
    try std.testing.expectEqual(196 * p, lay.total_height_64);
}

test "desktop footer refuses non-footer root or empty columns" {
    const bad = [_]collector.Node{
        .{ .kind = .element, .parent = null, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
    };
    try std.testing.expectError(error.MalformedFooter, collectDesktop(&bad, 0, 1));
}

const std = @import("std");
const collector = @import("steps_grid_collector.zig");

pub const max_radio_options: usize = 4;

pub const Error = error{
    MalformedBottomBar,
    InvalidGeometry,
    GeometryOverflow,
};

pub const Rect64 = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const RadioOption = struct {
    span_node: u16 = 0,
    svg_node: u16 = 0,
};

pub const BottomBar = struct {
    row_node: u16,
    subtree_end: u16,
    flex_row: u16,
    radiogroup: u16,
    option_count: u8,
    options: [max_radio_options]RadioOption = @splat(.{}),
    copyright_row: u16,
    copyright_span: u16,
    policy_anchor: u16,
};

pub const Spec = struct {
    width_64: u32,
    max_width_64: u32,
    pad_x_64: u32,
    pad_top_64: u32,
    pad_bottom_64: u32,
    radio_pad_64: u32,
    radio_gap_64: u32,
    radio_icon_64: u32,
    copyright_w_64: u32,
    copyright_h_64: u32,
    row_gap_64: u32,
    adjacent_sm: bool,
};

pub const Layout = struct {
    total_height_64: u32,
    radiogroup_rect: Rect64,
    option_count: u8,
    option_rects: [max_radio_options]Rect64 = undefined,
    copyright_rect: Rect64,
};

fn addU32(a: u32, b: u32) Error!u32 {
    return std.math.add(u32, a, b) catch error.GeometryOverflow;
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

pub fn collect(nodes: []const collector.Node, row_node: u16, flex_row: u16) Error!BottomBar {
    if (@as(usize, row_node) >= nodes.len or @as(usize, flex_row) >= nodes.len) return error.MalformedBottomBar;
    if (nodes[row_node].kind != .element or !eqTag(nodes[row_node].value, "div")) return error.MalformedBottomBar;
    if (nodes[flex_row].kind != .element or !eqTag(nodes[flex_row].value, "div")) return error.MalformedBottomBar;

    const end = findSubtreeEnd(nodes, row_node);
    const flex_end = findSubtreeEnd(nodes, flex_row);
    var children: [2]u16 = undefined;
    var child_count: usize = 0;
    for (@as(usize, flex_row) + 1 .. flex_end + 1) |i| {
        if (nodes[i].parent != flex_row) continue;
        if (nodes[i].kind != .element or !eqTag(nodes[i].value, "div")) continue;
        if (child_count >= 2) return error.MalformedBottomBar;
        children[child_count] = @intCast(i);
        child_count += 1;
    }
    if (child_count != 2) return error.MalformedBottomBar;

    var out: BottomBar = .{
        .row_node = row_node,
        .subtree_end = @intCast(end),
        .flex_row = flex_row,
        .radiogroup = children[0],
        .option_count = 0,
        .copyright_row = children[1],
        .copyright_span = 0,
        .policy_anchor = 0,
    };

    const rg_end = findSubtreeEnd(nodes, children[0]);
    for (@as(usize, children[0]) + 1 .. rg_end + 1) |i| {
        if (nodes[i].parent != children[0]) continue;
        if (nodes[i].kind != .element or !eqTag(nodes[i].value, "span")) continue;
        if (out.option_count >= max_radio_options) return error.MalformedBottomBar;
        var svg: u16 = 0;
        const opt_end = findSubtreeEnd(nodes, i);
        for (i + 1 .. opt_end + 1) |k| {
            if (nodes[k].parent == @as(u16, @intCast(i)) and nodes[k].kind == .element and eqTag(nodes[k].value, "svg")) {
                if (svg != 0) return error.MalformedBottomBar;
                svg = @intCast(k);
            }
        }
        if (svg == 0) return error.MalformedBottomBar;
        out.options[out.option_count] = .{ .span_node = @intCast(i), .svg_node = svg };
        out.option_count += 1;
    }
    if (out.option_count == 0) return error.MalformedBottomBar;

    const cp_end = findSubtreeEnd(nodes, children[1]);
    for (@as(usize, children[1]) + 1 .. cp_end + 1) |i| {
        if (nodes[i].parent != children[1]) continue;
        if (nodes[i].kind == .element and eqTag(nodes[i].value, "span") and out.copyright_span == 0) {
            out.copyright_span = @intCast(i);
        } else if (nodes[i].kind == .element and eqTag(nodes[i].value, "a")) {
            if (out.policy_anchor != 0) return error.MalformedBottomBar;
            out.policy_anchor = @intCast(i);
        }
    }
    if (out.copyright_span == 0 or out.policy_anchor == 0) return error.MalformedBottomBar;
    return out;
}

pub fn measureLayout(origin_x_64: u32, origin_y_64: u32, bar: *const BottomBar, spec: Spec) Error!Layout {
    if (bar.option_count == 0 or bar.option_count > max_radio_options) return error.MalformedBottomBar;
    if (spec.width_64 == 0 or spec.radio_icon_64 == 0 or spec.copyright_w_64 == 0 or spec.copyright_h_64 == 0)
        return error.InvalidGeometry;
    const pad_x2 = try addU32(spec.pad_x_64, spec.pad_x_64);
    if (pad_x2 >= spec.width_64) return error.InvalidGeometry;
    const avail_w = spec.width_64 - pad_x2;
    const used_w = if (spec.max_width_64 > 0) @min(avail_w, spec.max_width_64) else avail_w;
    const inner_x = try addU32(try addU32(origin_x_64, spec.pad_x_64), (avail_w - used_w) / 2);
    const inner_y = try addU32(origin_y_64, spec.pad_top_64);

    const n: u32 = bar.option_count;
    const rg_w = try addU32(try addU32(spec.radio_pad_64 * 2, n * spec.radio_icon_64), (n - 1) * spec.radio_gap_64);
    const rg_h = try addU32(spec.radio_pad_64 * 2, spec.radio_icon_64);
    if (rg_w > used_w) return error.InvalidGeometry;

    var out: Layout = .{
        .total_height_64 = 0,
        .radiogroup_rect = .{ .x = inner_x, .y = inner_y, .w = rg_w, .h = rg_h },
        .option_count = bar.option_count,
        .copyright_rect = undefined,
    };

    if (spec.adjacent_sm) {
        const row_h = @max(rg_h, spec.copyright_h_64);
        if (try addU32(rg_w, spec.copyright_w_64) > used_w) return error.InvalidGeometry;
        out.radiogroup_rect.y = try addU32(inner_y, (row_h - rg_h) / 2);
        out.copyright_rect = .{
            .x = inner_x + used_w - spec.copyright_w_64,
            .y = try addU32(inner_y, (row_h - spec.copyright_h_64) / 2),
            .w = spec.copyright_w_64,
            .h = spec.copyright_h_64,
        };
        out.total_height_64 = try addU32(try addU32(spec.pad_top_64, row_h), spec.pad_bottom_64);
    } else {
        const cp_y = try addU32(try addU32(inner_y, rg_h), spec.row_gap_64);
        out.copyright_rect = .{
            .x = inner_x,
            .y = cp_y,
            .w = @min(used_w, spec.copyright_w_64),
            .h = spec.copyright_h_64,
        };
        out.total_height_64 = try addU32(try addU32(spec.pad_top_64, try addU32(rg_h, try addU32(spec.row_gap_64, spec.copyright_h_64))), spec.pad_bottom_64);
    }

    for (0..bar.option_count) |oi| {
        const ox = try addU32(try addU32(out.radiogroup_rect.x, spec.radio_pad_64), @as(u32, @intCast(oi)) * (spec.radio_icon_64 + spec.radio_gap_64));
        const oy = try addU32(out.radiogroup_rect.y, spec.radio_pad_64);
        out.option_rects[oi] = .{ .x = ox, .y = oy, .w = spec.radio_icon_64, .h = spec.radio_icon_64 };
    }
    _ = try addU32(origin_y_64, out.total_height_64);
    return out;
}

test "bottom bar collects 3-option theme radiogroup and copyright row" {
    const p: u32 = 64;
    const nodes = [_]collector.Node{
        .{ .kind = .element, .parent = null, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 1, .value = "div" },
        .{ .kind = .element, .parent = 2, .value = "div" },
        .{ .kind = .element, .parent = 3, .value = "span" },
        .{ .kind = .element, .parent = 4, .value = "svg" },
        .{ .kind = .element, .parent = 3, .value = "span" },
        .{ .kind = .element, .parent = 6, .value = "svg" },
        .{ .kind = .element, .parent = 3, .value = "span" },
        .{ .kind = .element, .parent = 8, .value = "svg" },
        .{ .kind = .element, .parent = 2, .value = "div" },
        .{ .kind = .element, .parent = 10, .value = "span" },
        .{ .kind = .element, .parent = 10, .value = "a" },
    };
    const bar = try collect(&nodes, 0, 2);
    try std.testing.expectEqual(@as(u8, 3), bar.option_count);
    try std.testing.expectEqual(@as(u16, 11), bar.copyright_span);
    try std.testing.expectEqual(@as(u16, 12), bar.policy_anchor);

    const lay = try measureLayout(100 * p, 2400 * p, &bar, .{
        .width_64 = 960 * p,
        .max_width_64 = 960 * p,
        .pad_x_64 = 8 * p,
        .pad_top_64 = 40 * p,
        .pad_bottom_64 = 96 * p,
        .radio_pad_64 = 3 * p,
        .radio_gap_64 = 2 * p,
        .radio_icon_64 = 28 * p,
        .copyright_w_64 = 320 * p,
        .copyright_h_64 = 24 * p,
        .row_gap_64 = 24 * p,
        .adjacent_sm = true,
    });
    try std.testing.expectEqual(34 * p, lay.radiogroup_rect.h);
    try std.testing.expectEqual(170 * p, lay.total_height_64);
    try std.testing.expect(lay.copyright_rect.x > lay.radiogroup_rect.x + lay.radiogroup_rect.w);
}

test "bottom bar refuses missing radiogroup options or malformed structure" {
    const bad = [_]collector.Node{
        .{ .kind = .element, .parent = null, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
    };
    try std.testing.expectError(error.MalformedBottomBar, collect(&bad, 0, 1));
}

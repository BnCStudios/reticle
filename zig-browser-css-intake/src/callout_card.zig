const std = @import("std");
const NativeNode = @import("dom").Node;

pub const Error = error{
    MalformedCallout,
    InvalidGeometry,
    GeometryOverflow,
};

pub const Rect64 = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const Card = struct {
    grid_node: u16,
    subtree_end: u16,
    icon_cell: u16,
    icon_svg: u16,
    prose_cell: u16,
    prose_span: u16,
    strong_elem: ?u16 = null,
    strong_text: ?u16 = null,
    body_text: u16,
    action_cell: u16,
    action_anchor: u16,
    action_text: u16,
};

pub const Spec = struct {
    width_64: u32,
    pad_64: u32,
    gap_x_64: u32,
    gap_y_64: u32,
    icon_w_64: u32,
    icon_h_64: u32,
    prose_block_64: u32,
    button_w_64: u32,
    button_h_64: u32,
    ring_spread_64: u32,
    adjacent_xl: bool,
};

pub const Layout = struct {
    total_height_64: u32,
    card_rect: Rect64,
    ring_outer_rect: Rect64,
    icon_rect: Rect64,
    prose_rect: Rect64,
    button_rect: Rect64,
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

fn findSubtreeEnd(nodes: anytype, root: usize) usize {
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
            if (p < root or p >= idx or depth > 64) break;
            cur = nodes[p].parent;
        }
        if (!inside) break;
    }
    return idx - 1;
}

/// Consume the actual DOM node fields directly. No Node-array projection or
/// altered indices are necessary. The returned IDs must not authorize ink
/// without the exact computed Cascade and measured geometry of this source.
pub fn collect(nodes: []const NativeNode, grid_node: u16) Error!Card {
    if (@as(usize, grid_node) >= nodes.len) return error.MalformedCallout;
    if (nodes[grid_node].kind != .element or !eqTag(nodes[grid_node].value, "div")) return error.MalformedCallout;

    const end = findSubtreeEnd(nodes, grid_node);
    var cells: [3]u16 = undefined;
    var cell_count: usize = 0;
    for (@as(usize, grid_node) + 1..end + 1) |i| {
        if (nodes[i].parent != grid_node) continue;
        if (nodes[i].kind == .text) {
            if (!isWhitespace(nodes[i].value)) return error.MalformedCallout;
            continue;
        }
        if (nodes[i].kind != .element or !eqTag(nodes[i].value, "div")) return error.MalformedCallout;
        if (cell_count >= 3) return error.MalformedCallout;
        cells[cell_count] = @intCast(i);
        cell_count += 1;
    }
    if (cell_count != 3) return error.MalformedCallout;

    var icon_svg: ?u16 = null;
    const icon_end = findSubtreeEnd(nodes, cells[0]);
    for (cells[0] + 1..icon_end + 1) |i| {
        if (nodes[i].parent != cells[0]) continue;
        if (nodes[i].kind == .element and eqTag(nodes[i].value, "svg")) {
            if (icon_svg != null) return error.MalformedCallout;
            icon_svg = @intCast(i);
        } else if (nodes[i].kind != .text or !isWhitespace(nodes[i].value)) {
            return error.MalformedCallout;
        }
    }
    const svg_id = icon_svg orelse return error.MalformedCallout;

    var prose_span: ?u16 = null;
    const prose_end = findSubtreeEnd(nodes, cells[1]);
    for (cells[1] + 1..prose_end + 1) |i| {
        if (nodes[i].parent != cells[1]) continue;
        if (nodes[i].kind == .element and eqTag(nodes[i].value, "span")) {
            if (prose_span != null) return error.MalformedCallout;
            prose_span = @intCast(i);
        } else if (nodes[i].kind != .text or !isWhitespace(nodes[i].value)) {
            return error.MalformedCallout;
        }
    }
    const span_id = prose_span orelse return error.MalformedCallout;

    var strong_elem: ?u16 = null;
    var strong_text: ?u16 = null;
    var body_text: ?u16 = null;
    const span_end = findSubtreeEnd(nodes, span_id);
    for (span_id + 1..span_end + 1) |i| {
        if (nodes[i].parent == span_id) {
            if (nodes[i].kind == .element and eqTag(nodes[i].value, "strong")) {
                if (strong_elem != null) return error.MalformedCallout;
                strong_elem = @intCast(i);
            } else if (nodes[i].kind == .text and !isWhitespace(nodes[i].value)) {
                if (body_text != null) return error.MalformedCallout;
                body_text = @intCast(i);
            } else if (nodes[i].kind == .element) {
                return error.MalformedCallout;
            }
        } else if (strong_elem != null and nodes[i].parent == strong_elem.?) {
            if (nodes[i].kind == .text and !isWhitespace(nodes[i].value)) {
                if (strong_text != null) return error.MalformedCallout;
                strong_text = @intCast(i);
            } else if (nodes[i].kind == .element) {
                return error.MalformedCallout;
            }
        }
    }
    if (strong_elem != null and strong_text == null) return error.MalformedCallout;
    const body_id = body_text orelse return error.MalformedCallout;

    var action_anchor: ?u16 = null;
    var action_text: ?u16 = null;
    const action_end = findSubtreeEnd(nodes, cells[2]);
    for (cells[2] + 1..action_end + 1) |i| {
        if (nodes[i].parent == cells[2]) {
            if (nodes[i].kind == .element and eqTag(nodes[i].value, "a")) {
                if (action_anchor != null) return error.MalformedCallout;
                action_anchor = @intCast(i);
            } else if (nodes[i].kind != .text or !isWhitespace(nodes[i].value)) {
                return error.MalformedCallout;
            }
        } else if (action_anchor != null and nodes[i].parent == action_anchor.?) {
            if (nodes[i].kind == .text and !isWhitespace(nodes[i].value)) {
                if (action_text != null) return error.MalformedCallout;
                action_text = @intCast(i);
            } else if (nodes[i].kind == .element) {
                return error.MalformedCallout;
            }
        }
    }
    const anchor_id = action_anchor orelse return error.MalformedCallout;
    const anchor_txt = action_text orelse return error.MalformedCallout;

    return .{
        .grid_node = @intCast(grid_node),
        .subtree_end = @intCast(end),
        .icon_cell = cells[0],
        .icon_svg = svg_id,
        .prose_cell = cells[1],
        .prose_span = span_id,
        .strong_elem = strong_elem,
        .strong_text = strong_text,
        .body_text = body_id,
        .action_cell = cells[2],
        .action_anchor = anchor_id,
        .action_text = anchor_txt,
    };
}

pub const GridCells = struct {
    card: Rect64,
    icon_cell: Rect64,
    icon_ink_offer: Rect64,
    prose_cell: Rect64,
    action_cell: Rect64,
};

/// The source grid binds in-flow boxes, never infers an inline anchor's
/// decorated ink/hit area from its containing cell. That anchor must go
/// through native inline layout, including its vertical decoration overflow.
pub fn measureNativeCells(origin_x_64: u32, origin_y_64: u32, spec: Spec) Error!GridCells {
    const m = try measureLayout(origin_x_64, origin_y_64, spec);
    const row_block = if (spec.adjacent_xl)
        @max(spec.icon_h_64, @max(spec.prose_block_64, spec.button_h_64))
    else
        @max(spec.icon_h_64, spec.prose_block_64);
    return .{
        .card = m.card_rect,
        .icon_cell = .{ .x = m.icon_rect.x, .y = m.icon_rect.y, .w = m.icon_rect.w, .h = row_block },
        .icon_ink_offer = m.icon_rect,
        .prose_cell = .{ .x = m.prose_rect.x, .y = m.prose_rect.y, .w = m.prose_rect.w, .h = row_block },
        .action_cell = m.button_rect,
    };
}

pub fn measureLayout(origin_x_64: u32, origin_y_64: u32, spec: Spec) Error!Layout {
    if (spec.width_64 == 0 or spec.icon_w_64 == 0 or spec.icon_h_64 == 0 or
        spec.prose_block_64 == 0 or spec.button_w_64 == 0 or spec.button_h_64 == 0)
        return error.InvalidGeometry;
    const pad2 = try addU32(spec.pad_64, spec.pad_64);
    if (pad2 >= spec.width_64) return error.InvalidGeometry;
    const inner_w = spec.width_64 - pad2;
    const inner_x = try addU32(origin_x_64, spec.pad_64);
    const inner_y = try addU32(origin_y_64, spec.pad_64);

    if (spec.adjacent_xl) {
        const gaps = try addU32(spec.gap_x_64, spec.gap_x_64);
        const fixed = try addU32(try addU32(spec.icon_w_64, spec.button_w_64), gaps);
        if (fixed >= inner_w) return error.InvalidGeometry;
        const prose_w = inner_w - fixed;
        const row_h = @max(spec.icon_h_64, @max(spec.prose_block_64, spec.button_h_64));
        const total_h = try addU32(row_h, pad2);
        const btn_x = try addU32(try addU32(inner_x, spec.icon_w_64), try addU32(gaps, prose_w));
        const btn_y = try addU32(inner_y, (row_h - spec.button_h_64) / 2);
        return buildOutput(
            origin_x_64,
            origin_y_64,
            spec.width_64,
            total_h,
            spec.ring_spread_64,
            .{ .x = inner_x, .y = inner_y, .w = spec.icon_w_64, .h = spec.icon_h_64 },
            .{ .x = try addU32(inner_x, try addU32(spec.icon_w_64, spec.gap_x_64)), .y = inner_y, .w = prose_w, .h = spec.prose_block_64 },
            .{ .x = btn_x, .y = btn_y, .w = spec.button_w_64, .h = spec.button_h_64 },
        );
    }

    const icon_plus_gap = try addU32(spec.icon_w_64, spec.gap_x_64);
    if (icon_plus_gap >= inner_w or spec.button_w_64 > inner_w) return error.InvalidGeometry;
    const prose_w = inner_w - icon_plus_gap;
    const row1_h = @max(spec.icon_h_64, spec.prose_block_64);
    const row2_y = try addU32(inner_y, try addU32(row1_h, spec.gap_y_64));
    const btn_x = try addU32(inner_x, (inner_w - spec.button_w_64) / 2);
    const total_h = try addU32(try addU32(row1_h, try addU32(spec.gap_y_64, spec.button_h_64)), pad2);
    return buildOutput(
        origin_x_64,
        origin_y_64,
        spec.width_64,
        total_h,
        spec.ring_spread_64,
        .{ .x = inner_x, .y = inner_y, .w = spec.icon_w_64, .h = spec.icon_h_64 },
        .{ .x = try addU32(inner_x, icon_plus_gap), .y = inner_y, .w = prose_w, .h = spec.prose_block_64 },
        .{ .x = btn_x, .y = row2_y, .w = spec.button_w_64, .h = spec.button_h_64 },
    );
}

fn buildOutput(
    ox: u32,
    oy: u32,
    w: u32,
    h: u32,
    spread: u32,
    icon: Rect64,
    prose: Rect64,
    button: Rect64,
) Error!Layout {
    _ = try addU32(ox, w);
    _ = try addU32(oy, h);
    const ring_x = if (ox >= spread) ox - spread else return error.InvalidGeometry;
    const ring_y = if (oy >= spread) oy - spread else return error.InvalidGeometry;
    const ring_w = try addU32(w, try addU32(spread, spread));
    const ring_h = try addU32(h, try addU32(spread, spread));
    return .{
        .total_height_64 = h,
        .card_rect = .{ .x = ox, .y = oy, .w = w, .h = h },
        .ring_outer_rect = .{ .x = ring_x, .y = ring_y, .w = ring_w, .h = ring_h },
        .icon_rect = icon,
        .prose_rect = prose,
        .button_rect = button,
    };
}

test "callout card collects and lays out adjacent xl and stacked modes" {
    const p: u32 = 64;
    const nodes = [_]NativeNode{
        .{ .kind = .element, .parent = null, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 1, .value = "svg" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 3, .value = "span" },
        .{ .kind = .element, .parent = 4, .value = "strong" },
        .{ .kind = .text, .parent = 5, .value = "Are you stuck?" },
        .{ .kind = .text, .parent = 4, .value = " Check our framework guides." },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 8, .value = "a" },
        .{ .kind = .text, .parent = 9, .value = "Explore our framework guides" },
    };
    const card = try collect(&nodes, 0);
    try std.testing.expectEqual(@as(u16, 2), card.icon_svg);
    try std.testing.expectEqual(@as(?u16, 6), card.strong_text);
    try std.testing.expectEqual(@as(u16, 7), card.body_text);
    try std.testing.expectEqual(@as(u16, 10), card.action_text);

    const xl = try measureLayout(100 * p, 200 * p, .{
        .width_64 = 900 * p,
        .pad_64 = 24 * p,
        .gap_x_64 = 12 * p,
        .gap_y_64 = 24 * p,
        .icon_w_64 = 22 * p,
        .icon_h_64 = 28 * p,
        .prose_block_64 = 56 * p,
        .button_w_64 = 220 * p,
        .button_h_64 = 44 * p,
        .ring_spread_64 = 1 * p,
        .adjacent_xl = true,
    });
    try std.testing.expectEqual(104 * p, xl.total_height_64);
    try std.testing.expectEqual(99 * p, xl.ring_outer_rect.x);
    try std.testing.expectEqual(902 * p, xl.ring_outer_rect.w);
    try std.testing.expect(xl.button_rect.x > xl.prose_rect.x);

    const stacked = try measureLayout(100 * p, 200 * p, .{
        .width_64 = 600 * p,
        .pad_64 = 24 * p,
        .gap_x_64 = 12 * p,
        .gap_y_64 = 24 * p,
        .icon_w_64 = 22 * p,
        .icon_h_64 = 28 * p,
        .prose_block_64 = 56 * p,
        .button_w_64 = 220 * p,
        .button_h_64 = 44 * p,
        .ring_spread_64 = 1 * p,
        .adjacent_xl = false,
    });
    try std.testing.expectEqual(172 * p, stacked.total_height_64);
    try std.testing.expect(stacked.button_rect.y > stacked.prose_rect.y);
}

test "callout card refuses malformed DOM and invalid geometry" {
    const p: u32 = 64;
    const bad = [_]NativeNode{
        .{ .kind = .element, .parent = null, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
    };
    try std.testing.expectError(error.MalformedCallout, collect(&bad, 0));
    try std.testing.expectError(error.InvalidGeometry, measureLayout(0, 0, .{
        .width_64 = 100 * p,
        .pad_64 = 24 * p,
        .gap_x_64 = 12 * p,
        .gap_y_64 = 24 * p,
        .icon_w_64 = 22 * p,
        .icon_h_64 = 28 * p,
        .prose_block_64 = 56 * p,
        .button_w_64 = 220 * p,
        .button_h_64 = 44 * p,
        .ring_spread_64 = 1 * p,
        .adjacent_xl = true,
    }));
}

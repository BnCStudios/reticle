//! The part of a computed style that comes from layout.

const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const render_mod = @import("render");

const Allocator = std.mem.Allocator;
const pxText = css_mod.properties.pxText;
const eql = std.ascii.eqlIgnoreCase;

/// The box of an element in the current layout.
pub const Box = struct {
    page: *const render_mod.PageContext,
    id: layout_mod.NodeId,
};

const Side = enum { top, right, bottom, left };

const Property = union(enum) {
    width,
    height,
    margin: Side,
    padding: Side,
    inset: Side,
    columns,
    rows,
};

const properties = std.StaticStringMap(Property).initComptime(.{
    .{ "width", .width },
    .{ "height", .height },
    .{ "margin-top", Property{ .margin = .top } },
    .{ "margin-right", Property{ .margin = .right } },
    .{ "margin-bottom", Property{ .margin = .bottom } },
    .{ "margin-left", Property{ .margin = .left } },
    .{ "padding-top", Property{ .padding = .top } },
    .{ "padding-right", Property{ .padding = .right } },
    .{ "padding-bottom", Property{ .padding = .bottom } },
    .{ "padding-left", Property{ .padding = .left } },
    .{ "top", Property{ .inset = .top } },
    .{ "right", Property{ .inset = .right } },
    .{ "bottom", Property{ .inset = .bottom } },
    .{ "left", Property{ .inset = .left } },
    .{ "grid-template-columns", .columns },
    .{ "grid-template-rows", .rows },
});

/// The value of `transform` that scripts read, one matrix, or null for what is none of the plane.
pub fn transformText(a: Allocator, style: *const css_mod.ComputedStyle, media: css_mod.MediaContext, box: ?Box) Allocator.Error!?[]const u8 {
    const border: layout_mod.Rect = if (box) |b| b.page.tree.nodes.items[b.id].geom.border else .{};
    const m = render_mod.matrixOf(style.getOrInitial("transform"), style.lengthContext(media), border.w, border.h) orelse return null;
    var parts: [6][]const u8 = undefined;
    for (&parts, [6]f32{ m.a, m.b, m.c, m.d, m.e, m.f }) |*part, value| part.* = try css_mod.properties.numberWith(a, value, "");
    return try std.mem.concat(a, u8, &.{ "matrix(", try std.mem.join(a, ", ", &parts), ")" });
}

/// Whether the value that scripts read may differ from the computed one, `computed`.
pub fn dependsOnBox(style: *const css_mod.ComputedStyle, name: []const u8, computed: []const u8) bool {
    const display = style.getOrInitial("display");
    if (eql(display, "none") or eql(display, "contents")) return false;
    return switch (properties.get(name) orelse return false) {
        .width, .height => true,
        .margin, .padding => !std.mem.endsWith(u8, computed, "px"),
        .inset => !std.mem.endsWith(u8, computed, "px") and !eql(style.getOrInitial("position"), "static"),
        .columns, .rows => std.ascii.endsWithIgnoreCase(display, "grid"),
    };
}

/// The used value of a property that `dependsOnBox`, or null when the box has none.
pub fn valueOf(a: Allocator, style: *const css_mod.ComputedStyle, name: []const u8, box: Box) Allocator.Error!?[]const u8 {
    const tree = &box.page.tree;
    const node = &tree.nodes.items[box.id];
    const s = &node.style;
    // An inline box has no width, height or used margins.
    const is_inline = eql(style.getOrInitial("display"), "inline") and node.kind != .image;
    const px: f32 = switch (properties.get(name) orelse return null) {
        .width => if (is_inline) return null else if (s.box_sizing == .border_box) node.geom.border.w else node.geom.content.w,
        .height => if (is_inline) return null else if (s.box_sizing == .border_box) node.geom.border.h else node.geom.content.h,
        .margin => |side| if (is_inline) return null else edge(s.margin, side),
        .padding => |side| if (is_inline) return null else edge(s.padding, side),
        .inset => |side| insetOf(tree, box.id, side) orelse return null,
        .columns => {
            if (s.display != .grid) return null;
            const used = tree.used_tracks.get(box.id) orelse return null;
            return try tracksText(a, used.columns, used.column_lines, if (s.grid) |grid| &grid.columns else null);
        },
        .rows => {
            if (s.display != .grid) return null;
            const used = tree.used_tracks.get(box.id) orelse return null;
            return try tracksText(a, used.rows, used.row_lines, if (s.grid) |grid| &grid.rows else null);
        },
    };
    return try pxText(a, px);
}

/// The sizes of tracks, with the names of the lines between them.
fn tracksText(a: Allocator, tracks: []const f32, lines: layout_mod.UsedTracks.Lines, template: ?*const layout_mod.GridTemplate) Allocator.Error![]const u8 {
    if (tracks.len == 0) return "none";
    const names = try a.alloc(std.ArrayList(u8), tracks.len + 1);
    @memset(names, .empty);
    if (template) |t| for (t.nameGroups(lines.repeats)) |group| {
        for (0..group.times) |i| for (group.names) |named| {
            const line = lines.before + group.shift + group.step * i + named.line;
            if (line >= names.len) continue;
            if (names[line].items.len > 0) try names[line].append(a, ' ');
            try names[line].appendSlice(a, named.name);
        };
    };
    var out: std.ArrayList(u8) = .empty;
    for (names, 0..) |at_line, i| {
        if (at_line.items.len > 0) try out.print(a, "{s}[{s}]", .{ if (i > 0) " " else "", at_line.items });
        if (i == tracks.len) break;
        if (out.items.len > 0) try out.append(a, ' ');
        try out.appendSlice(a, try pxText(a, tracks[i]));
    }
    return out.items;
}

fn edge(edges: layout_mod.Edges, side: Side) f32 {
    return switch (side) {
        inline else => |s| @field(edges, @tagName(s)),
    };
}

fn insetOf(tree: *const layout_mod.LayoutTree, id: layout_mod.NodeId, side: Side) ?f32 {
    const node = &tree.nodes.items[id];
    const s = &node.style;
    const vertical = side == .top or side == .bottom;
    switch (s.position) {
        .static => return null,
        .sticky => {
            const own: layout_mod.Length = switch (side) {
                inline else => |edge_of| @field(s, @tagName(edge_of)),
            };
            const around = scrollerAround(tree, id);
            return own.resolveSigned(if (vertical) around.h else around.w);
        },
        .relative => {
            return switch (side) {
                .top => node.geom.rel_top,
                .left => node.geom.rel_left,
                .right => node.geom.rel_right,
                .bottom => node.geom.rel_bottom,
            };
        },
        .absolute, .fixed => {
            const around = containingBlock(tree, id);
            const own: layout_mod.Length = switch (side) {
                inline else => |edge_of| @field(s, @tagName(edge_of)),
            };
            // An inset that gives way to the opposite one keeps its own value.
            if (own.resolveSigned(if (vertical) around.h else around.w)) |px| return px;
            const margin = node.geom.margin;
            return switch (side) {
                .top => margin.y - around.y,
                .left => margin.x - around.x,
                .right => around.right() - margin.right(),
                .bottom => around.bottom() - margin.bottom(),
            };
        },
    }
}

/// The content box of what a sticky box scrolls in.
fn scrollerAround(tree: *const layout_mod.LayoutTree, id: layout_mod.NodeId) layout_mod.Rect {
    var cur = tree.nodes.items[id].parent;
    while (cur != layout_mod.invalid_node and cur != tree.root) : (cur = tree.nodes.items[cur].parent) {
        const n = &tree.nodes.items[cur];
        if (n.style.overflow_x.isScrollContainer() or n.style.overflow_y.isScrollContainer()) return n.geom.content;
    }
    return .{ .x = 0, .y = 0, .w = tree.viewport_width, .h = tree.viewport_height };
}

fn containingBlock(tree: *const layout_mod.LayoutTree, id: layout_mod.NodeId) layout_mod.Rect {
    const fixed = tree.nodes.items[id].style.position == .fixed;
    var cur = tree.nodes.items[id].parent;
    while (cur != layout_mod.invalid_node and cur != tree.root) : (cur = tree.nodes.items[cur].parent) {
        const n = &tree.nodes.items[cur];
        if (if (fixed) n.style.establishesFixedContainingBlock() else n.style.establishesAbsoluteContainingBlock(false)) return layout_mod.containingBlock(tree, cur, id);
    }
    return .{ .x = 0, .y = 0, .w = tree.viewport_width, .h = tree.viewport_height };
}

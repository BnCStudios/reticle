//! Author scrollbar fields against the measured pinned headless UI use.
//! The screenshot scope suppresses widget ink, not the stable gutter. A
//! nonzero used gutter does not yet enter the generic box compositor.
const std = @import("std");
const c = @import("cascade");
const dom = @import("dom");
pub const Error = c.Scrollbar.Error || error{UnprovedScrollbarProfile};

fn project(o: c.Overflow) c.Scrollbar.Overflow {
    return switch (o) {
        .visible => .visible,
        .clip => .clip,
        .hidden => .hidden,
        .scroll => .scroll,
        .auto => .auto,
    };
}
fn effect(axis: c.Overflow, other: c.Overflow) c.Overflow {
    if (other == .visible or other == .clip) return axis;
    return switch (axis) {
        .visible => .auto,
        .clip => .hidden,
        else => axis,
    };
}
fn inlineGutter(style: c.Style, body: ?c.Style, viewport: bool) c.Scrollbar.Overflow {
    var ox = style.overflow_x orelse .visible;
    var oy = style.overflow_y orelse .visible;
    if (viewport and ox == .visible and oy == .visible) if (body) |under| {
        ox = under.overflow_x orelse .visible;
        oy = under.overflow_y orelse .visible;
    };
    const y = effect(oy, ox);
    // The viewport is not an ordinary overflow:visible child.
    if (viewport and y == .visible) return .auto;
    if (viewport and y == .clip) return .hidden;
    return project(y);
}
pub const Source = struct {
    node: u32,
    width: c.Scrollbar.Width,
    gutter: c.Scrollbar.Gutter,
    material: c.Scrollbar.Material,
    vertical: c.Scrollbar.Overflow,
    /// Body scrollbar styles must not be propagated as viewport styles.
    viewport: bool,
};
pub const Store = struct {
    generation: u64,
    sources: [160]Source = undefined,
    count: u8 = 0,
};
pub fn capture(doc: dom.Document, states: anytype, generation: u64) Error!Store {
    if (generation == 0 or states.len != doc.nodes.len) return error.UnprovedScrollbarProfile;
    var root: ?usize = null;
    var body: ?c.Style = null;
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        if (node.parent == null and dom.eq(node.value, "html")) {
            if (root != null) return error.UnprovedScrollbarProfile;
            root = i;
        }
        if (dom.eq(node.value, "body") and node.parent != null and
            root == @as(usize, node.parent.?)) body = states[i].computed.style;
    }
    const root_i = root orelse return error.UnprovedScrollbarProfile;
    var result: Store = .{ .generation = generation };
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        const s = states[i].computed.style;
        if (s.scrollbar_width == null and s.scrollbar_color == null and s.scrollbar_gutter == null)
            continue;
        if (states[i].hidden or s.display == .none or s.display == .contents) continue;
        // This lane only has measured CSS inline-edge gutter placement.
        // Existing vertical/orthogonal boxes keep their prior paint gate.
        if ((s.direction orelse .ltr) != .ltr) return error.UnprovedScrollbarProfile;
        const viewport = i == root_i;
        const vertical = inlineGutter(s, body, viewport);
        const scrollbar = s.scrollbar_width orelse .auto;
        const gutter = s.scrollbar_gutter orelse .auto;
        try c.Scrollbar.requireStockZero(scrollbar, gutter, vertical);
        if (vertical == .visible or vertical == .clip) continue;
        if (result.count == result.sources.len) return error.UnprovedScrollbarProfile;
        result.sources[result.count] = .{
            .node = @intCast(i + 1),
            .width = scrollbar,
            .gutter = gutter,
            .material = s.scrollbar_color orelse .auto,
            .vertical = vertical,
            .viewport = viewport,
        };
        result.count += 1;
    }
    return result;
}

test "source owner keeps body overflow distinct from root geometry; none stays a scrollbox" {
    var nodes = [_]dom.Node{
        .{ .kind = .element, .parent = null, .value = "html" },
        .{ .kind = .element, .parent = 0, .value = "body" },
        .{ .kind = .element, .parent = 1, .value = "nav" },
        .{ .kind = .element, .parent = 1, .value = "aside" },
    };
    const State = struct { computed: c.Computed, hidden: bool = false };
    var states = [_]State{
        .{ .computed = .{ .style = .{ .scrollbar_width = .none, .scrollbar_gutter = .stable_both_edges } } },
        .{ .computed = .{ .style = .{ .overflow_y = .hidden, .scrollbar_width = .thin } } },
        .{ .computed = .{ .style = .{ .overflow_y = .auto, .scrollbar_width = .none } } },
        .{ .computed = .{ .style = .{ .overflow_y = .clip, .scrollbar_gutter = .stable } } },
    };
    const doc: dom.Document = .{ .nodes = &nodes };
    const s = try capture(doc, &states, 12);
    try std.testing.expectEqual(@as(u64, 12), s.generation);
    try std.testing.expectEqual(@as(u8, 3), s.count);
    try std.testing.expect(s.sources[0].viewport and s.sources[0].width == .none and s.sources[0].vertical == .hidden);
    try std.testing.expect(!s.sources[1].viewport and s.sources[1].width == .thin and s.sources[1].vertical == .hidden);
    try std.testing.expect(!s.sources[2].viewport and s.sources[2].width == .none and s.sources[2].vertical == .auto);
    const use = try c.Scrollbar.used(c.Scrollbar.StockHidden, s.sources[2].width, s.sources[2].gutter, s.sources[2].vertical, true, .inline_edge);
    try std.testing.expect(use.direct_scroll and use.programmatic_scroll and !use.paints_widget);
    try std.testing.expectError(error.UnprovedScrollbarProfile, capture(doc, &states, 0));
    states[2].computed.style.scrollbar_width = .thin;
    states[2].computed.style.scrollbar_gutter = .stable;
    try std.testing.expectError(error.UnprovedOwnerGeometry, capture(doc, &states, 12));
    states[2].hidden = true;
    try std.testing.expectEqual(@as(u8, 2), (try capture(doc, &states, 12)).count);
    states[3].computed.style.overflow_x = .hidden; // clip computes hidden with an independent scrolling axis
    try std.testing.expectError(error.UnprovedOwnerGeometry, capture(doc, &states, 12));
}

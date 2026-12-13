//! Proof of a flat authored static sequential-focus roster.
//! There is no DOM mutation or synthetic selector.
const std = @import("std");
const layout = @import("layout");

pub const Scope = struct { node: ?u32, scrolling: bool = false };

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

/// Typed state for the existing selector matcher. No state is assigned
/// until the held tree has proved it contains only direct body anchors.
pub fn bind(scope: Scope, doc: anytype, indexes: anytype) !usize {
    var count: usize = 0;
    var found = scope.node == null;
    for (indexes, 0..) |*index, at| {
        const element = if (index.element) |*value| value else continue;
        const anchor = eq(element.tag, "a");
        if (!anchor and !eq(element.tag, "html") and !eq(element.tag, "head") and
            !eq(element.tag, "body") and !eq(element.tag, "link")) return error.UnsupportedOwnedKeyboardRoster;
        var has_href = false;
        for (element.attributes) |attribute| {
            if (anchor and eq(attribute.name, "href") and attribute.value.len != 0) {
                if (has_href) return error.UnsupportedOwnedKeyboardRoster;
                has_href = true;
            } else if (!eq(attribute.name, "id") and !eq(attribute.name, "class") and
                !(eq(element.tag, "link") and (eq(attribute.name, "rel") or eq(attribute.name, "href"))))
                return error.UnsupportedOwnedKeyboardRoster;
        }
        if (anchor) {
            const parent = doc.nodes[at].parent orelse return error.UnsupportedOwnedKeyboardRoster;
            if (!eq(doc.nodes[parent].value, "body") or !has_href) return error.UnsupportedOwnedKeyboardRoster;
            count += 1;
        }
        const active = scope.node == @as(u32, @intCast(at + 1));
        if (active and !anchor) return error.UnsupportedOwnedKeyboardRoster;
        element.focus = active;
        found = found or active;
    }
    if (!found or count == 0) return error.UnsupportedOwnedKeyboardRoster;
    return count;
}

pub fn validOutline(outline: anytype, rect: layout.Rect) bool {
    // Paint never extends beyond the focused owner's exact visible hit
    // bounds; focus cannot add overlap/occlusion to another source action.
    const width: i64 = outline.width;
    return outline.stroke == .solid and width > 0 and outline.offset == -width and
        width * 2 < rect.width and width * 2 < rect.height;
}

pub fn certify(scope: Scope, expected: usize, page: anytype, options: layout.Options) !void {
    var count: usize = 0;
    var prev: u32 = 0;
    for (page.boxes[0..page.result.boxes_written], 0..) |box, i| {
        if (box.programmatic_viewport_fixed) return error.UnsupportedOwnedKeyboardRoster;
        const has_href = page.navigationHref(i) != null;
        if (scope.scrolling and !has_href and box.geometry.actionable) return error.UnsupportedOwnedKeyboardRoster;
        if (!(if (scope.scrolling) has_href else box.geometry.actionable)) continue;
        const rect = box.geometry.rect;
        if (!has_href or box.hidden_box_paint or box.opacity != 1 or box.source_node != box.geometry.id or
            box.source_node <= prev or @as(u64, rect.x) + rect.width > options.width)
            return error.UnsupportedOwnedKeyboardRoster;
        if (scope.scrolling) {
            // Author identity and document geometry survive viewport clipping.
            if (rect.height == 0 or rect.width == 0 or box.geometry.precise != null or
                box.geometry.horizontal != null or box.geometry.continuations != null)
                return error.UnsupportedOwnedKeyboardRoster;
            const clip = if (layout.clipVertical(rect, null, options.height, options.scroll_y)) |visible| visible.rect else null;
            if (!std.meta.eql(clip, box.geometry.visible) or box.geometry.actionable != (clip != null))
                return error.UnsupportedOwnedKeyboardRoster;
        } else if (!std.meta.eql(@as(?layout.Rect, rect), box.geometry.visible) or @as(u64, rect.y) + rect.height > options.height) {
            return error.UnsupportedOwnedKeyboardRoster;
        }
        for (page.boxes[0..i], 0..) |before, earlier| {
            if (!(if (scope.scrolling) page.navigationHref(earlier) != null else before.geometry.actionable)) continue;
            const prior = before.geometry.rect;
            if (rect.x < @as(u64, prior.x) + prior.width and prior.x < @as(u64, rect.x) + rect.width and
                rect.y < @as(u64, prior.y) + prior.height and prior.y < @as(u64, rect.y) + rect.height)
                return error.UnsupportedOwnedKeyboardRoster;
        }
        if (scope.node == box.source_node) {
            if (!validOutline(box.outline orelse return error.UnsupportedOwnedKeyboardOutline, rect))
                return error.UnsupportedOwnedKeyboardOutline;
        } else if (box.outline != null) return error.UnsupportedOwnedKeyboardOutline;
        count += 1;
        prev = box.source_node;
    }
    if (count != expected) return error.UnsupportedOwnedKeyboardRoster;
    // Keyboard identity may survive a manual scroll offscreen. An inset
    // outline already proved to be inside a wholly clipped box adds no ink.
    if (scope.scrolling) if (scope.node) |focused| {
        for (page.boxes[0..page.result.boxes_written]) |*box| {
            if (box.source_node == focused and box.geometry.visible == null) box.outline = null;
        }
    };
}

test "only source-owned direct anchors enter the flat focus roster" {
    const Attr = struct { name: []const u8, value: []const u8 };
    const Element = struct { tag: []const u8, attributes: []const Attr = &.{}, focus: ?bool = null };
    const Info = struct { element: ?Element };
    const Node = struct { value: []const u8, parent: ?u16 = null };
    var columns: [2]Info = .{
        .{ .element = .{ .tag = "body" } },
        .{ .element = .{ .tag = "a", .attributes = &.{.{ .name = "href", .value = "next" }} } },
    };
    const Doc = struct { nodes: []const Node };
    const nodes: [2]Node = .{ .{ .value = "body" }, .{ .value = "a", .parent = 0 } };
    const doc: Doc = .{ .nodes = &nodes };
    try std.testing.expectEqual(@as(usize, 1), try bind(.{ .node = 2 }, doc, &columns));
    try std.testing.expectEqual(@as(?bool, true), columns[1].element.?.focus);
    columns[1].element.?.attributes = &.{ .{ .name = "href", .value = "next" }, .{ .name = "tabindex", .value = "3" } };
    try std.testing.expectError(error.UnsupportedOwnedKeyboardRoster, bind(.{ .node = null }, doc, &columns));
}

test "focus paint demands ordered non-overlapping visible source boxes and an inset outline" {
    const Outline = struct { stroke: enum { solid, double }, offset: i32, width: u32 };
    const Box = struct {
        programmatic_viewport_fixed: bool = false,
        geometry: layout.Box,
        hidden_box_paint: bool = false,
        opacity: f64 = 1,
        source_node: u32,
        outline: ?Outline = null,
    };
    const Page = struct {
        boxes: [2]Box,
        result: struct { boxes_written: usize = 2 } = .{},
        fn navigationHref(_: *const @This(), index: usize) ?[]const u8 {
            return if (index < 2) "/next" else null;
        }
    };
    const r: layout.Rect = .{ .x = 0, .y = 0, .width = 40, .height = 12 };
    const s: layout.Rect = .{ .x = 0, .y = 12, .width = 40, .height = 14 };
    var page: Page = .{ .boxes = .{
        .{ .geometry = .{ .id = 2, .rect = r, .visible = r, .first_line = 0, .line_count = 1, .actionable = true }, .source_node = 2 },
        .{ .geometry = .{ .id = 4, .rect = s, .visible = s, .first_line = 1, .line_count = 1, .actionable = true }, .source_node = 4 },
    } };
    const view: layout.Options = .{ .width = 80, .height = 40 };
    try certify(.{ .node = null }, 2, &page, view);
    try std.testing.expectError(error.UnsupportedOwnedKeyboardOutline, certify(.{ .node = 2 }, 2, &page, view));
    page.boxes[0].outline = .{ .stroke = .solid, .offset = -2, .width = 2 };
    try certify(.{ .node = 2 }, 2, &page, view);
    page.boxes[1].geometry.rect.y = 10;
    page.boxes[1].geometry.visible = page.boxes[1].geometry.rect;
    try std.testing.expectError(error.UnsupportedOwnedKeyboardRoster, certify(.{ .node = 2 }, 2, &page, view));
}

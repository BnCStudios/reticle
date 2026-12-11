//! Layout/paint boundary for an independently sized source-owned content
//! containment flex column. It proves no descendant layout or ink by itself.
const std = @import("std");
pub const Hold = error{UnprovedContentContainmentBoundary};
pub const MaxCoordinate: i64 = 1 << 24;
pub const Rect = struct {
    left: i64,
    top: i64,
    right: i64,
    bottom: i64,
    fn valid(self: Rect) bool {
        return self.left < self.right and self.top < self.bottom and
            @abs(self.left) <= MaxCoordinate and @abs(self.top) <= MaxCoordinate and
            @abs(self.right) <= MaxCoordinate and @abs(self.bottom) <= MaxCoordinate;
    }
    fn inside(self: Rect, bound: Rect) bool {
        return self.left >= bound.left and self.top >= bound.top and self.right <= bound.right and self.bottom <= bound.bottom;
    }
    fn intersect(self: Rect, other: Rect) ?Rect {
        const overlap: Rect = .{ .left = @max(self.left, other.left), .top = @max(self.top, other.top), .right = @min(self.right, other.right), .bottom = @min(self.bottom, other.bottom) };
        return if (overlap.valid()) overlap else null;
    }
};
pub const Borders = struct { left: u16, top: u16, right: u16, bottom: u16 };
pub const Input = struct {
    /// These bind to the genuine planned element and its direct source parent.
    source: u32,
    parent: u32,
    stack_source: u32,
    parent_stack_source: u32,
    layout: bool,
    style: bool,
    paint: bool,
    size: bool,
    inline_size: bool,
    /// Active scroll containers, alternative clip origins, radii/margins,
    /// transforms and resolved indeterminate prefixes are separate lanes.
    default_padding_clip: bool,
    ordinary_unfragmented_column: bool,
    border_box: Rect,
    border: Borders,
    viewport_clip: Rect,
};
pub const Boundary = struct {
    source: u32,
    parent: u32,
    stack_source: u32,
    parent_stack_source: u32,
    border_box: Rect,
    padding_box: Rect,
    visible_descendant_clip: ?Rect,
};
pub fn bind(i: Input) Hold!Boundary {
    if (i.parent == 0 or i.source <= i.parent or i.stack_source != i.source or
        i.parent_stack_source == 0 or i.parent_stack_source >= i.stack_source or
        !i.layout or !i.style or !i.paint or i.size or i.inline_size or !i.default_padding_clip or
        !i.ordinary_unfragmented_column or !i.border_box.valid() or !i.viewport_clip.valid()) return error.UnprovedContentContainmentBoundary;
    const b = i.border_box;
    const pad: Rect = .{ .left = b.left + i.border.left, .top = b.top + i.border.top, .right = b.right - i.border.right, .bottom = b.bottom - i.border.bottom };
    if (!pad.valid() or !pad.inside(b)) return error.UnprovedContentContainmentBoundary;
    return .{ .source = i.source, .parent = i.parent, .stack_source = i.stack_source, .parent_stack_source = i.parent_stack_source, .border_box = b, .padding_box = pad, .visible_descendant_clip = pad.intersect(i.viewport_clip) };
}

pub const PositionKind = enum { absolute, fixed };
/// Both resolve against the actual padding box when the DOM walk certifies
/// this nearest enclosing positioned-context owner. No viewport fallback.
pub fn positionedOwner(bound: Boundary, nearest: u32, _: PositionKind) Hold!Rect {
    if (nearest != bound.source) return error.UnprovedContentContainmentBoundary;
    return bound.padding_box;
}

pub const InkClass = enum { inside, explicit_clip_needed, fully_clipped };
/// Validates an already measured whole draw extent and tags its required
/// clip. Does not crop/reposition a path, glyph, control, or effect.
pub fn classify(bound: Boundary, source_clip_owner: u32, full_ink: ?Rect) Hold!InkClass {
    if (source_clip_owner != bound.source) return error.UnprovedContentContainmentBoundary;
    const ink = full_ink orelse return error.UnprovedContentContainmentBoundary;
    if (!ink.valid()) return error.UnprovedContentContainmentBoundary;
    const native_clip = bound.visible_descendant_clip orelse return .fully_clipped;
    if (ink.inside(native_clip)) return .inside;
    return if (ink.intersect(native_clip) == null) .fully_clipped else .explicit_clip_needed;
}

test "exact first React content boundary starts after its real top edge, not at conic paint origin" {
    var i: Input = .{ .source = 203, .parent = 184, .stack_source = 203, .parent_stack_source = 17, .layout = true, .style = true, .paint = true, .size = false, .inline_size = false, .default_padding_clip = true, .ordinary_unfragmented_column = true, .border_box = .{ .left = 0, .top = 38891, .right = 81920, .bottom = 105297 }, .border = .{ .left = 0, .right = 0, .top = 64, .bottom = 0 }, .viewport_clip = .{ .left = 0, .top = 0, .right = 81920, .bottom = 51200 } };
    const bound = try bind(i);
    try std.testing.expectEqual(@as(i64, 38955), bound.padding_box.top);
    try std.testing.expectEqual(bound.border_box, i.border_box);
    try std.testing.expectEqual(@as(i64, 51200), bound.visible_descendant_clip.?.bottom);
    try std.testing.expectEqual(bound.padding_box, try positionedOwner(bound, i.source, .fixed));
    try std.testing.expectEqual(bound.padding_box, try positionedOwner(bound, i.source, .absolute));
    try std.testing.expectError(error.UnprovedContentContainmentBoundary, positionedOwner(bound, i.parent, .fixed));
    try std.testing.expectEqual(InkClass.inside, try classify(bound, i.source, .{ .left = 22528, .top = 46123, .right = 59392, .bottom = 47500 }));
    try std.testing.expectEqual(InkClass.explicit_clip_needed, try classify(bound, i.source, .{ .left = 22528, .top = 46123, .right = 59392, .bottom = 53777 }));
    try std.testing.expectEqual(InkClass.fully_clipped, try classify(bound, i.source, .{ .left = 0, .top = 61969, .right = 81920, .bottom = 90833 }));
    try std.testing.expectError(error.UnprovedContentContainmentBoundary, classify(bound, i.source, null));
    i.size = true;
    try std.testing.expectError(error.UnprovedContentContainmentBoundary, bind(i));
    i.size = false;
    i.default_padding_clip = false;
    try std.testing.expectError(error.UnprovedContentContainmentBoundary, bind(i));
}

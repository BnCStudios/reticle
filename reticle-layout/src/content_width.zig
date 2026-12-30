//! How wide the content box of a box is, from its style, its height and its content.

const style_mod = @import("style.zig");
const sizing = @import("sizing.zig");
const tree_mod = @import("tree.zig");
const box = @import("box.zig");
const text_measure = @import("text_measure.zig");
const intrinsic_width = @import("intrinsic_width.zig");

const LayoutStyle = style_mod.LayoutStyle;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;

/// What is known of the height of a box before it is laid out.
pub const Heights = struct {
    /// What its percentages refer to.
    basis: f32 = style_mod.indefinite,
    /// The height of its content box if its parent gives it one, whatever its own style says.
    given: ?f32 = null,
    /// What percentages of its width refer to.
    across: f32 = style_mod.indefinite,

    fn in(self: Heights, containing_w: f32) Heights {
        return .{ .basis = self.basis, .given = self.given, .across = containing_w };
    }

    /// The height of its content box.
    pub fn own(self: Heights, s: *const LayoutStyle) ?f32 {
        if (self.given) |h| return h;
        const h = sizing.contentSizeFromSpecified(s.*, null, s.height.resolve(self.basis)).h orelse return null;
        return sizing.clampAxis(h, s.min_height, s.max_height, self.basis, s.box_sizing, s.padding.vert() + s.border.vert());
    }
};

fn clampWidth(s: *const LayoutStyle, width: f32, containing_w: f32) f32 {
    return sizing.clampAxis(width, s.min_width, s.max_width, containing_w, s.box_sizing, s.padding.horiz() + s.border.horiz());
}

/// The width that does not depend on the content: that of the style, or of the place.
fn specifiedOrFilling(s: *const LayoutStyle, containing_w: f32) f32 {
    const specified = sizing.contentSizeFromSpecified(s.*, s.width.resolve(containing_w), null).w;
    return clampWidth(s, specified orelse @max(0, containing_w - s.margin.horiz() - s.border.horiz() - s.padding.horiz()), containing_w);
}

/// The width that a box with a ratio gets from its height or from the limits of that, unless it
/// has one of its own. A box that shows what does not fit is as wide as its content at least.
fn widthFromRatio(tree: *const LayoutTree, id: NodeId, containing_w: f32, heights: Heights, measurer: TextMeasurer, depth: usize) box.LayoutError!?f32 {
    const n = &tree.nodes.items[id];
    const s = &n.style;
    if (s.width != .auto or n.kind == .image or s.effectiveAspectRatio() == null) return null;
    const wanted = if (heights.own(s)) |h| sizing.resolveAspectRatioWidth(s.*, h).? else blk: {
        const least, const most = sizing.widthLimitsFromHeights(s.*, heights.basis);
        const fills = specifiedOrFilling(s, containing_w);
        const limited = @max(least, @min(most, fills));
        if (limited == fills) return null;
        break :blk limited;
    };
    const least = if (s.keepsContentWidth()) (try intrinsic_width.ofContent(tree, id, heights, measurer, depth)).min_w else 0;
    return clampWidth(s, @max(wanted, least), containing_w);
}

/// A first guess at the width of a block, before its content is looked at.
pub fn guessBlockWidth(s: LayoutStyle, containing_w: f32, containing_h: f32) f32 {
    const heights: Heights = .{ .basis = containing_h };
    if (s.width == .auto) if (heights.own(&s)) |h| if (sizing.resolveAspectRatioWidth(s, h)) |w| return clampWidth(&s, w, containing_w);
    return specifiedOrFilling(&s, containing_w);
}

pub fn resolveNodeContentWidth(
    tree: *const LayoutTree,
    id: NodeId,
    containing_w: f32,
    heights: Heights,
    measurer: TextMeasurer,
    depth: usize,
) box.LayoutError!f32 {
    const s = &tree.nodes.items[id].style;
    const needs_intrinsic = s.width.isIntrinsic() or s.min_width.isIntrinsic() or s.max_width.isIntrinsic();
    if (!needs_intrinsic) {
        return try widthFromRatio(tree, id, containing_w, heights, measurer, depth) orelse specifiedOrFilling(s, containing_w);
    }

    const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
    const avail_inner = @max(0.0, containing_w - extra_h);
    const iw = try contentWidths(tree, id, heights.in(containing_w), measurer, depth);

    const raw_w: f32 = if (s.width.isIntrinsic())
        s.width.resolveIntrinsic(containing_w, avail_inner, iw.min_w, iw.max_w) orelse avail_inner
    else if (s.width != .auto)
        sizing.contentSizeFromSpecified(s.*, s.width.resolve(containing_w), null).w orelse avail_inner
    else
        avail_inner;

    return sizing.clampAxisWithIntrinsic(
        raw_w,
        s.min_width,
        s.max_width,
        containing_w,
        avail_inner,
        iw.min_w,
        iw.max_w,
        s.box_sizing,
        s.padding.horiz() + s.border.horiz(),
    );
}

pub const Widths = struct { min_w: f32 = 0, max_w: f32 = 0 };

/// The narrowest and the widest content box that the content of `id` and its ratio ask for.
pub const contentWidths = intrinsic_width.measure;

/// What a box asks of a track, margins included.
pub const OuterWidths = struct {
    /// The least that it takes without saying more: its content if it cannot be scrolled.
    automatic: f32,
    /// What remains of that in a track with a limit: all that does not stand for the content.
    least: f32,
    min_w: f32,
    max_w: f32,
};

pub fn outerWidths(tree: *const LayoutTree, id: NodeId, heights: Heights, measurer: TextMeasurer, depth: usize) box.LayoutError!OuterWidths {
    const s = &tree.nodes.items[id].style;
    const own = s.padding.horiz() + s.border.horiz();
    const extra = own + s.margin.horiz();
    const none = style_mod.indefinite;
    const specified = sizing.contentSizeFromSpecified(s.*, s.width.resolve(none), null).w;
    // What fills its container has nothing to fill yet, like `auto`.
    const by_content = s.width.isIntrinsic() and s.width != .stretch;
    // A box whose size is fixed does not need to be looked into.
    const fixed = specified != null and !s.min_width.isIntrinsic() and !s.max_width.isIntrinsic();
    const inner: Widths = if (fixed) .{ .min_w = specified.?, .max_w = specified.? } else try contentWidths(tree, id, heights, measurer, depth);
    var sizes: [3]f32 = if (specified) |w| .{ w, w, w } else .{ inner.min_w, inner.min_w, inner.max_w };
    if (fixed) {
        // The content suggests less than the size that is given only to a box that does not say its own minimum.
        if (s.min_width == .auto and !s.overflow_x.isScrollContainer()) sizes[0] = specified.?;
    } else if (by_content) {
        const widest = s.width.resolveIntrinsic(none, inner.max_w, inner.min_w, inner.max_w) orelse inner.max_w;
        const least = if (s.width == .max_content) widest else inner.min_w;
        sizes = .{ least, least, widest };
    } else if (specified == null and (s.min_width != .auto or s.overflow_x.isScrollContainer())) sizes[0] = 0;
    // An image that gives way to its parent does not keep that wide (css-sizing-3, 5.2.2).
    if (tree.nodes.items[id].kind == .image and (s.width.isRelative() or s.max_width.isRelative())) sizes[0..2].* = @splat(0);
    for (&sizes) |*size| {
        size.* = extra + sizing.clampAxisWithIntrinsic(size.*, s.min_width, s.max_width, none, inner.max_w, inner.min_w, inner.max_w, s.box_sizing, own);
    }
    const gives_way = !fixed and specified == null and s.min_width == .auto and !by_content;
    return .{ .automatic = sizes[0], .least = if (gives_way) @min(extra, sizes[0]) else sizes[0], .min_w = sizes[1], .max_w = sizes[2] };
}

pub fn resolveShrinkToFitWidth(
    tree: *const LayoutTree,
    id: NodeId,
    containing_w: f32,
    heights: Heights,
    measurer: TextMeasurer,
    depth: usize,
) box.LayoutError!f32 {
    const s = &tree.nodes.items[id].style;
    if (s.width != .auto) {
        return resolveNodeContentWidth(tree, id, containing_w, heights, measurer, depth);
    }
    const iw = try contentWidths(tree, id, heights.in(containing_w), measurer, depth);
    const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
    const avail_inner = @max(0.0, containing_w - extra_h);
    return sizing.clampAxisWithIntrinsic(
        @min(@max(iw.min_w, avail_inner), iw.max_w),
        s.min_width,
        s.max_width,
        containing_w,
        avail_inner,
        iw.min_w,
        iw.max_w,
        s.box_sizing,
        s.padding.horiz() + s.border.horiz(),
    );
}

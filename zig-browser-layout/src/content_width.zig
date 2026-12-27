const style_mod = @import("style.zig");
const sizing = @import("sizing.zig");
const tree_mod = @import("tree.zig");
const box = @import("box.zig");
const text_measure = @import("text_measure.zig");
const intrinsic_width = @import("intrinsic_width.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;

pub fn resolveBlockContentWidth(style: style_mod.LayoutStyle, containing_w: f32) f32 {
    const spec = sizing.contentSizeFromSpecified(style, style.width.resolve(containing_w), null);
    var cw: f32 = spec.w orelse @max(0.0, containing_w - style.margin.horiz() - style.border.horiz() - style.padding.horiz());
    cw = sizing.clampAxis(
        cw,
        style.min_width,
        style.max_width,
        containing_w,
        style.box_sizing,
        style.padding.horiz() + style.border.horiz(),
    );
    return cw;
}

pub fn resolveBlockContentWidthWithHeight(style: style_mod.LayoutStyle, containing_w: f32, containing_h: f32) f32 {
    // Height-driven aspect-ratio sizing when `width: auto` and `height` is definite.
    if (style.width == .auto and style.height != .auto and style.effectiveAspectRatio() != null) {
        if (sizing.contentSizeFromSpecified(style, null, style.height.resolve(containing_h)).h) |raw_h| {
            const clamped_h = sizing.clampAxis(
                raw_h,
                style.min_height,
                style.max_height,
                containing_h,
                style.box_sizing,
                style.padding.vert() + style.border.vert(),
            );
            if (sizing.resolveAspectRatioWidth(style, clamped_h)) |ratio_w| {
                return sizing.clampAxis(
                    ratio_w,
                    style.min_width,
                    style.max_width,
                    containing_w,
                    style.box_sizing,
                    style.padding.horiz() + style.border.horiz(),
                );
            }
        }
    }
    return resolveBlockContentWidth(style, containing_w);
}

pub fn resolveNodeContentWidth(
    tree: *const LayoutTree,
    id: NodeId,
    containing_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) box.LayoutError!f32 {
    const s = tree.nodes.items[id].style;
    const needs_intrinsic = s.width.isIntrinsic() or s.min_width.isIntrinsic() or s.max_width.isIntrinsic();
    if (!needs_intrinsic) {
        return resolveBlockContentWidthWithHeight(s, containing_w, containing_h);
    }

    const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
    const avail_inner = @max(0.0, containing_w - extra_h);
    const iw: struct { min_w: f32, max_w: f32 } = if (s.container_type != .normal)
        .{ .min_w = 0.0, .max_w = 0.0 }
    else blk: {
        const m = try intrinsic_width.measureNodeIntrinsicWidths(tree, id, measurer, depth);
        break :blk .{ .min_w = m.min_w, .max_w = m.max_w };
    };

    const raw_w: f32 = if (s.width.isIntrinsic())
        s.width.resolveIntrinsic(containing_w, avail_inner, iw.min_w, iw.max_w) orelse avail_inner
    else if (s.width != .auto)
        sizing.contentSizeFromSpecified(s, s.width.resolve(containing_w), null).w orelse avail_inner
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

pub const Widths = struct { min_w: f32, max_w: f32 };

/// The narrowest and the widest content box that the content of `id` asks for. `height` is that
/// of its content box, if it is known.
pub fn contentWidths(tree: *const LayoutTree, id: NodeId, height: ?f32, measurer: TextMeasurer, depth: usize) box.LayoutError!Widths {
    const n = &tree.nodes.items[id];
    if (height) |h| {
        if (n.kind == .image and n.intrinsic_height > 0 and n.style.effectiveAspectRatio() == null) {
            const w = h * (n.intrinsic_width / n.intrinsic_height);
            return .{ .min_w = w, .max_w = w };
        }
        if (sizing.resolveAspectRatioWidth(n.style, h)) |w| return .{ .min_w = w, .max_w = w };
    }
    if (n.style.container_type != .normal) return .{ .min_w = 0, .max_w = 0 };
    const measured = try intrinsic_width.measureNodeIntrinsicWidths(tree, id, measurer, depth);
    return .{ .min_w = measured.min_w, .max_w = measured.max_w };
}

/// What a box asks of a track, margins included.
pub const OuterWidths = struct {
    /// The least that it takes without saying more: its content if it cannot be scrolled.
    automatic: f32,
    min_w: f32,
    max_w: f32,
};

pub fn outerWidths(tree: *const LayoutTree, id: NodeId, measurer: TextMeasurer, depth: usize) box.LayoutError!OuterWidths {
    const s = tree.nodes.items[id].style;
    const own = s.padding.horiz() + s.border.horiz();
    const extra = own + s.margin.horiz();
    const none = style_mod.indefinite;
    const own_v = s.padding.vert() + s.border.vert();
    const height: ?f32 = if (sizing.contentSizeFromSpecified(s, null, s.height.resolve(none)).h) |h|
        sizing.clampAxis(h, s.min_height, s.max_height, none, s.box_sizing, own_v)
    else
        null;
    const inner = try contentWidths(tree, id, height, measurer, depth);
    const specified = sizing.contentSizeFromSpecified(s, s.width.resolve(none), null).w;
    var sizes = [3]f32{ specified orelse inner.min_w, specified orelse inner.min_w, specified orelse inner.max_w };
    if (s.width.isIntrinsic()) {
        const widest = s.width.resolveIntrinsic(none, inner.max_w, inner.min_w, inner.max_w) orelse inner.max_w;
        const least = if (s.width == .max_content) widest else inner.min_w;
        sizes = .{ least, least, widest };
    } else if (specified == null and (s.min_width != .auto or s.overflow_x.isScrollContainer())) sizes[0] = 0;
    for (&sizes) |*size| {
        size.* = extra + sizing.clampAxisWithIntrinsic(size.*, s.min_width, s.max_width, none, inner.max_w, inner.min_w, inner.max_w, s.box_sizing, own);
    }
    return .{ .automatic = sizes[0], .min_w = sizes[1], .max_w = sizes[2] };
}

pub fn resolveShrinkToFitWidth(
    tree: *const LayoutTree,
    id: NodeId,
    containing_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) box.LayoutError!f32 {
    const s = tree.nodes.items[id].style;
    if (s.width != .auto) {
        return resolveNodeContentWidth(tree, id, containing_w, containing_h, measurer, depth);
    }
    if (s.height != .auto and s.effectiveAspectRatio() != null) {
        return resolveBlockContentWidthWithHeight(s, containing_w, containing_h);
    }
    const iw: struct { min_w: f32, max_w: f32 } = if (s.container_type != .normal)
        .{ .min_w = 0.0, .max_w = 0.0 }
    else blk: {
        const m = try intrinsic_width.measureNodeIntrinsicWidths(tree, id, measurer, depth);
        break :blk .{ .min_w = m.min_w, .max_w = m.max_w };
    };
    const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
    const avail_inner = @max(0.0, containing_w - extra_h);
    const stf = @min(@max(iw.min_w, avail_inner), iw.max_w);
    return sizing.clampAxisWithIntrinsic(
        stf,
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

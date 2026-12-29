//! SVG images.
//!
//! Module map
//! - xml: the XML reader. svg: the document, presentation attributes, colours and gradients.
//! - path: path data. transform: matrices.
//! - raster: the tree, shapes and clips. fill: polygons to pixels. layer: opacity groups.
//! - stroke: stroke outlines. gradient_paint: gradient colours. bounds: bounding boxes.
//! - trig: sines that are the same everywhere. work: the limit of a render.

pub const xml = @import("xml.zig");
pub const transform = @import("transform.zig");
pub const path = @import("path.zig");
pub const svg = @import("svg.zig");
pub const raster = @import("raster.zig");

const Limits = svg.Limits;
const Image = raster.Image;

/// Parses and renders in one step. A null `width` or `height` takes the
/// document's own size. The caller frees the image with `deinit`.
///
/// Not supported, and ignored without an error:
/// - text, `image`, `foreignObject`, markers, patterns, masks, filters, blend modes
///   and animation.
/// - `style` elements with their selectors, `!important`, and units that depend on
///   a font or a window. `style` attributes work.
/// - `symbol`, `a` and `switch`: they and what is in them draw nothing.
/// - A nested `svg` is a group: its position, size and viewBox have no effect.
/// - In a clip path: `use`, groups, text, `clip-rule`, and a `clip-path` of its own
///   or of its children. Its shapes are filled with the nonzero rule.
/// - Colors after `url()` for a missing gradient, which paints nothing, and
///   `currentColor` in a stop, which is black.
/// - A gradient takes from the one in its `href`, but not from the next one after
///   that. `fr` is zero.
/// - A clip path on a group without opacity clips each shape in it by itself, so
///   that shapes on top of each other add up along an antialiased edge.
/// - `vector-effect`, `paint-order`, `pathLength`, and percentages in `stroke-width`.
/// - Dash lengths after the first sixteen.
pub fn renderSvg(
    allocator: @import("std").mem.Allocator,
    source: []const u8,
    width: ?u32,
    height: ?u32,
    limits: Limits,
) !Image {
    var doc = try svg.parseDocument(allocator, source, limits);
    defer doc.deinit();
    return raster.render(allocator, &doc, width, height, limits);
}

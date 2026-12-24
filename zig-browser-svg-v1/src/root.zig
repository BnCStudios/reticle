//! SVG images.
//!
//! Module map
//! - xml: the XML reader. svg: the document, presentation attributes, colours and gradients.
//! - path: path data. transform: matrices.
//! - raster: shapes, fills and clips. stroke: stroke outlines. gradient_paint: gradient colours.

pub const xml = @import("xml.zig");
pub const transform = @import("transform.zig");
pub const path = @import("path.zig");
pub const svg = @import("svg.zig");
pub const raster = @import("raster.zig");

const Limits = svg.Limits;
const Image = raster.Image;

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

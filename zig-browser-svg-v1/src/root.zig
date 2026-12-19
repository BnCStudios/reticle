pub const xml = @import("xml.zig");
pub const transform = @import("transform.zig");
pub const path = @import("path.zig");
pub const svg = @import("svg.zig");
pub const raster = @import("raster.zig");

pub const Limits = svg.Limits;
pub const Color = svg.Color;
pub const Paint = svg.Paint;
pub const LineCap = svg.LineCap;
pub const LineJoin = svg.LineJoin;
pub const FillRule = svg.FillRule;
pub const Presentation = svg.Presentation;
pub const Document = svg.Document;
pub const Matrix = transform.Matrix;
pub const Point = path.Point;
pub const Subpath = path.Subpath;
pub const Image = raster.Image;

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

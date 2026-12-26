//! What paints the shapes of SVG. The rasterizer reads these from the markup.

const Property = @import("grammar.zig").Property;

pub const properties = [_]Property{
    .{ .name = "fill", .kind = .paint, .inherited = true, .initial = "black" },
    .{ .name = "fill-opacity", .kind = .opacity, .inherited = true, .initial = "1" },
    .{ .name = "fill-rule", .kind = .keyword, .inherited = true, .initial = "nonzero" },
    .{ .name = "stroke", .kind = .paint, .inherited = true, .initial = "none" },
    .{ .name = "stroke-dasharray", .inherited = true, .initial = "none" },
    .{ .name = "stroke-dashoffset", .inherited = true, .initial = "0px" },
    .{ .name = "stroke-linecap", .kind = .keyword, .inherited = true, .initial = "butt" },
    .{ .name = "stroke-linejoin", .kind = .keyword, .inherited = true, .initial = "miter" },
    .{ .name = "stroke-miterlimit", .kind = .number, .inherited = true, .initial = "4" },
    .{ .name = "stroke-opacity", .kind = .opacity, .inherited = true, .initial = "1" },
    .{ .name = "stroke-width", .inherited = true, .initial = "1px" },
    .{ .name = "stop-color", .kind = .color, .initial = "black" },
    .{ .name = "stop-opacity", .kind = .opacity, .initial = "1" },
    .{ .name = "text-anchor", .kind = .keyword, .inherited = true, .initial = "start" },
};

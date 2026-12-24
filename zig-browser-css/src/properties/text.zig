const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "color", .supports = grammar.colorValue, .inherited = true, .initial = "black" },
    .{ .name = "caret-color", .supports = grammar.colorValue, .inherited = true },
    .{ .name = "text-align", .supports = grammar.keywords(&.{ "left", "right", "center", "justify", "start", "end" }), .inherited = true, .initial = "start" },
    .{ .name = "text-indent", .supports = grammar.lengthValue },
    .{ .name = "letter-spacing", .supports = grammar.lengthValue },
    .{ .name = "word-spacing", .supports = grammar.lengthValue },
    .{ .name = "line-height", .supports = grammar.numberValue, .inherited = true, .initial = "normal" },
    .{ .name = "text-decoration", .supports = grammar.anyValue },
    .{ .name = "text-transform", .supports = grammar.anyValue },
    .{ .name = "white-space", .supports = grammar.anyValue },
    .{ .name = "word-break", .supports = grammar.anyValue },
    .{ .name = "overflow-wrap", .supports = grammar.anyValue },
    .{ .name = "vertical-align", .supports = grammar.anyValue },
    .{ .name = "content", .supports = grammar.anyValue },
    .{ .name = "list-style", .supports = grammar.anyValue },
    .{ .name = "list-style-type", .supports = grammar.anyValue },
};

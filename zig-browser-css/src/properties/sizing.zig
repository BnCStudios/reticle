const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "width", .supports = grammar.lengthValue },
    .{ .name = "height", .supports = grammar.lengthValue },
    .{ .name = "min-width", .supports = grammar.lengthValue },
    .{ .name = "max-width", .supports = grammar.lengthValue },
    .{ .name = "min-height", .supports = grammar.lengthValue },
    .{ .name = "max-height", .supports = grammar.lengthValue },
    .{ .name = "box-sizing", .supports = grammar.keywords(&.{ "content-box", "border-box" }) },
    .{ .name = "aspect-ratio", .supports = grammar.anyValue },
    .{ .name = "object-fit", .supports = grammar.anyValue },
};

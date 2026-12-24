const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "opacity", .supports = grammar.numberValue },
    .{ .name = "transform", .supports = grammar.anyValue },
};

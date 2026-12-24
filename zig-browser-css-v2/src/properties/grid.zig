const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "grid-template-columns", .supports = grammar.anyValue },
    .{ .name = "grid-template-rows", .supports = grammar.anyValue },
    .{ .name = "grid-column", .supports = grammar.anyValue },
    .{ .name = "grid-row", .supports = grammar.anyValue },
    .{ .name = "grid-area", .supports = grammar.anyValue },
    .{ .name = "grid-auto-flow", .supports = grammar.anyValue },
    .{ .name = "grid-auto-columns", .supports = grammar.anyValue },
    .{ .name = "grid-auto-rows", .supports = grammar.anyValue },
};

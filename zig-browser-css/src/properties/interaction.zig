const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "cursor", .supports = grammar.anyValue },
    .{ .name = "pointer-events", .supports = grammar.anyValue },
    .{ .name = "user-select", .supports = grammar.anyValue },
};

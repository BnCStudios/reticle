const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "transition", .supports = grammar.anyValue },
    .{ .name = "transition-property", .supports = grammar.anyValue },
    .{ .name = "transition-duration", .supports = grammar.anyValue },
    .{ .name = "transition-timing-function", .supports = grammar.anyValue },
    .{ .name = "transition-delay", .supports = grammar.anyValue },
    .{ .name = "animation", .supports = grammar.anyValue },
    .{ .name = "animation-name", .supports = grammar.anyValue },
    .{ .name = "animation-duration", .supports = grammar.anyValue },
    .{ .name = "animation-timing-function", .supports = grammar.anyValue },
    .{ .name = "animation-delay", .supports = grammar.anyValue },
    .{ .name = "animation-iteration-count", .supports = grammar.anyValue },
    .{ .name = "animation-direction", .supports = grammar.anyValue },
    .{ .name = "animation-fill-mode", .supports = grammar.anyValue },
    .{ .name = "animation-play-state", .supports = grammar.anyValue },
};

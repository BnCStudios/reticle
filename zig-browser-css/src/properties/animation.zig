const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "transition", .supports = grammar.anyValue },
    .{ .name = "transition-property", .supports = grammar.anyValue, .initial = "all" },
    .{ .name = "transition-duration", .supports = grammar.anyValue, .initial = "0s" },
    .{ .name = "transition-timing-function", .supports = grammar.anyValue, .initial = "ease" },
    .{ .name = "transition-delay", .supports = grammar.anyValue, .initial = "0s" },
    .{ .name = "animation", .supports = grammar.anyValue },
    .{ .name = "animation-name", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "animation-duration", .supports = grammar.anyValue, .initial = "0s" },
    .{ .name = "animation-timing-function", .supports = grammar.anyValue, .initial = "ease" },
    .{ .name = "animation-delay", .supports = grammar.anyValue, .initial = "0s" },
    .{ .name = "animation-iteration-count", .supports = grammar.anyValue, .initial = "1" },
    .{ .name = "animation-direction", .supports = grammar.anyValue, .initial = "normal" },
    .{ .name = "animation-fill-mode", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "animation-play-state", .supports = grammar.anyValue, .initial = "running" },
};

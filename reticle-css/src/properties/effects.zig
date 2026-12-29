const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "opacity", .supports = grammar.numberValue, .kind = .opacity, .initial = "1" },
    .{ .name = "transform", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "transform-origin", .supports = grammar.anyValue, .initial = "50% 50%" },
    .{ .name = "translate", .supports = grammar.anyValue, .kind = .individual_transform, .initial = "none" },
    .{ .name = "rotate", .supports = grammar.anyValue, .kind = .individual_transform, .initial = "none" },
    .{ .name = "scale", .supports = grammar.anyValue, .kind = .individual_transform, .initial = "none" },
    .{ .name = "filter", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "mix-blend-mode", .supports = grammar.anyValue, .kind = .keyword, .initial = "normal" },
    .{ .name = "isolation", .supports = grammar.keywords(&.{ "auto", "isolate" }), .kind = .keyword, .initial = "auto" },
};

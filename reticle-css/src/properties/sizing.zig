const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "width", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "height", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "min-width", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "max-width", .supports = grammar.lengthValue, .kind = .length, .initial = "none" },
    .{ .name = "min-height", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "max-height", .supports = grammar.lengthValue, .kind = .length, .initial = "none" },
    .{ .name = "box-sizing", .supports = grammar.keywords(&.{ "content-box", "border-box" }), .kind = .keyword, .initial = "content-box" },
    .{ .name = "aspect-ratio", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "object-fit", .supports = grammar.anyValue, .kind = .keyword, .initial = "fill" },
    .{ .name = "object-position", .supports = grammar.anyValue, .initial = "50% 50%" },
};

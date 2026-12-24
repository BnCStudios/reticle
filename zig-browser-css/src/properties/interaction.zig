const grammar = @import("grammar.zig");

const Property = grammar.Property;

pub const properties = [_]Property{
    .{ .name = "cursor", .supports = grammar.anyValue, .inherited = true, .initial = "auto" },
    .{ .name = "pointer-events", .supports = grammar.anyValue, .kind = .keyword, .inherited = true, .initial = "auto" },
    .{ .name = "user-select", .supports = grammar.anyValue, .kind = .keyword, .initial = "auto" },
};

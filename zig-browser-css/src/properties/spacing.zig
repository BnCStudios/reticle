const grammar = @import("grammar.zig");

const Property = grammar.Property;

const margins = [4][]const u8{ "margin-top", "margin-right", "margin-bottom", "margin-left" };
const paddings = [4][]const u8{ "padding-top", "padding-right", "padding-bottom", "padding-left" };

pub const properties = [_]Property{
    .{ .name = "margin", .supports = grammar.lengthsValue, .expand = grammar.expandSides(margins), .longhands = &margins, .join = .box },
    .{ .name = "margin-top", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "margin-right", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "margin-bottom", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "margin-left", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "padding", .supports = grammar.lengthsValue, .expand = grammar.expandSides(paddings), .longhands = &paddings, .join = .box },
    .{ .name = "padding-top", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "padding-right", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "padding-bottom", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "padding-left", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
};

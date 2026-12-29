const grammar = @import("grammar.zig");

const Property = grammar.Property;

const overflow = grammar.keywords(&.{ "visible", "hidden", "scroll", "auto", "clip" });
const insets = [4][]const u8{ "top", "right", "bottom", "left" };
const overflows = [2][]const u8{ "overflow-x", "overflow-y" };

pub const properties = [_]Property{
    .{ .name = "display", .supports = grammar.keywords(&.{
        "block",              "inline",             "inline-block",  "flex",         "inline-flex",
        "grid",               "inline-grid",        "none",          "table",        "table-row",
        "table-cell",         "list-item",          "contents",      "flow-root",    "inline-table",
        "table-header-group", "table-footer-group", "table-caption", "table-column", "table-column-group",
        "table-row-group",
    }), .kind = .keyword, .initial = "inline" },
    .{ .name = "position", .supports = grammar.keywords(&.{ "static", "relative", "absolute", "fixed", "sticky" }), .kind = .keyword, .initial = "static" },
    .{ .name = "inset", .supports = grammar.lengthsValue, .expand = grammar.expandSides(insets), .longhands = &insets, .join = .box },
    .{ .name = "top", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "right", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "bottom", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "left", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "z-index", .supports = grammar.numberValue, .kind = .integer, .initial = "auto" },
    .{ .name = "float", .supports = grammar.anyValue, .kind = .keyword, .initial = "none" },
    .{ .name = "clear", .supports = grammar.anyValue, .kind = .keyword, .initial = "none" },
    .{ .name = "overflow", .supports = overflow, .expand = grammar.expandPair(overflows), .longhands = &overflows, .join = .pair },
    .{ .name = "overflow-x", .supports = overflow, .kind = .keyword, .initial = "visible" },
    .{ .name = "overflow-y", .supports = overflow, .kind = .keyword, .initial = "visible" },
    .{ .name = "visibility", .supports = grammar.keywords(&.{ "visible", "hidden", "collapse" }), .kind = .keyword, .inherited = true, .initial = "visible" },
};

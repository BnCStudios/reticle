const std = @import("std");
const grammar = @import("grammar.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const expandBox4 = grammar.expandBox4;

const overflow = grammar.keywords(&.{ "visible", "hidden", "scroll", "auto", "clip" });

pub const properties = [_]Property{
    .{ .name = "display", .supports = grammar.keywords(&.{
        "block",      "inline",      "inline-block", "flex",      "inline-flex",
        "grid",       "inline-grid", "none",         "table",     "table-row",
        "table-cell", "list-item",   "contents",     "flow-root",
    }) },
    .{ .name = "position", .supports = grammar.keywords(&.{ "static", "relative", "absolute", "fixed", "sticky" }) },
    .{ .name = "inset", .supports = grammar.lengthsValue, .expand = expandInset },
    .{ .name = "top", .supports = grammar.lengthValue },
    .{ .name = "right", .supports = grammar.lengthValue },
    .{ .name = "bottom", .supports = grammar.lengthValue },
    .{ .name = "left", .supports = grammar.lengthValue },
    .{ .name = "z-index", .supports = grammar.numberValue },
    .{ .name = "float", .supports = grammar.anyValue },
    .{ .name = "clear", .supports = grammar.anyValue },
    .{ .name = "overflow", .supports = overflow },
    .{ .name = "overflow-x", .supports = overflow },
    .{ .name = "overflow-y", .supports = overflow },
    .{ .name = "visibility", .supports = grammar.keywords(&.{ "visible", "hidden", "collapse" }), .inherited = true, .initial = "visible" },
};

fn expandInset(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    return try expandBox4(allocator, value, "top", "right", "bottom", "left");
}

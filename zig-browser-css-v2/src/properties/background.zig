const std = @import("std");
const grammar = @import("grammar.zig");
const color_mod = @import("../color.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const splitValueTokens = grammar.splitValueTokens;
const parseColor = color_mod.parseColor;

pub const properties = [_]Property{
    .{ .name = "background", .supports = grammar.anyValue, .expand = expandBackground },
    .{ .name = "background-color", .supports = grammar.colorValue },
    .{ .name = "background-image", .supports = grammar.anyValue },
    .{ .name = "background-size", .supports = grammar.anyValue },
    .{ .name = "background-position", .supports = grammar.anyValue },
    .{ .name = "background-repeat", .supports = grammar.anyValue },
};

fn expandBackground(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0) return null;

    var color: []const u8 = "transparent";
    var image: []const u8 = "none";

    for (toks) |t| {
        if (std.ascii.startsWithIgnoreCase(t, "url(") or
            std.ascii.startsWithIgnoreCase(t, "linear-gradient(") or
            std.ascii.startsWithIgnoreCase(t, "radial-gradient("))
        {
            image = t;
        } else if (std.ascii.eqlIgnoreCase(t, "none")) {
            image = "none";
        } else if (parseColor(t) != null or std.ascii.startsWithIgnoreCase(t, "var(")) {
            color = t;
        }
    }

    const out = try allocator.alloc(PropertyDecl, 2);
    out[0] = .{ .property = "background-color", .value = color };
    out[1] = .{ .property = "background-image", .value = image };
    return out;
}

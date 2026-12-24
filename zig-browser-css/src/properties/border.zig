const std = @import("std");
const grammar = @import("grammar.zig");
const source_text = @import("../source_text.zig");
const length_value = @import("../length_value.zig");
const color_mod = @import("../color.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const expandBox4 = grammar.expandBox4;
const splitValueTokens = grammar.splitValueTokens;
const parseLength = length_value.parseLength;
const parseColor = color_mod.parseColor;

pub const properties = [_]Property{
    .{ .name = "border", .supports = grammar.anyValue, .expand = expandBorder },
    .{ .name = "border-top", .supports = grammar.anyValue },
    .{ .name = "border-right", .supports = grammar.anyValue },
    .{ .name = "border-bottom", .supports = grammar.anyValue },
    .{ .name = "border-left", .supports = grammar.anyValue },
    .{ .name = "border-width", .supports = grammar.lengthsValue },
    .{ .name = "border-style", .supports = grammar.anyValue },
    .{ .name = "border-color", .supports = grammar.colorValue },
    .{ .name = "border-top-color", .supports = grammar.colorValue },
    .{ .name = "border-right-color", .supports = grammar.colorValue },
    .{ .name = "border-bottom-color", .supports = grammar.colorValue },
    .{ .name = "border-left-color", .supports = grammar.colorValue },
    .{ .name = "border-radius", .supports = grammar.lengthsValue, .expand = expandBorderRadius },
    .{ .name = "outline", .supports = grammar.anyValue },
    .{ .name = "outline-color", .supports = grammar.colorValue },
    .{ .name = "box-shadow", .supports = grammar.anyValue },
};

fn expandBorder(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0) return null;

    var width: []const u8 = "medium";
    var style: []const u8 = "none";
    var color: []const u8 = "currentColor";

    if (toks.len == 1 and std.ascii.eqlIgnoreCase(toks[0], "none")) {
        width = "0";
        style = "none";
    } else {
        for (toks) |t| {
            if (isBorderStyle(t)) {
                style = t;
            } else if (parseLength(t) != null or isBorderWidthKeyword(t)) {
                width = t;
            } else if (parseColor(t) != null or std.ascii.startsWithIgnoreCase(t, "var(")) {
                color = t;
            }
        }
    }

    const out = try allocator.alloc(PropertyDecl, 3);
    out[0] = .{ .property = "border-width", .value = width };
    out[1] = .{ .property = "border-style", .value = style };
    out[2] = .{ .property = "border-color", .value = color };
    return out;
}

fn expandBorderRadius(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    // Support CSS `border-radius: h1 h2 ... / v1 v2 ...` by expanding the horizontal radii
    // while rejecting malformed multi-slash values.
    var horiz = source_text.trimCss(value);
    if (std.mem.indexOfScalar(u8, horiz, '/')) |slash| {
        const after = source_text.trimCss(horiz[slash + 1 ..]);
        if (after.len == 0 or std.mem.indexOfScalar(u8, after, '/') != null) return null;
        horiz = source_text.trimCss(horiz[0..slash]);
    }
    return try expandBox4(
        allocator,
        horiz,
        "border-top-left-radius",
        "border-top-right-radius",
        "border-bottom-right-radius",
        "border-bottom-left-radius",
    );
}

fn isBorderStyle(s: []const u8) bool {
    const styles = [_][]const u8{
        "none", "hidden", "dotted", "dashed", "solid", "double", "groove", "ridge", "inset", "outset",
    };
    for (styles) |st| {
        if (std.ascii.eqlIgnoreCase(s, st)) return true;
    }
    return false;
}

fn isBorderWidthKeyword(s: []const u8) bool {
    return std.ascii.eqlIgnoreCase(s, "thin") or
        std.ascii.eqlIgnoreCase(s, "medium") or
        std.ascii.eqlIgnoreCase(s, "thick");
}

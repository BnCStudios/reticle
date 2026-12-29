const std = @import("std");
const grammar = @import("grammar.zig");
const source_text = @import("../source_text.zig");
const length_value = @import("../length_value.zig");
const color_mod = @import("../color.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const Error = std.mem.Allocator.Error;

const lineStyle = grammar.keywords(&line_styles);
const lineWidth = grammar.keywordOr(&line_widths, grammar.lengthValue);

const line_styles = [_][]const u8{
    "none", "hidden", "dotted", "dashed", "solid", "double", "groove", "ridge", "inset", "outset",
};
const line_widths = [_][]const u8{ "thin", "medium", "thick" };

const top = [3][]const u8{ "border-top-width", "border-top-style", "border-top-color" };
const right = [3][]const u8{ "border-right-width", "border-right-style", "border-right-color" };
const bottom = [3][]const u8{ "border-bottom-width", "border-bottom-style", "border-bottom-color" };
const left = [3][]const u8{ "border-left-width", "border-left-style", "border-left-color" };
const all_sides = top ++ right ++ bottom ++ left;
const widths = [4][]const u8{ top[0], right[0], bottom[0], left[0] };
const styles = [4][]const u8{ top[1], right[1], bottom[1], left[1] };
const colors = [4][]const u8{ top[2], right[2], bottom[2], left[2] };
const outline = [3][]const u8{ "outline-width", "outline-style", "outline-color" };
const radii = [4][]const u8{ "border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius" };

pub const properties = [_]Property{
    .{ .name = "border", .supports = grammar.anyValue, .expand = expandLine(&all_sides), .longhands = &all_sides, .join = .border },
    .{ .name = "border-top", .supports = grammar.anyValue, .expand = expandLine(&top), .longhands = &top, .join = .list },
    .{ .name = "border-right", .supports = grammar.anyValue, .expand = expandLine(&right), .longhands = &right, .join = .list },
    .{ .name = "border-bottom", .supports = grammar.anyValue, .expand = expandLine(&bottom), .longhands = &bottom, .join = .list },
    .{ .name = "border-left", .supports = grammar.anyValue, .expand = expandLine(&left), .longhands = &left, .join = .list },
    .{ .name = "border-width", .supports = grammar.lengthsValue, .expand = grammar.expandSides(widths), .longhands = &widths, .join = .box },
    .{ .name = "border-style", .supports = grammar.anyValue, .expand = grammar.expandSides(styles), .longhands = &styles, .join = .box },
    .{ .name = "border-color", .supports = grammar.colorValue, .expand = grammar.expandSides(colors), .longhands = &colors, .join = .box },
    .{ .name = "border-top-width", .supports = lineWidth, .kind = .line_width, .initial = "medium" },
    .{ .name = "border-right-width", .supports = lineWidth, .kind = .line_width, .initial = "medium" },
    .{ .name = "border-bottom-width", .supports = lineWidth, .kind = .line_width, .initial = "medium" },
    .{ .name = "border-left-width", .supports = lineWidth, .kind = .line_width, .initial = "medium" },
    .{ .name = "border-top-style", .supports = lineStyle, .kind = .keyword, .initial = "none" },
    .{ .name = "border-right-style", .supports = lineStyle, .kind = .keyword, .initial = "none" },
    .{ .name = "border-bottom-style", .supports = lineStyle, .kind = .keyword, .initial = "none" },
    .{ .name = "border-left-style", .supports = lineStyle, .kind = .keyword, .initial = "none" },
    .{ .name = "border-top-color", .supports = grammar.colorValue, .kind = .color, .initial = "currentcolor" },
    .{ .name = "border-right-color", .supports = grammar.colorValue, .kind = .color, .initial = "currentcolor" },
    .{ .name = "border-bottom-color", .supports = grammar.colorValue, .kind = .color, .initial = "currentcolor" },
    .{ .name = "border-left-color", .supports = grammar.colorValue, .kind = .color, .initial = "currentcolor" },
    .{ .name = "border-radius", .supports = grammar.lengthsValue, .expand = expandBorderRadius, .longhands = &radii, .join = .radii },
    .{ .name = "border-top-left-radius", .supports = grammar.lengthsValue, .kind = .length_pair, .initial = "0px" },
    .{ .name = "border-top-right-radius", .supports = grammar.lengthsValue, .kind = .length_pair, .initial = "0px" },
    .{ .name = "border-bottom-right-radius", .supports = grammar.lengthsValue, .kind = .length_pair, .initial = "0px" },
    .{ .name = "border-bottom-left-radius", .supports = grammar.lengthsValue, .kind = .length_pair, .initial = "0px" },
    .{ .name = "outline", .supports = grammar.anyValue, .expand = expandLine(&outline), .longhands = &outline, .join = .outline },
    .{ .name = "outline-width", .supports = lineWidth, .kind = .line_width, .initial = "medium" },
    .{ .name = "outline-style", .supports = grammar.keywordOr(&.{"auto"}, lineStyle), .kind = .keyword, .initial = "none" },
    .{ .name = "outline-color", .supports = grammar.keywordOr(&.{"invert"}, grammar.colorValue), .kind = .color, .initial = "currentcolor" },
    .{ .name = "outline-offset", .supports = grammar.lengthValue, .kind = .length, .initial = "0px" },
    .{ .name = "box-shadow", .supports = grammar.anyValue, .kind = .shadow, .initial = "none" },
};

/// A width, a style and a colour in any order, for each side that `longhands` lists. One value that
/// is none of them makes the declaration invalid.
pub fn expandLine(comptime longhands: []const []const u8) *const fn (std.mem.Allocator, []const u8) Error!?[]PropertyDecl {
    return &struct {
        fn expand(allocator: std.mem.Allocator, value: []const u8) Error!?[]PropertyDecl {
            const toks = try grammar.splitValueTokens(allocator, value);
            defer allocator.free(toks);
            if (toks.len == 0 or toks.len > 3) return null;

            var line = [3][]const u8{ "medium", "none", "currentcolor" };
            for (toks) |t| {
                if (source_text.matchesAnyIgnoreCase(t, &line_styles) or
                    (comptime longhands.len == outline.len and longhands[0].ptr == outline[0].ptr) and std.ascii.eqlIgnoreCase(t, "auto"))
                {
                    line[1] = t;
                } else if (length_value.parseLength(t) != null or source_text.matchesAnyIgnoreCase(t, &line_widths)) {
                    line[0] = t;
                } else if (color_mod.parseColor(t) != null or std.ascii.eqlIgnoreCase(t, "invert")) {
                    line[2] = t;
                } else return null;
            }
            const out = try allocator.alloc(PropertyDecl, longhands.len);
            for (out, longhands, 0..) |*o, name, i| o.* = .{ .property = name, .value = line[i % 3] };
            return out;
        }
    }.expand;
}

/// `h1 h2 ... / v1 v2 ...`: a corner with two different radii gets both.
fn expandBorderRadius(allocator: std.mem.Allocator, value: []const u8) Error!?[]PropertyDecl {
    var horizontal = source_text.trimCss(value);
    var vertical: ?[]const u8 = null;
    if (std.mem.findScalar(u8, horizontal, '/')) |slash| {
        const after = source_text.trimCss(horizontal[slash + 1 ..]);
        if (after.len == 0 or std.mem.findScalar(u8, after, '/') != null) return null;
        horizontal = source_text.trimCss(horizontal[0..slash]);
        vertical = after;
    }
    const out = (try grammar.expandBox4(allocator, horizontal, radii[0], radii[1], radii[2], radii[3])) orelse return null;
    errdefer allocator.free(out);
    if (vertical) |v| {
        const seconds = (try grammar.expandBox4(allocator, v, radii[0], radii[1], radii[2], radii[3])) orelse {
            allocator.free(out);
            return null;
        };
        defer allocator.free(seconds);
        for (out, seconds) |*o, s| {
            if (!std.mem.eql(u8, o.value, s.value)) o.second = s.value;
        }
    }
    return out;
}

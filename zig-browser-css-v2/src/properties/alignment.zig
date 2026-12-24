const std = @import("std");
const grammar = @import("grammar.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const splitValueTokens = grammar.splitValueTokens;

const alignment = grammar.keywords(&.{
    "flex-start",    "flex-end",     "start",        "end",     "center",
    "space-between", "space-around", "space-evenly", "stretch", "baseline",
    "normal",        "auto",
});

pub const properties = [_]Property{
    .{ .name = "justify-content", .supports = alignment },
    .{ .name = "align-items", .supports = alignment },
    .{ .name = "align-content", .supports = alignment },
    .{ .name = "align-self", .supports = alignment },
    .{ .name = "justify-items", .supports = alignment },
    .{ .name = "justify-self", .supports = alignment },
    .{ .name = "place-items", .supports = alignment },
    .{ .name = "place-content", .supports = alignment },
    .{ .name = "gap", .supports = grammar.lengthsValue, .expand = expandGap },
    .{ .name = "row-gap", .supports = grammar.lengthValue },
    .{ .name = "column-gap", .supports = grammar.lengthValue },
};

fn expandGap(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 2) return null;

    const out = try allocator.alloc(PropertyDecl, 2);
    out[0] = .{ .property = "row-gap", .value = toks[0] };
    out[1] = .{ .property = "column-gap", .value = if (toks.len == 2) toks[1] else toks[0] };
    return out;
}

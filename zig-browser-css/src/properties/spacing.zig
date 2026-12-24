const std = @import("std");
const grammar = @import("grammar.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const expandBox4 = grammar.expandBox4;

pub const properties = [_]Property{
    .{ .name = "margin", .supports = grammar.lengthsValue, .expand = expandMargin },
    .{ .name = "margin-top", .supports = grammar.lengthValue },
    .{ .name = "margin-right", .supports = grammar.lengthValue },
    .{ .name = "margin-bottom", .supports = grammar.lengthValue },
    .{ .name = "margin-left", .supports = grammar.lengthValue },
    .{ .name = "padding", .supports = grammar.lengthsValue, .expand = expandPadding },
    .{ .name = "padding-top", .supports = grammar.lengthValue },
    .{ .name = "padding-right", .supports = grammar.lengthValue },
    .{ .name = "padding-bottom", .supports = grammar.lengthValue },
    .{ .name = "padding-left", .supports = grammar.lengthValue },
};

fn expandMargin(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    return try expandBox4(allocator, value, "margin-top", "margin-right", "margin-bottom", "margin-left");
}

fn expandPadding(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    return try expandBox4(allocator, value, "padding-top", "padding-right", "padding-bottom", "padding-left");
}

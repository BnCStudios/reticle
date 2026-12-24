const std = @import("std");
const grammar = @import("grammar.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const splitValueTokens = grammar.splitValueTokens;
const matchesAnyIgnoreCase = @import("../source_text.zig").matchesAnyIgnoreCase;

const longhands = [_][]const u8{ "flex-grow", "flex-shrink", "flex-basis" };
const flow = [_][]const u8{ "flex-direction", "flex-wrap" };
const directions = [_][]const u8{ "row", "row-reverse", "column", "column-reverse" };
const wraps = [_][]const u8{ "nowrap", "wrap", "wrap-reverse" };

pub const properties = [_]Property{
    .{ .name = "flex", .supports = grammar.anyValue, .expand = expandFlex, .longhands = &longhands, .join = .list },
    .{ .name = "flex-flow", .supports = grammar.anyValue, .expand = expandFlexFlow, .longhands = &flow, .join = .list },
    .{ .name = "flex-direction", .supports = grammar.keywords(&directions), .kind = .keyword, .initial = "row" },
    .{ .name = "flex-wrap", .supports = grammar.keywords(&wraps), .kind = .keyword, .initial = "nowrap" },
    .{ .name = "flex-grow", .supports = grammar.numberValue, .kind = .number, .initial = "0" },
    .{ .name = "flex-shrink", .supports = grammar.numberValue, .kind = .number, .initial = "1" },
    .{ .name = "flex-basis", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "order", .supports = grammar.numberValue, .kind = .integer, .initial = "0" },
};

fn expandFlexFlow(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 2) return null;
    var values = [_][]const u8{ "row", "nowrap" };
    for (toks) |t| {
        if (matchesAnyIgnoreCase(t, &directions)) {
            values[0] = t;
        } else if (matchesAnyIgnoreCase(t, &wraps)) {
            values[1] = t;
        } else return null;
    }
    return grammar.assign(allocator, &flow, &values);
}

fn expandFlex(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 3) return null;

    var grow: []const u8 = "0";
    var shrink: []const u8 = "1";
    var basis: []const u8 = "auto";

    if (toks.len == 1) {
        if (std.ascii.eqlIgnoreCase(toks[0], "none")) {
            grow = "0";
            shrink = "0";
            basis = "auto";
        } else if (std.ascii.eqlIgnoreCase(toks[0], "initial")) {
            grow = "0";
            shrink = "1";
            basis = "auto";
        } else if (std.ascii.eqlIgnoreCase(toks[0], "auto")) {
            grow = "1";
            shrink = "1";
            basis = "auto";
        } else if (isPlainNumber(toks[0])) {
            grow = toks[0];
            shrink = "1";
            basis = "0%";
        } else {
            grow = "1";
            shrink = "1";
            basis = toks[0];
        }
    } else if (toks.len == 2) {
        if (isPlainNumber(toks[0])) {
            grow = toks[0];
            if (isPlainNumber(toks[1])) {
                shrink = toks[1];
                basis = "0%";
            } else {
                shrink = "1";
                basis = toks[1];
            }
        } else {
            return null;
        }
    } else {
        grow = toks[0];
        shrink = toks[1];
        basis = toks[2];
    }

    const out = try allocator.alloc(PropertyDecl, 3);
    out[0] = .{ .property = "flex-grow", .value = grow };
    out[1] = .{ .property = "flex-shrink", .value = shrink };
    out[2] = .{ .property = "flex-basis", .value = basis };
    return out;
}

fn isPlainNumber(s: []const u8) bool {
    _ = std.fmt.parseFloat(f32, s) catch return false;
    return true;
}

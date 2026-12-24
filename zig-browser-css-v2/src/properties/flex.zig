const std = @import("std");
const grammar = @import("grammar.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const splitValueTokens = grammar.splitValueTokens;

pub const properties = [_]Property{
    .{ .name = "flex", .supports = grammar.anyValue, .expand = expandFlex },
    .{ .name = "flex-flow", .supports = grammar.anyValue },
    .{ .name = "flex-direction", .supports = grammar.keywords(&.{ "row", "row-reverse", "column", "column-reverse" }) },
    .{ .name = "flex-wrap", .supports = grammar.keywords(&.{ "nowrap", "wrap", "wrap-reverse" }) },
    .{ .name = "flex-grow", .supports = grammar.numberValue },
    .{ .name = "flex-shrink", .supports = grammar.numberValue },
    .{ .name = "flex-basis", .supports = grammar.lengthValue },
    .{ .name = "order", .supports = grammar.numberValue },
};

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

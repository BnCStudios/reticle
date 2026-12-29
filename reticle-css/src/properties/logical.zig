//! The properties that name a side by the direction of the text. They take the values of the
//! physical ones that they stand for.

const std = @import("std");
const border = @import("border.zig");
const grammar = @import("grammar.zig");
const logical = @import("../logical.zig");

const Property = grammar.Property;

const physical = @import("sizing.zig").properties ++ @import("spacing.zig").properties ++ @import("positioning.zig").properties ++ border.properties;

const longhands = blk: {
    @setEvalBranchQuota(200_000);
    var out: [logical.all.len]Property = undefined;
    for (&out, logical.all) |*to, longhand| {
        to.* = for (physical) |p| {
            if (std.mem.eql(u8, p.name, longhand.physical[0])) break p;
        } else unreachable;
        to.name = longhand.name;
    }
    break :blk out;
};

const axes = [_][]const u8{ "block", "inline" };

/// `margin-inline` and the like.
fn pairs(comptime before: []const u8, comptime after: []const u8, comptime supports: *const fn ([]const u8) bool) [2]Property {
    var out: [2]Property = undefined;
    for (&out, axes) |*to, axis| {
        const two = [2][]const u8{ before ++ axis ++ "-start" ++ after, before ++ axis ++ "-end" ++ after };
        to.* = .{ .name = before ++ axis ++ after, .supports = supports, .expand = grammar.expandPair(two), .longhands = &two, .join = .pair };
    }
    return out;
}

fn lineOf(comptime side: []const u8) [3][]const u8 {
    return .{ side ++ "-width", side ++ "-style", side ++ "-color" };
}

/// `border-inline`, `border-inline-start` and the like.
const lines = blk: {
    var out: []const Property = &.{};
    for (axes) |axis| {
        const start = lineOf("border-" ++ axis ++ "-start");
        const end = lineOf("border-" ++ axis ++ "-end");
        const both = start ++ end;
        out = out ++ [_]Property{
            .{ .name = "border-" ++ axis ++ "-start", .supports = grammar.anyValue, .expand = border.expandLine(&start), .longhands = &start, .join = .list },
            .{ .name = "border-" ++ axis ++ "-end", .supports = grammar.anyValue, .expand = border.expandLine(&end), .longhands = &end, .join = .list },
            .{ .name = "border-" ++ axis, .supports = grammar.anyValue, .expand = border.expandLine(&both), .longhands = &both, .join = .border },
        };
    }
    break :blk out[0..out.len].*;
};

pub const properties = longhands ++ lines ++
    pairs("margin-", "", grammar.lengthsValue) ++ pairs("padding-", "", grammar.lengthsValue) ++ pairs("inset-", "", grammar.lengthsValue) ++
    pairs("border-", "-width", grammar.lengthsValue) ++ pairs("border-", "-style", grammar.anyValue) ++ pairs("border-", "-color", grammar.colorValue);

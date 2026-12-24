const std = @import("std");
const grammar = @import("properties/grammar.zig");

pub const Property = grammar.Property;
pub const PropertyDecl = grammar.PropertyDecl;

/// Every known property, by family. A name appears once.
const families = [_][]const Property{
    &@import("properties/sizing.zig").properties,
    &@import("properties/spacing.zig").properties,
    &@import("properties/positioning.zig").properties,
    &@import("properties/flex.zig").properties,
    &@import("properties/alignment.zig").properties,
    &@import("properties/grid.zig").properties,
    &@import("properties/background.zig").properties,
    &@import("properties/border.zig").properties,
    &@import("properties/text.zig").properties,
    &@import("properties/font.zig").properties,
    &@import("properties/effects.zig").properties,
    &@import("properties/animation.zig").properties,
    &@import("properties/container.zig").properties,
    &@import("properties/interaction.zig").properties,
};

const table = blk: {
    @setEvalBranchQuota(100_000);
    var all: []const Property = &.{};
    for (families) |family| all = all ++ family;
    break :blk all[0..all.len].*;
};

/// Every property at the place its name hashes to, or at the next free one.
const by_name = blk: {
    @setEvalBranchQuota(1_000_000);
    var places: [2048]?*const Property = @splat(null);
    for (&table) |*p| {
        var at = placeOf(p.name);
        while (places[at]) |other| : (at = (at + 1) % places.len) {
            if (std.mem.eql(u8, other.name, p.name)) @compileError("two properties called " ++ p.name);
        }
        places[at] = p;
    }
    break :blk places;
};

fn placeOf(name: []const u8) usize {
    var hash: u32 = 2166136261;
    for (name) |c| hash = (hash ^ c) *% 16777619;
    return (hash ^ (hash >> 15)) % 2048;
}

fn lookUp(name: []const u8) ?*const Property {
    var at = placeOf(name);
    while (by_name[at]) |p| : (at = (at + 1) % by_name.len) {
        if (std.mem.eql(u8, p.name, name)) return p;
    }
    return null;
}

pub const names = blk: {
    var all: [table.len][]const u8 = undefined;
    for (&all, &table) |*name, *p| name.* = p.name;
    break :blk all;
};

/// The names of the longhands in the order of a computed style.
pub const longhands = blk: {
    @setEvalBranchQuota(400_000);
    var sorted: [table.len][]const u8 = undefined;
    var len: usize = 0;
    for (&table) |*p| {
        if (p.initial == null) continue;
        var at = len;
        while (at > 0 and std.mem.lessThan(u8, p.name, sorted[at - 1])) : (at -= 1) sorted[at] = sorted[at - 1];
        sorted[at] = p.name;
        len += 1;
    }
    break :blk sorted[0..len].*;
};

/// The property called `name`, in any letter case.
pub fn find(name: []const u8) ?*const Property {
    if (lookUp(name)) |p| return p;
    var buf: [64]u8 = undefined;
    if (name.len > buf.len) return null;
    for (name) |c| {
        if (std.ascii.isUpper(c)) break;
    } else return null;
    return lookUp(std.ascii.lowerString(&buf, name));
}

pub fn supportsValue(name: []const u8, val: []const u8) bool {
    const p = find(name) orelse return false;
    const supports = p.supports orelse return false;
    return supports(val);
}

pub fn expandShorthand(
    allocator: std.mem.Allocator,
    property: []const u8,
    value: []const u8,
) std.mem.Allocator.Error!?[]PropertyDecl {
    const p = find(property) orelse return null;
    const expand = p.expand orelse return null;
    if (grammar.isCssWideKeyword(value) and p.longhands.len > 0) {
        const out = try allocator.alloc(PropertyDecl, p.longhands.len);
        for (out, p.longhands) |*o, name| o.* = .{ .property = name, .value = value };
        return out;
    }
    return expand(allocator, value);
}

pub fn isInheritable(property: []const u8) bool {
    if (std.mem.startsWith(u8, property, "--")) return true;
    const p = find(property) orelse return false;
    return p.inherited;
}

pub fn initialValue(property: []const u8) ?[]const u8 {
    const p = find(property) orelse return null;
    return p.initial;
}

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

const shorthands = select("expand");
const inherited = select("inherited");
const initials = select("initial");

/// The properties that set `field`, so that the cascade searches short lists.
fn select(comptime field: []const u8) []const Property {
    comptime {
        var found: []const Property = &.{};
        for (families) |family| {
            for (family) |p| {
                const set = if (@FieldType(Property, field) == bool) @field(p, field) else @field(p, field) != null;
                if (set) found = found ++ .{p};
            }
        }
        return found;
    }
}

fn findIn(list: []const Property, name: []const u8) ?*const Property {
    for (list) |*p| {
        if (std.ascii.eqlIgnoreCase(name, p.name)) return p;
    }
    return null;
}

pub fn supportsValue(name: []const u8, val: []const u8) bool {
    for (families) |family| {
        if (findIn(family, name)) |p| {
            const supports = p.supports orelse return false;
            return supports(val);
        }
    }
    return false;
}

pub fn expandShorthand(
    allocator: std.mem.Allocator,
    property: []const u8,
    value: []const u8,
) std.mem.Allocator.Error!?[]PropertyDecl {
    const p = findIn(shorthands, property) orelse return null;
    return p.expand.?(allocator, value);
}

pub fn isInheritable(property: []const u8) bool {
    if (std.mem.startsWith(u8, property, "--")) return true;
    return findIn(inherited, property) != null;
}

pub fn initialValue(property: []const u8) ?[]const u8 {
    const p = findIn(initials, property) orelse return null;
    return p.initial;
}

const std = @import("std");
const grammar = @import("grammar.zig");
const source_text = @import("../source_text.zig");
const container_query = @import("../container_query.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const isCssWideKeyword = grammar.isCssWideKeyword;
const isVarRef = grammar.isVarRef;
const isValidContainerName = container_query.isValidContainerName;
const parseContainerType = container_query.parseContainerType;

pub const properties = [_]Property{
    .{ .name = "container", .supports = supportsContainer, .expand = expandContainer, .longhands = &.{ "container-name", "container-type" }, .join = .container },
    .{ .name = "container-name", .supports = supportsName, .initial = "none" },
    .{ .name = "container-type", .supports = supportsType, .kind = .keyword, .initial = "normal" },
};

fn supportsContainer(val: []const u8) bool {
    if (isCssWideKeyword(val) or isVarRef(val)) return true;
    if (std.mem.indexOfScalar(u8, val, '/')) |slash| {
        const left = source_text.trimCss(val[0..slash]);
        const right = source_text.trimCss(val[slash + 1 ..]);
        if (left.len == 0 or right.len == 0 or std.mem.indexOfScalar(u8, right, '/') != null) return false;
        return isValidContainerName(left) and parseContainerType(right) != null;
    }
    return isValidContainerName(val);
}

fn supportsName(val: []const u8) bool {
    return isCssWideKeyword(val) or isVarRef(val) or isValidContainerName(val);
}

fn supportsType(val: []const u8) bool {
    return isCssWideKeyword(val) or isVarRef(val) or parseContainerType(val) != null;
}

fn expandContainer(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const trimmed = source_text.trimCss(value);
    if (trimmed.len == 0) return null;

    var name_part: []const u8 = trimmed;
    var type_part: []const u8 = "normal";

    if (std.mem.indexOfScalar(u8, trimmed, '/')) |slash| {
        const left = source_text.trimCss(trimmed[0..slash]);
        const right = source_text.trimCss(trimmed[slash + 1 ..]);
        if (left.len == 0 or right.len == 0) return null;
        if (std.mem.indexOfScalar(u8, right, '/') != null) return null;
        if (!isValidContainerName(left)) return null;
        if (parseContainerType(right) == null) return null;
        name_part = left;
        type_part = right;
    } else {
        if (!isValidContainerName(trimmed)) return null;
    }

    const out = try allocator.alloc(PropertyDecl, 2);
    out[0] = .{ .property = "container-name", .value = name_part };
    out[1] = .{ .property = "container-type", .value = type_part };
    return out;
}

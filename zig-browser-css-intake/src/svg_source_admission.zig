//! Source-attribute predicates; CSS winners and DOM ownership stay with intake.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const svg_shapes = @import("svg_symbols.zig");

/// Does not validate path commands; the real extractor still performs
/// that check and never synthesizes a missing or malformed source path.
pub fn directCurrentColorStroke(attrs: []const cascade.Attribute) bool {
    var stroke = false;
    var no_fill = false;
    var positive_width = false;
    for (attrs) |attr| {
        if (dom.eq(attr.name, "stroke")) {
            if (stroke or !dom.eq(attr.value, "currentColor")) return false;
            stroke = true;
        } else if (dom.eq(attr.name, "fill")) {
            if (no_fill or !dom.eq(attr.value, "none")) return false;
            no_fill = true;
        } else if (dom.eq(attr.name, "stroke-width")) {
            if (positive_width) return false;
            const width = std.fmt.parseFloat(f64, dom.trim(attr.value)) catch return false;
            if (!std.math.isFinite(width) or width <= 0 or width > 128) return false;
            positive_width = true;
        }
    }
    return stroke and no_fill and positive_width;
}

// The reset waiver is restricted to ordinary replaced-body layout with
// its own fixed SVG viewport. Inherited CSS stroke is checked separately;
// presentation stroke and per-node interactions cannot enter this scope.
pub fn onlyPassiveViewBoxAttributes(attrs: []const cascade.Attribute) bool {
    for (attrs) |attr|
        if (!dom.eq(attr.name, "xmlns") and !dom.eq(attr.name, "width") and !dom.eq(attr.name, "height") and !dom.eq(attr.name, "viewBox")) return false;
    return true;
}

pub noinline fn isClosedSourceColorPath(attrs: []const cascade.Attribute) bool {
    var segments: [svg_shapes.max_path_segments]svg_shapes.PathSegment = undefined;
    _ = svg_shapes.directOwnedCurrentColorFill(attrs, &segments) catch return false;
    return true;
}

test "stroke admission owns literals and not path commands" {
    var attrs = [_]cascade.Attribute{
        .{ .name = "d", .value = "not a path" },
        .{ .name = "stroke", .value = "currentColor" },
        .{ .name = "fill", .value = "none" },
        .{ .name = "stroke-width", .value = "1.5" },
    };
    try std.testing.expect(directCurrentColorStroke(&attrs));
    var segments: [svg_shapes.max_path_segments]svg_shapes.PathSegment = undefined;
    if (svg_shapes.decodePath(attrs[0].value, &segments)) |_| return error.AcceptedInvalidPath else |_| {}
    var duplicate: [attrs.len + 1]cascade.Attribute = undefined;
    @memcpy(duplicate[0..attrs.len], &attrs);
    duplicate[attrs.len] = .{ .name = "stroke", .value = "currentColor" };
    try std.testing.expect(!directCurrentColorStroke(&duplicate));
    attrs[1].value = "red";
    try std.testing.expect(!directCurrentColorStroke(&attrs));
    attrs[1].value = "currentColor";
    attrs[2].value = "currentColor";
    try std.testing.expect(!directCurrentColorStroke(&attrs));
    attrs[2].value = "none";
    for ([_][]const u8{ "0", "129", "inf", "NaN" }) |width| {
        attrs[3].value = width;
        try std.testing.expect(!directCurrentColorStroke(&attrs));
    }
}

test "passive viewport predicate is only a whitelist" {
    const attrs = [_]cascade.Attribute{
        .{ .name = "xmlns", .value = "http://www.w3.org/2000/svg" },
        .{ .name = "width", .value = "20" },
        .{ .name = "height", .value = "20" },
        .{ .name = "viewBox", .value = "0 0 20 20" },
    };
    try std.testing.expect(onlyPassiveViewBoxAttributes(&attrs));
    try std.testing.expect(onlyPassiveViewBoxAttributes(&.{}));
    for ([_][]const u8{ "style", "transform", "onclick" }) |name| {
        var active: [attrs.len + 1]cascade.Attribute = undefined;
        @memcpy(active[0..attrs.len], &attrs);
        active[attrs.len] = .{ .name = name };
        try std.testing.expect(!onlyPassiveViewBoxAttributes(&active));
    }
}

test "closed currentColor source delegates exact path validation" {
    var attrs = [_]cascade.Attribute{
        .{ .name = "d", .value = "M0 0 L2 0 L1 2 Z" },
        .{ .name = "fill", .value = "currentColor" },
    };
    try std.testing.expect(isClosedSourceColorPath(&attrs));
    attrs[0].value = "M0 0 L2 0 L1 2";
    try std.testing.expect(!isClosedSourceColorPath(&attrs));
    attrs[0].value = "broken";
    try std.testing.expect(!isClosedSourceColorPath(&attrs));
}

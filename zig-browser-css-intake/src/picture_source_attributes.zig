const std = @import("std");
const cascade = @import("cascade");
const html_image = @import("html_image.zig");
const picture_source = @import("picture_source.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Role = enum { source, img };
pub const Error = html_image.Error || error{UnsupportedOrderedGridPicture};

pub fn parseAttributes(attributes: []const cascade.Attribute, role: Role, origin: []const u8) Error!picture_source.Source {
    const img = role == .img;
    var media: ?[]const u8 = null;
    var mime: ?[]const u8 = null;
    var list: ?[]const u8 = null;
    var sizes: ?[]const u8 = null;
    var w: ?u32 = null;
    var h: ?u32 = null;
    var src = false;
    var lazy = false;
    for (attributes) |attr| {
        if (eq(attr.name, "srcset") and list == null) list = attr.value else if (eq(attr.name, "sizes") and sizes == null) sizes = attr.value else if (eq(attr.name, "media") and !img and media == null) media = attr.value else if (eq(attr.name, "type") and !img and mime == null) mime = attr.value else if (eq(attr.name, "width") and w == null) w = try html_image.attrsDimension(attr.value) else if (eq(attr.name, "height") and h == null) h = try html_image.attrsDimension(attr.value) else if (eq(attr.name, "loading") and img and !lazy and eq(attr.value, "lazy")) lazy = true else if (eq(attr.name, "src") and img and !src) {
            const route = if (std.mem.startsWith(u8, attr.value, origin)) attr.value[origin.len..] else attr.value;
            if (!cascade.StaticBackground.rootResourcePath(route)) return error.UnsupportedOrderedGridPicture;
            src = true;
        } else if (!img or !(eq(attr.name, "alt") or eq(attr.name, "id") or eq(attr.name, "class"))) return error.UnsupportedOrderedGridPicture;
    }
    if (img and (!src or !lazy)) return error.UnsupportedOrderedGridPicture;
    return .{
        .media = media,
        .type = mime,
        .srcset = list orelse return error.UnsupportedOrderedGridPicture,
        .sizes = sizes orelse return error.UnsupportedOrderedGridPicture,
        .dimensions = .{ .width = w orelse return error.UnsupportedOrderedGridPicture, .height = h orelse return error.UnsupportedOrderedGridPicture },
    };
}

test "ordered picture attributes preserve source inputs and accept only witnessed fallback routes" {
    const origin = "https://archive.test";
    const source = [_]cascade.Attribute{
        .{ .name = "SRCSET", .value = "/large.png 640w" },
        .{ .name = "sizes", .value = "320px" },
        .{ .name = "width", .value = "320" },
        .{ .name = "height", .value = "160" },
        .{ .name = "media", .value = "(min-width: 400px)" },
        .{ .name = "type", .value = "image/png" },
    };
    const chosen = try parseAttributes(&source, .source, origin);
    try std.testing.expectEqualStrings("/large.png 640w", chosen.srcset);
    try std.testing.expectEqualStrings("320px", chosen.sizes);
    try std.testing.expectEqualStrings("(min-width: 400px)", chosen.media.?);
    try std.testing.expectEqualStrings("image/png", chosen.type.?);
    try std.testing.expectEqual(picture_source.Dimensions{ .width = 320, .height = 160 }, chosen.dimensions.?);
    var fallback: [6]cascade.Attribute = source;
    fallback[4] = .{ .name = "loading", .value = "LAZY" };
    fallback[5] = .{ .name = "src", .value = origin ++ "/fallback.png" };
    const absolute = try parseAttributes(&fallback, .img, origin);
    fallback[5].value = "/fallback.png";
    try std.testing.expectEqualDeep(absolute, try parseAttributes(&fallback, .img, origin));
    fallback[5].value = "https://outside.test/fallback.png";
    try std.testing.expectError(error.UnsupportedOrderedGridPicture, parseAttributes(&fallback, .img, origin));
    fallback[5].value = "/fallback.png";
    fallback[4].value = "eager";
    try std.testing.expectError(error.UnsupportedOrderedGridPicture, parseAttributes(&fallback, .img, origin));
    fallback[4] = fallback[0];
    try std.testing.expectError(error.UnsupportedOrderedGridPicture, parseAttributes(&fallback, .img, origin));
    fallback[4] = .{ .name = "loading", .value = "lazy" };
    fallback[2].value = "0";
    try std.testing.expectError(error.UnsupportedHtmlImageSizing, parseAttributes(&fallback, .img, origin));
}

//! Initial HTML SOURCE behavior. This is a passive desktop selection
//! profile, not a decoder list, URL resolver, resource roster or request.
const std = @import("std");
const responsive = @import("responsive_image_sizes.zig");
const media = @import("media.zig");

pub const View = struct {
    width: u32,
    height: u32,
    dpr: f32,
    color: media.ColorPreference = .light,
};

pub const Attrs = struct {
    srcset: ?[]const u8,
    sizes: ?[]const u8,
    media: ?[]const u8,
    mime: ?[]const u8,
};

const spaces = " \t\n\r\x0c";

fn browserImageMediaType(raw: ?[]const u8) bool {
    const src = std.mem.trim(u8, raw orelse "", spaces);
    if (src.len == 0) return true;
    const semicolon = std.mem.indexOfScalar(u8, src, ';') orelse src.len;
    const mime = std.mem.trim(u8, src[0..semicolon], spaces);
    for ([_][]const u8{
        "image/avif",    "image/bmp",  "image/gif",    "image/jpeg",               "image/png",
        "image/svg+xml", "image/webp", "image/x-icon", "image/vnd.microsoft.icon",
    }) |type_| if (std.ascii.eqlIgnoreCase(mime, type_)) return true;
    return false;
}

pub fn select(source: Attrs, view: View) !?responsive.Observation {
    const list = source.srcset orelse return null;
    const set = try responsive.sources.parse(list);
    if (set.count == 0) return null;
    if (!try media.matchesHtmlSourceWithColor(source.media orelse "", view.width, view.height, view.dpr, view.color)) return null;
    if (!browserImageMediaType(source.mime)) return null;
    // The pinned Chromium static profile resolves the SOURCE's own sizes.
    // It does not read fallback IMG sizes here. Automatic sizing needs a
    // real layout box and is outside this initial observation.
    return try responsive.passiveSet(&set, null, source.sizes, view.width, view.dpr);
}

test "picture source eligibility distinguishes syntax, applicability and MIME" {
    const view: View = .{ .width = 800, .height = 600, .dpr = 2 };
    var src: Attrs = .{ .srcset = "small.png 1x, large.png 2x", .sizes = null, .media = "(min-resolution: 2dppx)", .mime = " IMAGE/PNG ; bogus" };
    try std.testing.expectEqualStrings("large.png", (try select(src, view)).?.selected);
    src.media = "screen and (!), (orientation: portrait)";
    try std.testing.expectEqual(null, try select(src, view));
    src.media = "!, not all and (max-width: 799px)";
    try std.testing.expectEqualStrings("large.png", (try select(src, view)).?.selected);
    src.mime = "application/octet-stream";
    try std.testing.expectEqual(null, try select(src, view));
    src.mime = null;
    src.srcset = "invalid 1h";
    try std.testing.expectEqual(null, try select(src, view));
}

test "color environment switches a passive picture candidate without fetching" {
    const src: Attrs = .{ .srcset = "dark.svg", .sizes = null, .media = "(prefers-color-scheme: dark)", .mime = "image/svg+xml" };
    var view: View = .{ .width = 800, .height = 800, .dpr = 1 };
    try std.testing.expectEqual(null, try select(src, view));
    view.color = .dark;
    try std.testing.expectEqualStrings("dark.svg", (try select(src, view)).?.selected);
}

test "zero width source size keeps the first of infinite densities" {
    const view: View = .{ .width = 800, .height = 600, .dpr = 2 };
    const src: Attrs = .{
        .srcset = "first.png 400w, second.png 800w",
        .sizes = "0px",
        .media = null,
        .mime = null,
    };
    try std.testing.expectEqualStrings("first.png", (try select(src, view)).?.selected);
}

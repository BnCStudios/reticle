//! Fixed DPR-one picture source ordering. The caller retains DOM topology,
//! certifies real attributes and records provenance of the selected response.
const std = @import("std");
const sizes = @import("responsive_image_sizes.zig");
const media_queries = @import("media.zig");
pub const Error = error{ UnsupportedPictureSource, UnsupportedResponsiveImage };
pub const Mime = enum { png, jpeg };
pub const Dimensions = struct {
    width: u32,
    height: u32,

    fn valid(dims: Dimensions) bool {
        return dims.width > 0 and dims.height > 0 and dims.width <= 4096 and dims.height <= 4096;
    }
};
pub const Source = struct {
    media: ?[]const u8 = null,
    type: ?[]const u8 = null,
    srcset: []const u8,
    sizes: []const u8,
    dimensions: ?Dimensions = null,
};
pub const Result = struct {
    candidate: sizes.Result,
    hint: Dimensions,
    /// null is the actual IMG, not a synthetic SOURCE.
    source: ?usize,
    type: ?Mime,
};

/// Keep the authored selected source's aspect hint distinct from the
/// non-selected IMG hint. This geometry-only lane keeps the old inline
/// width cap, independently verifies response width and ratio, and does
/// not let absent source dimensions stand in for alternate art direction.
pub fn provesDecodedGeometry(selected: Result, sources: []const Source, fallback: Dimensions, response: Dimensions, mime_type: Mime) bool {
    if (!selected.hint.valid() or !fallback.valid() or !response.valid() or
        (selected.type != null and selected.type.? != mime_type) or response.width != selected.candidate.width or
        selected.hint.width != fallback.width or
        @as(u64, response.width) * selected.hint.height != @as(u64, response.height) * selected.hint.width)
        return false;
    if (selected.source) |index| {
        if (index >= sources.len) return false;
        const explicit = sources[index].dimensions orelse fallback;
        return std.meta.eql(explicit, selected.hint);
    }
    return std.meta.eql(fallback, selected.hint);
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r\n\x0c");
}

fn matches(raw: []const u8, viewport: u32, color: ?media_queries.ColorPreference) Error!bool {
    const s = trim(raw);
    if (s.len < 6 or s[0] != '(' or s[s.len - 1] != ')') return error.UnsupportedPictureSource;
    const inner = trim(s[1 .. s.len - 1]);
    const at = std.mem.indexOfScalar(u8, inner, ':') orelse return error.UnsupportedPictureSource;
    const name = trim(inner[0..at]);
    const value = trim(inner[at + 1 ..]);
    if (std.ascii.eqlIgnoreCase(name, "prefers-color-scheme")) {
        const scheme = color orelse return error.UnsupportedPictureSource;
        if (!std.ascii.eqlIgnoreCase(value, "dark") and !std.ascii.eqlIgnoreCase(value, "light"))
            return error.UnsupportedPictureSource;
        // Only one discrete feature reaches the shared evaluator; height
        // and general expressions are not attested by this profile.
        return media_queries.matchesHtmlSourceWithColor(s, viewport, 0, 1, scheme) catch return error.UnsupportedPictureSource;
    }
    if (value.len < 3 or value.len > 6 or !std.mem.endsWith(u8, value, "px")) return error.UnsupportedPictureSource;
    for (value[0 .. value.len - 2]) |ch| if (!std.ascii.isDigit(ch)) return error.UnsupportedPictureSource;
    const boundary = std.fmt.parseInt(u32, value[0 .. value.len - 2], 10) catch return error.UnsupportedPictureSource;
    if (boundary > 4096) return error.UnsupportedPictureSource;
    if (std.ascii.eqlIgnoreCase(name, "max-width")) return viewport <= boundary;
    if (std.ascii.eqlIgnoreCase(name, "min-width")) return viewport >= boundary;
    return error.UnsupportedPictureSource;
}

fn mime(raw: ?[]const u8) Error!?Mime {
    const s = trim(raw orelse return null);
    if (std.ascii.eqlIgnoreCase(s, "image/png")) return .png;
    if (std.ascii.eqlIgnoreCase(s, "image/jpeg")) return .jpeg;
    return error.UnsupportedPictureSource;
}

pub fn select(sources: []const Source, img: Source, origin: []const u8, viewport: u32) Error!Result {
    return selectInner(sources, img, origin, viewport, null);
}

/// Only the existing enrolled typed geometry profile supplies a theme.
/// The width-only pending profiles never acquire this input.
pub fn selectWithColor(sources: []const Source, img: Source, origin: []const u8, viewport: u32, color: media_queries.ColorPreference) Error!Result {
    return selectInner(sources, img, origin, viewport, color);
}

fn selectInner(sources: []const Source, img: Source, origin: []const u8, viewport: u32, color: ?media_queries.ColorPreference) Error!Result {
    if (sources.len == 0 or sources.len > 8 or img.media != null or img.type != null or viewport == 0 or viewport > 4096)
        return error.UnsupportedPictureSource;
    const fallback = img.dimensions orelse return error.UnsupportedPictureSource;
    if (!fallback.valid()) return error.UnsupportedPictureSource;
    for (sources, 0..) |source, index| {
        if (source.media) |media| if (!try matches(media, viewport, color)) continue;
        const hint = source.dimensions orelse fallback;
        if (!hint.valid()) return error.UnsupportedPictureSource;
        return .{
            .candidate = try sizes.selectPicture(source.srcset, source.sizes, origin, viewport),
            .hint = hint,
            .source = index,
            .type = try mime(source.type),
        };
    }
    return .{
        .candidate = try sizes.selectPicture(img.srcset, img.sizes, origin, viewport),
        .hint = fallback,
        .source = null,
        .type = null,
    };
}

test "source ordering and inclusive width boundary choose different route and aspect hints" {
    const origin = "https://fixture.example";
    const compact: Source = .{
        .media = "(max-width: 1311px)",
        .type = "image/png",
        .srcset = "/compact-400.png 400w, /compact-800.png 800w",
        .sizes = "(min-width: 768px) calc((100vw - 32px) / 2), calc(100vw - 32px)",
        .dimensions = .{ .width = 1600, .height = 900 },
    };
    const other: Source = .{
        .media = "(min-width: 1000px)",
        .type = "image/jpeg",
        .srcset = "/desktop-400.jpg 400w, /desktop-800.jpg 800w",
        .sizes = "680px",
    };
    const img: Source = .{
        .srcset = "/fallback-400.jpg 400w, /fallback-800.jpg 800w",
        .sizes = "(min-width: 1440px) 680px, calc((100vw - 64px) / 2)",
        .dimensions = .{ .width = 1400, .height = 700 },
    };
    const both = try select(&.{ compact, other }, img, origin, 1311);
    try std.testing.expectEqualStrings("/compact-800.png", both.candidate.route);
    try std.testing.expectEqual(@as(?usize, 0), both.source);
    try std.testing.expectEqual(@as(?Mime, .png), both.type);
    try std.testing.expectEqual(Dimensions{ .width = 1600, .height = 900 }, both.hint);
    const boundary = try select(&.{ compact, other }, img, origin, 1312);
    try std.testing.expectEqualStrings("/desktop-800.jpg", boundary.candidate.route);
    try std.testing.expectEqual(@as(?usize, 1), boundary.source);
    try std.testing.expectEqual(fallbackHint(img), boundary.hint);
    const fallback = try select(&.{compact}, img, origin, 1312);
    try std.testing.expectEqualStrings("/fallback-800.jpg", fallback.candidate.route);
    try std.testing.expectEqual(@as(?usize, null), fallback.source);
    try std.testing.expectEqual(@as(u32, 624 * 64), fallback.candidate.source_size_64);
    const changed_order = try select(&.{ other, compact }, img, origin, 1311);
    try std.testing.expectEqual(@as(?Mime, .jpeg), changed_order.type);
}

fn fallbackHint(img: Source) Dimensions {
    return img.dimensions.?;
}

test "enrolled picture color choice keeps authored first-source order and resource boundaries" {
    const origin = "https://fixture.example";
    const dims: Dimensions = .{ .width = 1400, .height = 700 };
    const img: Source = .{ .srcset = "/small.png 600w", .sizes = "550px", .dimensions = dims };
    var dark: Source = .{ .srcset = "/large.png 800w", .sizes = "550px", .dimensions = dims, .type = "image/png", .media = "(prefers-color-scheme: DARK)" };
    const width_source: Source = .{ .srcset = "/first.png 600w", .sizes = "550px", .dimensions = dims, .type = "image/png", .media = "(max-width: 800px)" };
    const light = try selectWithColor(&.{dark}, img, origin, 800, .light);
    try std.testing.expectEqual(@as(?usize, null), light.source);
    try std.testing.expectEqualStrings("/small.png", light.candidate.route);
    const matched = try selectWithColor(&.{dark}, img, origin, 800, .dark);
    try std.testing.expectEqual(@as(?usize, 0), matched.source);
    try std.testing.expectEqualStrings("/large.png", matched.candidate.route);
    try std.testing.expectEqualStrings("/first.png", (try selectWithColor(&.{ width_source, dark }, img, origin, 800, .dark)).candidate.route);
    try std.testing.expectEqualStrings("/large.png", (try selectWithColor(&.{ width_source, dark }, img, origin, 801, .dark)).candidate.route);
    try std.testing.expectError(error.UnsupportedPictureSource, select(&.{dark}, img, origin, 800));
    dark.media = "(prefers-color-scheme: dark) and (width: 800px)";
    try std.testing.expectError(error.UnsupportedPictureSource, selectWithColor(&.{dark}, img, origin, 800, .dark));
    dark.media = "(prefers-color-scheme: dark)";
    dark.type = "image/svg+xml";
    try std.testing.expectError(error.UnsupportedPictureSource, selectWithColor(&.{dark}, img, origin, 800, .dark));
    dark.type = "image/png";
    dark.srcset = "https://elsewhere.example/large.png 800w";
    try std.testing.expectError(error.UnsupportedResponsiveImage, selectWithColor(&.{dark}, img, origin, 800, .dark));
}

test "an unproved applicable source never demotes to an invented IMG fallback" {
    const good: Source = .{
        .srcset = "/actual.jpg 800w",
        .sizes = "680px",
        .dimensions = .{ .width = 1400, .height = 700 },
    };
    var bad = good;
    bad.media = "(orientation: landscape)";
    try std.testing.expectError(error.UnsupportedPictureSource, select(&.{bad}, good, "https://fixture.example", 1280));
    bad.media = null;
    bad.type = "image/unknown";
    try std.testing.expectError(error.UnsupportedPictureSource, select(&.{bad}, good, "https://fixture.example", 1280));
    bad.type = "image/png";
    bad.srcset = "https://elsewhere.example/unknown.png 800w";
    try std.testing.expectError(error.UnsupportedResponsiveImage, select(&.{bad}, good, "https://fixture.example", 1280));
}

test "a selected art-directed source owns its ratio but cannot replace the fallback or inline cap" {
    const origin = "https://fixture.example";
    const wide: Source = .{
        .media = "(max-width: 1311px)",
        .type = "image/jpeg",
        .srcset = "/current.jpg 800w",
        .sizes = "624px",
        .dimensions = .{ .width = 1400, .height = 700 },
    };
    const img: Source = .{
        .srcset = "/portrait.jpg 800w",
        .sizes = "624px",
        .dimensions = .{ .width = 1400, .height = 1120 },
    };
    const landscape: Dimensions = .{ .width = 800, .height = 400 };
    const portrait: Dimensions = .{ .width = 800, .height = 640 };
    const chosen = try select(&.{wide}, img, origin, 1280);
    try std.testing.expect(provesDecodedGeometry(chosen, &.{wide}, img.dimensions.?, landscape, .jpeg));
    try std.testing.expect(!provesDecodedGeometry(chosen, &.{wide}, img.dimensions.?, portrait, .jpeg));
    try std.testing.expect(!provesDecodedGeometry(chosen, &.{wide}, img.dimensions.?, landscape, .png));
    var missing = wide;
    missing.dimensions = null;
    try std.testing.expect(!provesDecodedGeometry(chosen, &.{missing}, img.dimensions.?, landscape, .jpeg));
    var wrong_width = wide;
    wrong_width.dimensions = .{ .width = 1600, .height = 800 };
    const changed = try select(&.{wrong_width}, img, origin, 1280);
    try std.testing.expect(!provesDecodedGeometry(changed, &.{wrong_width}, img.dimensions.?, landscape, .jpeg));
    const fallback = try select(&.{wide}, img, origin, 1312);
    try std.testing.expect(provesDecodedGeometry(fallback, &.{wide}, img.dimensions.?, portrait, .jpeg));
    try std.testing.expect(!provesDecodedGeometry(fallback, &.{wide}, img.dimensions.?, landscape, .jpeg));
}

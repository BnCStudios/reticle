//! Closed static sizes-attribute evaluator. This has no URL, request
//! or layout state. A separately attested viewport supplies all math.
const std = @import("std");
const numeric = @import("media_numeric.zig");
const media = @import("media.zig");

pub const max_bytes = 1024;
pub const max_terms = 8;
const Error = error{UnsupportedResponsiveImage};

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, numeric.spaces);
}

const Field = struct { query: ?[]const u8 = null, length: []const u8 };

fn splitField(raw: []const u8) Error!Field {
    const s = trim(raw);
    if (s.len == 0) return error.UnsupportedResponsiveImage;
    if (s[0] != '(') return .{ .length = s };
    // Scope only viewport width. Source selection lacks an attested
    // height or other media environment on the strict capture path.
    const end = std.mem.indexOfScalar(u8, s, ')') orelse return error.UnsupportedResponsiveImage;
    if (end + 1 == s.len or std.mem.indexOfScalar(u8, numeric.spaces, s[end + 1]) == null)
        return error.UnsupportedResponsiveImage;
    const q = trim(s[1..end]);
    const colon = std.mem.indexOfScalar(u8, q, ':') orelse return error.UnsupportedResponsiveImage;
    const feature = trim(q[0..colon]);
    if (!std.ascii.eqlIgnoreCase(feature, "min-width") and !std.ascii.eqlIgnoreCase(feature, "max-width"))
        return error.UnsupportedResponsiveImage;
    return .{ .query = s[0 .. end + 1], .length = trim(s[end + 1 ..]) };
}

pub fn widthPx(value: []const u8, viewport: u32) Error!f64 {
    if (viewport == 0 or viewport > 4096 or value.len == 0 or value.len > max_bytes)
        return error.UnsupportedResponsiveImage;
    var depth: usize = 0;
    var start: usize = 0;
    var matches: ?f64 = null;
    var has_fallback = false;
    var fields: usize = 0;
    for (0..value.len + 1) |i| {
        if (i < value.len) {
            switch (value[i]) {
                '(' => {
                    depth += 1;
                    if (depth > 8) return error.UnsupportedResponsiveImage;
                },
                ')' => {
                    if (depth == 0) return error.UnsupportedResponsiveImage;
                    depth -= 1;
                },
                '\\', '\'', '"', '[', ']', '{', '}', ';' => return error.UnsupportedResponsiveImage,
                else => {},
            }
            if (value[i] != ',' or depth != 0) continue;
        }
        if (depth != 0 or fields == max_terms or has_fallback) return error.UnsupportedResponsiveImage;
        fields += 1;
        const item = try splitField(value[start..i]);
        start = i + 1;
        const px = numeric.resolveSourceSize(item.length, @floatFromInt(viewport)) catch return error.UnsupportedResponsiveImage;
        if (px < 0 or px > 16_777_216) return error.UnsupportedResponsiveImage;
        const applicable = if (item.query) |query|
            media.matchesHtmlSource(query, viewport, 0, 1) catch return error.UnsupportedResponsiveImage
        else
            true;
        // Even after first match, validate all fields in this closed
        // capture profile. No adverse later token disappears silently.
        if (matches == null and applicable) matches = px;
        has_fallback = item.query == null;
    }
    return matches orelse @as(f64, @floatFromInt(viewport));
}

pub fn widthFixed64(value: []const u8, viewport: u32) Error!u32 {
    const px = try widthPx(value, viewport);
    if (px == 0) return error.UnsupportedResponsiveImage;
    // Integer width descriptors are compared against this stored value.
    // Upward rounding cannot promote a just-too-small image candidate.
    return @intFromFloat(@ceil(px * 64));
}

test "width thresholds and nested commas select the first matching term" {
    const responsive = "(max-width: 600px) 100vw, (max-width: 840px) 50vw, min(66vw, 960px)";
    try std.testing.expectEqual(600 * 64, try widthFixed64(responsive, 600));
    try std.testing.expectEqual(300.5, try widthPx(responsive, 601));
    try std.testing.expectEqual(420 * 64, try widthFixed64(responsive, 840));
    try std.testing.expectApproxEqAbs(555.06, try widthPx(responsive, 841), 0.000001);
    try std.testing.expectEqual(960 * 64, try widthFixed64(responsive, 1600));
    try std.testing.expectEqual(401 * 64, try widthFixed64("(max-width:400px) 100px", 401));
}

test "bounded typed nested math and small fractional width" {
    const src = "clamp(calc(10vw + 5px), min(max(10px, 50vw), 500px), 650px)";
    try std.testing.expectEqual(400 * 64, try widthFixed64(src, 800));
    try std.testing.expectEqual(500 * 64, try widthFixed64(src, 1200));
    try std.testing.expectEqual(640 * 64 + 1, try widthFixed64("min(640.0001px, 100vw)", 800));
    try std.testing.expectEqual(0.0, try widthPx("max(0px, calc(100px - 120px))", 800));
    try std.testing.expectError(error.UnsupportedResponsiveImage, widthFixed64("0px", 800));
}

test "does not admit unsupported, unbounded, malformed or environment-derived math" {
    for ([_][]const u8{
        "400px, 500px",                   "min(4px, 2px",                         "min(4px, 2px))",        "min(1, 200px)",
        "40vh",                           "(orientation: portrait) 300px, 100vw", "min(1px, var(--size))", "min(50%, 400px)",
        "max(20px,)",                     "clamp(500px, 200px)",                  "calc(1px / 0)",         "min(10px, 100px +2px)",
        "(max-width: 600px)600px, 200px", "(max-width: 600px) 200px, garbage",
    }) |bad| try std.testing.expectError(error.UnsupportedResponsiveImage, widthFixed64(bad, 800));
}

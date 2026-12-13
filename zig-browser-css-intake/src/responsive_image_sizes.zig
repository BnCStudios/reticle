//! Authorized static srcset width-candidate selection for the pinned
//! DPR‑1 image broker. This never acquires, decodes or hides the payload.
const std = @import("std");
const responsive_lengths = @import("responsive_source_sizes.zig");

pub const sources = @import("html_srcset.zig");
pub const max_srcset_bytes = sources.max_bytes;
pub const max_candidates = sources.max_candidates;
const Error = error{UnsupportedResponsiveImage};

fn trim(input: []const u8) []const u8 {
    return std.mem.trim(u8, input, " \t\r\n\x0c");
}

fn uint(in: []const u8) Error!u32 {
    const s = trim(in);
    if (s.len == 0 or s.len > 5) return error.UnsupportedResponsiveImage;
    for (s) |c| if (!std.ascii.isDigit(c)) return error.UnsupportedResponsiveImage;
    const value = std.fmt.parseInt(u32, s, 10) catch return error.UnsupportedResponsiveImage;
    if (value > 4096) return error.UnsupportedResponsiveImage;
    return value;
}

pub const Candidate = struct { route: []const u8, width: u32 };
pub const Result = struct { route: []const u8, width: u32, source_size_64: u32 };

fn rootPath(token: []const u8, origin: []const u8) Error![]const u8 {
    const path = if (std.mem.startsWith(u8, token, origin)) token[origin.len..] else token;
    if (path.len < 2 or path.len > 256 or path[0] != '/' or path[1] == '/' or path[path.len - 1] == '/')
        return error.UnsupportedResponsiveImage;
    for (path) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '/'))
            return error.UnsupportedResponsiveImage;
    }
    var segments = std.mem.splitScalar(u8, path[1..], '/');
    while (segments.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, ".."))
            return error.UnsupportedResponsiveImage;
    }
    return path;
}

fn candidate(entry: sources.Candidate, origin: []const u8) Error!Candidate {
    const width = entry.width orelse return error.UnsupportedResponsiveImage;
    if (entry.width_digits > 5 or width > 4096 or entry.height_digits > 5 or (entry.height orelse 0) > 4096)
        return error.UnsupportedResponsiveImage;
    return .{ .route = try rootPath(entry.url, origin), .width = width };
}

fn getPositiveLength(raw: []const u8, viewport: u32) Error!u32 {
    const value = trim(raw);
    if (std.mem.endsWith(u8, value, "px") and !std.mem.startsWith(u8, value, "calc("))
        return (try uint(value[0 .. value.len - 2])) * 64;
    if (std.mem.endsWith(u8, value, "vw") and !std.mem.startsWith(u8, value, "calc(")) {
        const share = try uint(value[0 .. value.len - 2]);
        return share * viewport * 64 / 100;
    }
    if (!std.mem.startsWith(u8, value, "calc(") or !std.mem.endsWith(u8, value, ")")) return error.UnsupportedResponsiveImage;
    var expression = trim(value[5 .. value.len - 1]);
    var divisor: u32 = 1;
    if (expression.len != 0 and expression[0] == '(') {
        const close = std.mem.indexOfScalar(u8, expression, ')') orelse return error.UnsupportedResponsiveImage;
        const division = trim(expression[close + 1 ..]);
        if (division.len < 2 or division[0] != '/') return error.UnsupportedResponsiveImage;
        divisor = try uint(division[1..]);
        if (divisor == 0 or divisor > 8) return error.UnsupportedResponsiveImage;
        expression = trim(expression[1..close]);
    }
    const sep = std.mem.indexOfScalar(u8, expression, '-') orelse return error.UnsupportedResponsiveImage;
    const minuend = trim(expression[0..sep]);
    const subtrahend = trim(expression[sep + 1 ..]);
    if (!std.mem.endsWith(u8, minuend, "vw") or !std.mem.endsWith(u8, subtrahend, "px"))
        return error.UnsupportedResponsiveImage;
    const share = try uint(minuend[0 .. minuend.len - 2]);
    const omit = try uint(subtrahend[0 .. subtrahend.len - 2]);
    const vp_64 = @as(u64, share) * viewport * 64 / 100;
    if (vp_64 <= omit * 64) return error.UnsupportedResponsiveImage;
    return @intCast((vp_64 - omit * 64) / divisor);
}

fn sourceSize(raw: []const u8, viewport: u32) Error!u32 {
    if (raw.len == 0 or raw.len > 1024 or viewport == 0 or viewport > 4096)
        return error.UnsupportedResponsiveImage;
    var entries = std.mem.splitScalar(u8, raw, ',');
    var matching: ?u32 = null;
    var fallback = false;
    var terms: usize = 0;
    while (entries.next()) |entry| {
        terms += 1;
        const field = trim(entry);
        if (field.len == 0 or terms > 8 or fallback) return error.UnsupportedResponsiveImage;
        if (field[0] != '(') {
            const length = try getPositiveLength(field, viewport);
            if (matching == null) matching = length;
            fallback = true;
            continue;
        }
        const end = std.mem.indexOfScalar(u8, field, ')') orelse return error.UnsupportedResponsiveImage;
        const condition = trim(field[1..end]);
        const colon = std.mem.indexOfScalar(u8, condition, ':') orelse return error.UnsupportedResponsiveImage;
        const bound = trim(condition[colon + 1 ..]);
        if (!std.mem.eql(u8, trim(condition[0..colon]), "min-width") or !std.mem.endsWith(u8, bound, "px"))
            return error.UnsupportedResponsiveImage;
        const floor = try uint(bound[0 .. bound.len - 2]);
        const used = try getPositiveLength(field[end + 1 ..], @max(viewport, floor));
        if (matching == null and viewport >= floor) matching = used;
    }
    return if (fallback and matching != null and matching.? > 0) matching.? else error.UnsupportedResponsiveImage;
}

pub fn select(srcset: []const u8, sizes: []const u8, origin: []const u8, width: u32) Error!Result {
    return selectInner(srcset, sizes, origin, width, false);
}

/// Width descriptors normalize against one positive source size. Equal
/// widths have equal normalized density; the first authored entry wins.
pub fn selectPicture(srcset: []const u8, sizes: []const u8, origin: []const u8, width: u32) Error!Result {
    return selectInner(srcset, sizes, origin, width, true);
}

fn selectInner(srcset: []const u8, sizes: []const u8, origin: []const u8, width: u32, preserve_first_equal_density: bool) Error!Result {
    if (srcset.len == 0 or srcset.len > max_srcset_bytes or !std.mem.startsWith(u8, origin, "https://"))
        return error.UnsupportedResponsiveImage;
    // Previously admitted lists keep their exact historical 1/64px
    // request witness. New ordinary forms use the typed shared evaluator.
    const size = sourceSize(sizes, width) catch try responsive_lengths.widthFixed64(sizes, width);
    const set = sources.parse(srcset) catch return error.UnsupportedResponsiveImage;
    if (set.discarded != 0 or set.extra_comma) return error.UnsupportedResponsiveImage;
    var previous: u32 = 0;
    var last: ?Candidate = null;
    var chosen: ?Candidate = null;
    for (set.items()) |entry| {
        const c = try candidate(entry, origin);
        if (c.width < previous) return error.UnsupportedResponsiveImage;
        if (c.width == previous) {
            if (!preserve_first_equal_density) return error.UnsupportedResponsiveImage;
            continue;
        }
        previous = c.width;
        last = c;
        if (chosen == null and c.width * 64 >= size) chosen = c;
    }
    const winner = chosen orelse last orelse return error.UnsupportedResponsiveImage;
    return .{ .route = winner.route, .width = winner.width, .source_size_64 = size };
}

test "revision selection follows the actual width descriptor and first matching size" {
    const origin = "https://fixture.example";
    const srcset = origin ++ "/400.jpg 400w, " ++ origin ++ "/600.jpg 600w, " ++ origin ++ "/800.jpg 800w, " ++ origin ++ "/1000.jpg 1000w";
    const sizes = "(min-width: 1440px) 680px, (min-width: 1311px) calc((100vw - 64px) / 2), (min-width: 768px) calc((100vw - 32px) / 2), calc(100vw - 32px)";
    try std.testing.expectEqualStrings("/800.jpg", (try select(srcset, sizes, origin, 1280)).route);
    try std.testing.expectEqualStrings("/400.jpg", (try select(srcset, sizes, origin, 768)).route);
    try std.testing.expectEqualStrings("/800.jpg", (try select(srcset, sizes, origin, 1440)).route);
    try std.testing.expectEqual(@as(u32, 39904), (try select(srcset, sizes, origin, 1311)).source_size_64);
    try std.testing.expectError(error.UnsupportedResponsiveImage, select("/400.jpg 400w, https://elsewhere.example/top.jpg 500w", sizes, origin, 350));
    try std.testing.expectError(error.UnsupportedResponsiveImage, select("/400.jpg 400w,/repeat.jpg 400w", sizes, origin, 350));
    try std.testing.expectEqualStrings("/400.jpg", (try select("/400.jpg 400w,/x.jpg 500w", "(max-width: 700px) 200px, 400px", origin, 350)).route);
    try std.testing.expectEqualStrings("/500.jpg", (try select("/400.jpg 400w,/500.jpg 500w", "min(66vw, 480px)", origin, 800)).route);
    try std.testing.expectError(error.UnsupportedResponsiveImage, select("/400.jpg 400w,https://elsewhere.example/top.jpg 500w", "min(66vw, 480px)", origin, 800));
}

test "a picture's earlier equal normalized density remains selected" {
    const origin = "https://fixture.example";
    const srcset = "/400.jpg 400w, /800-first.jpg 800w, /800-later.jpg 800w";
    try std.testing.expectEqualStrings("/800-first.jpg", (try selectPicture(srcset, "800px", origin, 1200)).route);
    try std.testing.expectEqualStrings("/800-first.jpg", (try selectPicture(srcset, "1200px", origin, 1200)).route);
    try std.testing.expectError(error.UnsupportedResponsiveImage, selectPicture("/a.jpg 800w, https://out.example/b.jpg 800w", "800px", origin, 1200));
    try std.testing.expectError(error.UnsupportedResponsiveImage, select(srcset, "800px", origin, 1200));
}

/// Observe only the selected source string. This is not a broker route:
/// no origin check, URL resolution, request authority or decoded payload.
/// Non-integer fixed sizes may resolve outside layout's 1/64px grid.
pub fn passive(srcset: ?[]const u8, src: ?[]const u8, sizes: ?[]const u8, viewport: u32, dpr: f32) !Observation {
    if (viewport == 0 or viewport > 4096 or !std.math.isFinite(dpr) or dpr <= 0 or dpr > 16)
        return error.InvalidImageSourceOptions;
    const set = try sources.parse(srcset orelse "");
    return passiveSet(&set, src, sizes, viewport, dpr);
}

pub fn passiveSet(set: *const sources.Set, src: ?[]const u8, sizes: ?[]const u8, viewport: u32, dpr: f32) !Observation {
    const size = if (set.has_width) try passiveSize(sizes, viewport) else @as(f32, @floatFromInt(viewport));
    const winner = set.select(src, size, dpr);
    return .{
        .selected = if (winner) |choice| choice.url else "",
        .count = set.count,
        .discarded = set.discarded,
    };
}

pub const Observation = struct {
    selected: []const u8,
    count: usize,
    discarded: usize,
};

fn passiveSize(sizes: ?[]const u8, viewport: u32) !f32 {
    const value = trim(sizes orelse "");
    if (value.len == 0) return @floatFromInt(viewport);
    if (value.len > 1024) return error.UnsupportedResponsiveImage;
    if (std.ascii.endsWithIgnoreCase(value, "px")) {
        if (sources.nonNegativeNumber(value[0 .. value.len - 2])) |px| {
            // The passive HTML observation is not a paint raster.
            if (px > 16_777_216) return error.UnsupportedResponsiveImage;
            return px;
        }
    }
    const fixed = sourceSize(value, viewport) catch return @floatCast(try responsive_lengths.widthPx(value, viewport));
    return @as(f32, @floatFromInt(fixed)) / 64.0;
}

test "passive candidate selection normalizes fractional srcset ties in author order" {
    const first = try passive("a 1w, b 2x", "c", "0.5px", 800, 1);
    try std.testing.expectEqualStrings("a", first.selected);
    const second = try passive("b 2x, a 1w", "c", "0.5px", 800, 1);
    try std.testing.expectEqualStrings("b", second.selected);
    const empty = try passive("a 1x 1x", null, null, 800, 1);
    try std.testing.expectEqualStrings("", empty.selected);
    try std.testing.expectEqual(1, empty.discarded);
    try std.testing.expectError(error.UnsupportedResponsiveImage, passive("a 1w", null, "auto", 800, 1));
}

test "strict recorder accepts dimension pairs without relaxing enrollment" {
    const origin = "https://fixture.example";
    const pair = try select("/a 320w 180h, /b 360h 640w", "500px", origin, 800);
    try std.testing.expectEqualStrings("/b", pair.route);
    for ([_][]const u8{
        "/good 2w, https://outside.invalid/a 1w 2h", "/good 2w, /bad 0h 1w",
        "/good 2w, /bad 1x",                         "/good 2w, /bad 000001w",
        "/good 2w, /bad 4097w",                      "/good 2w, /bad 8w 4097h",
        "/good 2w, /bad 1w",                         "/good 2w,",
        ",/good 2w",                                 "/good 2w,, /other 3w",
        "/good 2w, data:,a 3w",
    }) |bad| try std.testing.expectError(error.UnsupportedResponsiveImage, select(bad, "100px", origin, 800));
}

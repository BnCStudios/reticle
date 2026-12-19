const std = @import("std");
const assert = std.debug.assert;

pub const max_path_bytes: usize = 256;
pub const max_segments: usize = 32;

pub const ResolveError = error{
    InvalidBasePath,
    EmptyHref,
    CrossOriginUrl,
    PathTooLong,
    TooManySegments,
};

pub fn isCrossOrigin(href: []const u8) bool {
    const trimmed = std.mem.trim(u8, href, " \t\r\n");
    if (trimmed.len == 0) return false;
    if (std.mem.startsWith(u8, trimmed, "//")) return true;
    const colon = std.mem.indexOfScalar(u8, trimmed, ':') orelse return false;
    const slash = std.mem.indexOfScalar(u8, trimmed, '/');
    const qmark = std.mem.indexOfScalar(u8, trimmed, '?');
    const hash = std.mem.indexOfScalar(u8, trimmed, '#');
    if (slash) |s| if (s < colon) return false;
    if (qmark) |q| if (q < colon) return false;
    if (hash) |h| if (h < colon) return false;
    return colon > 0;
}

pub fn resolvePath(base_path: []const u8, href_raw: []const u8, out: *[max_path_bytes]u8) ResolveError![]const u8 {
    if (base_path.len == 0 or base_path[0] != '/' or base_path.len > max_path_bytes) {
        return error.InvalidBasePath;
    }
    const href = std.mem.trim(u8, href_raw, " \t\r\n");
    if (href.len == 0) return error.EmptyHref;
    if (isCrossOrigin(href)) return error.CrossOriginUrl;

    const no_frag = if (std.mem.indexOfScalar(u8, href, '#')) |h| href[0..h] else href;
    if (no_frag.len == 0) {
        const base_no_frag = if (std.mem.indexOfScalar(u8, base_path, '#')) |h| base_path[0..h] else base_path;
        @memcpy(out[0..base_no_frag.len], base_no_frag);
        return out[0..base_no_frag.len];
    }

    const q_idx = std.mem.indexOfScalar(u8, no_frag, '?');
    const rel_path = if (q_idx) |q| no_frag[0..q] else no_frag;
    const query = if (q_idx) |q| no_frag[q..] else "";

    var combined: [max_path_bytes * 2]u8 = undefined;
    var combined_len: usize = 0;

    if (rel_path.len == 0) {
        const base_clean = stripQueryAndFrag(base_path);
        @memcpy(combined[0..base_clean.len], base_clean);
        combined_len = base_clean.len;
    } else if (rel_path[0] == '/') {
        if (rel_path.len > combined.len) return error.PathTooLong;
        @memcpy(combined[0..rel_path.len], rel_path);
        combined_len = rel_path.len;
    } else {
        const base_clean = stripQueryAndFrag(base_path);
        const dir_end = if (std.mem.lastIndexOfScalar(u8, base_clean, '/')) |s| s + 1 else 1;
        if (dir_end + rel_path.len > combined.len) return error.PathTooLong;
        @memcpy(combined[0..dir_end], base_clean[0..dir_end]);
        @memcpy(combined[dir_end .. dir_end + rel_path.len], rel_path);
        combined_len = dir_end + rel_path.len;
    }

    var segs: [max_segments][]const u8 = undefined;
    var seg_count: usize = 0;
    const trailing_slash = combined_len > 1 and combined[combined_len - 1] == '/';

    var it = std.mem.splitScalar(u8, combined[0..combined_len], '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".")) continue;
        if (std.mem.eql(u8, seg, "..")) {
            if (seg_count > 0) seg_count -= 1;
            continue;
        }
        if (seg_count >= max_segments) return error.TooManySegments;
        segs[seg_count] = seg;
        seg_count += 1;
    }

    var pos: usize = 0;
    if (seg_count == 0) {
        out[0] = '/';
        pos = 1;
    } else {
        for (segs[0..seg_count]) |seg| {
            if (pos + 1 + seg.len > max_path_bytes) return error.PathTooLong;
            out[pos] = '/';
            pos += 1;
            @memcpy(out[pos .. pos + seg.len], seg);
            pos += seg.len;
        }
        if (trailing_slash) {
            if (pos + 1 > max_path_bytes) return error.PathTooLong;
            out[pos] = '/';
            pos += 1;
        }
    }

    if (query.len > 0) {
        if (pos + query.len > max_path_bytes) return error.PathTooLong;
        @memcpy(out[pos .. pos + query.len], query);
        pos += query.len;
    }

    assert(pos > 0 and pos <= max_path_bytes and out[0] == '/');
    return out[0..pos];
}

fn stripQueryAndFrag(path: []const u8) []const u8 {
    var end = path.len;
    if (std.mem.indexOfScalar(u8, path, '?')) |q| end = @min(end, q);
    if (std.mem.indexOfScalar(u8, path, '#')) |h| end = @min(end, h);
    return path[0..end];
}

test "resolve relative, parent, absolute, query, and reject cross-origin urls" {
    var buf: [max_path_bytes]u8 = undefined;
    try std.testing.expectEqualStrings("/docs/assets/site.css", try resolvePath("/docs/guide/index.html", "../assets/site.css", &buf));
    try std.testing.expectEqualStrings("/docs/guide/next.html", try resolvePath("/docs/guide/index.html", "next.html", &buf));
    try std.testing.expectEqualStrings("/global.css", try resolvePath("/docs/guide/index.html", "/global.css", &buf));
    try std.testing.expectEqualStrings("/docs/guide/index.html?page=2", try resolvePath("/docs/guide/index.html?page=1", "?page=2#top", &buf));
    try std.testing.expectEqualStrings("/root.css", try resolvePath("/a/b.html", "../../../../root.css", &buf));
    try std.testing.expectError(error.CrossOriginUrl, resolvePath("/index.html", "https://evil.example/a.css", &buf));
    try std.testing.expectError(error.CrossOriginUrl, resolvePath("/index.html", "//cdn.example/a.css", &buf));
    try std.testing.expectError(error.CrossOriginUrl, resolvePath("/index.html", "javascript:alert(1)", &buf));
}

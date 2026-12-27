//! `file:` addresses, and which of them a page may read.

const std = @import("std");
const builtin = @import("builtin");

const is_windows = builtin.os.tag == .windows;

pub fn isFile(url: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(url, "file:");
}

/// The address of an absolute path. The caller frees it.
pub fn toUrl(gpa: std.mem.Allocator, path: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, if (path.len > 0 and path[0] == '/') "file://" else "file:///");
    for (path) |c| {
        if (c == '\\' and is_windows) {
            try out.append(gpa, '/');
        } else if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "/-._~!$&'()*+,;=:@", c) != null) {
            try out.append(gpa, c);
        } else try out.print(gpa, "%{X:0>2}", .{c});
    }
    return out.toOwnedSlice(gpa);
}

/// The path that a `file:` address names. The caller frees it.
pub fn toPath(gpa: std.mem.Allocator, url: []const u8) ![]u8 {
    if (!isFile(url)) return error.InvalidUrl;
    var rest = url["file:".len..];
    rest = rest[0 .. std.mem.indexOfAny(u8, rest, "?#") orelse rest.len];
    if (std.mem.startsWith(u8, rest, "//")) {
        rest = rest[2..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return error.InvalidUrl;
        // Another machine.
        if (slash > 0 and !std.ascii.eqlIgnoreCase(rest[0..slash], "localhost")) return error.InvalidUrl;
        rest = rest[slash..];
    }
    if (rest.len == 0 or rest[0] != '/') return error.InvalidUrl;
    const has_drive = rest.len > 2 and std.ascii.isAlphabetic(rest[1]) and rest[2] == ':';
    if (is_windows) {
        if (!has_drive) return error.InvalidUrl;
        rest = rest[1..];
    }
    const buf = try gpa.dupe(u8, rest);
    defer gpa.free(buf);
    const path = std.Uri.percentDecodeInPlace(buf);
    // The end of the path for the system, but not for whoever checks it.
    if (std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidUrl;
    return gpa.dupe(u8, path);
}

/// The directory of the file at `path`, without links in it. The caller frees it.
pub fn directoryOf(gpa: std.mem.Allocator, io: std.Io, path: []const u8) ![]u8 {
    const whole = try std.Io.Dir.cwd().realPathFileAlloc(io, path, gpa);
    defer gpa.free(whole);
    return gpa.dupe(u8, std.fs.path.dirname(whole) orelse whole);
}

/// The file at `path`, which has to lie below `root` if there is one. The caller frees it.
pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8, root: ?[]const u8, max_bytes: usize) ![]u8 {
    const cwd: std.Io.Dir = .cwd();
    // Opening a pipe would wait for whoever writes into it.
    if ((try cwd.statFile(io, path, .{})).kind != .file) return error.NotAFile;
    var file = try cwd.openFile(io, path, .{});
    defer file.close(io);
    if (root) |directory| {
        // Asked of the open file, so that no link can be put in its place in between.
        var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
        if (!isBelow(buf[0..try file.realPath(io, &buf)], directory)) return error.AccessDenied;
    }
    if ((try file.stat(io)).kind != .file) return error.NotAFile;
    var buf: [4096]u8 = undefined;
    var reader = file.reader(io, &buf);
    return reader.interface.allocRemaining(gpa, .limited(max_bytes));
}

fn isBelow(path: []const u8, directory: []const u8) bool {
    const rest = std.mem.cutPrefix(u8, path, directory) orelse return false;
    if (rest.len == 0) return false;
    return std.fs.path.isSep(rest[0]) or std.fs.path.isSep(directory[directory.len - 1]);
}

const types = [_]struct { []const u8, []const u8 }{
    .{ ".html", "text/html" },              .{ ".htm", "text/html" },
    .{ ".xhtml", "application/xhtml+xml" }, .{ ".xht", "application/xhtml+xml" },
    .{ ".js", "text/javascript" },          .{ ".mjs", "text/javascript" },
    .{ ".css", "text/css" },                .{ ".json", "application/json" },
    .{ ".svg", "image/svg+xml" },           .{ ".png", "image/png" },
    .{ ".jpg", "image/jpeg" },              .{ ".jpeg", "image/jpeg" },
    .{ ".gif", "image/gif" },               .{ ".webp", "image/webp" },
    .{ ".txt", "text/plain" },              .{ ".md", "text/plain" },
    .{ ".xml", "application/xml" },         .{ ".woff2", "font/woff2" },
    .{ ".ttf", "font/ttf" },
};

pub fn typeOf(path: []const u8) []const u8 {
    const extension = std.fs.path.extension(path);
    for (types) |entry| if (std.ascii.eqlIgnoreCase(entry[0], extension)) return entry[1];
    return "application/octet-stream";
}

test "a path becomes an address and a path again" {
    const gpa = std.testing.allocator;
    const path = if (is_windows) "C:\\a b\\ä#?%.html" else "/a b/ä#?%.html";
    const url = try toUrl(gpa, path);
    defer gpa.free(url);
    try std.testing.expectEqualStrings(if (is_windows) "file:///C:/a%20b/%C3%A4%23%3F%25.html" else "file:///a%20b/%C3%A4%23%3F%25.html", url);
    const again = try toPath(gpa, url);
    defer gpa.free(again);
    try std.testing.expectEqualStrings(if (is_windows) "C:/a b/ä#?%.html" else path, again);
    for ([_][]const u8{ "file://server/a", "file:a", "http://a/b", "file:///a%00b" }) |wrong| {
        try std.testing.expectError(error.InvalidUrl, toPath(gpa, wrong));
    }
}

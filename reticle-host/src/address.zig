//! What a person typed, as an address.

const std = @import("std");
const net = @import("net");
const local_files = @import("local_files.zig");

/// The address of the page that `text` stands for: an address with its scheme, the path of a file that
/// is there, or the name of a server, which gets `https`, or `http` when it is this machine. The caller
/// frees it.
pub fn addressOf(gpa: std.mem.Allocator, io: std.Io, text: []const u8) ![]u8 {
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    if (trimmed.len == 0) return error.InvalidUrl;
    for ([_][]const u8{ "http://", "https://", "file://", "data:", "about:" }) |scheme| {
        if (std.ascii.startsWithIgnoreCase(trimmed, scheme)) return normal(gpa, trimmed);
    }
    if (std.Io.Dir.cwd().realPathFileAlloc(io, trimmed, gpa)) |path| {
        defer gpa.free(path);
        return local_files.toUrl(gpa, path);
    } else |err| if (err == error.OutOfMemory) return err;

    const name = trimmed[0 .. std.mem.indexOfAny(u8, trimmed, ":/?#") orelse trimmed.len];
    // Neither a file nor a name of a server.
    if (name.len == 0 or (std.mem.indexOfScalar(u8, name, '.') == null and !std.ascii.eqlIgnoreCase(name, "localhost"))) return error.FileNotFound;
    const is_here = std.ascii.eqlIgnoreCase(name, "localhost") or std.mem.startsWith(u8, name, "127.");
    const whole = try std.mem.concat(gpa, u8, &.{ if (is_here) "http://" else "https://", trimmed });
    defer gpa.free(whole);
    return normal(gpa, whole);
}

fn normal(gpa: std.mem.Allocator, text: []const u8) ![]u8 {
    var buf: [net.url.max_url_bytes + net.url.max_fragment_bytes]u8 = undefined;
    const parsed = net.url.Url.parse(text) catch |err| switch (err) {
        error.UnsupportedScheme => return gpa.dupe(u8, text),
        else => return err,
    };
    return gpa.dupe(u8, try parsed.formatHrefWithFragment(&buf));
}

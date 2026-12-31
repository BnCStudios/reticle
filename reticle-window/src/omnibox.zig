//! What somebody typed where the address is: an address, or words to search for. Pure, apart from a look
//! whether a file is there.
const std = @import("std");
const host = @import("host");

pub const search_prefix = "https://duckduckgo.com/?q=";
/// The page of a new tab. It has no address to show.
pub const start_page = "about:newtab";

/// The address to go to. The caller frees it. Only an absolute path is a file, so what a word means never
/// depends on the directory that the program was started in.
pub fn destination(gpa: std.mem.Allocator, io: std.Io, typed: []const u8) ![]u8 {
    const text = std.mem.trim(u8, typed, " \t\r\n");
    if (text.len == 0) return error.InvalidUrl;
    if (hasScheme(text)) return host.addressOf(gpa, io, text);
    if (std.fs.path.isAbsolute(text)) {
        if (host.addressOf(gpa, io, text)) |url| return url else |err| if (err == error.OutOfMemory) return err;
        return searchFor(gpa, text);
    }
    if (isServer(text)) {
        // Neither a router nor a server that somebody is writing has a certificate.
        const whole = try std.mem.concat(gpa, u8, &.{ if (isLocal(text)) "http://" else "https://", text });
        defer gpa.free(whole);
        if (host.addressOf(gpa, io, whole)) |url| return url else |err| if (err == error.OutOfMemory) return err;
    }
    return searchFor(gpa, text);
}

/// Scripts are left out: nobody types them, but people are talked into pasting them.
fn hasScheme(text: []const u8) bool {
    for ([_][]const u8{ "http://", "https://", "file://", "data:", "about:" }) |scheme|
        if (std.ascii.startsWithIgnoreCase(text, scheme)) return true;
    return false;
}

fn nameIn(text: []const u8) []const u8 {
    if (text[0] == '[') return text[0 .. (std.mem.indexOfScalar(u8, text, ']') orelse return "") + 1];
    return text[0 .. std.mem.indexOfAny(u8, text, ":/?#") orelse text.len];
}

/// Whether the text begins with something that can only be a server. Names with letters beyond ASCII are
/// none: the network part of Reticle cannot write them the way that name servers want them.
pub fn isServer(text: []const u8) bool {
    if (text.len == 0 or std.mem.indexOfAny(u8, text, " \t\"<>\\") != null) return false;
    const name = nameIn(text);
    if (name.len == 0 or std.mem.indexOfScalar(u8, name, '@') != null) return false;
    const rest = text[name.len..];
    // A question about a name, not an address with an empty query.
    if (std.mem.eql(u8, rest, "?")) return false;
    if (rest.len > 0 and rest[0] == ':') {
        const end = std.mem.indexOfAnyPos(u8, rest, 1, "/?#") orelse rest.len;
        _ = std.fmt.parseInt(u16, rest[1..end], 10) catch return false;
        // Such as `nas:8080`.
        if (hasLabels(name)) return true;
    }
    if (name[0] == '[') return if (std.Io.net.Ip6Address.parse(name[1 .. name.len - 1], 0)) |_| true else |_| false;
    if (std.ascii.eqlIgnoreCase(name, "localhost") or isIp4(name)) return true;
    if (!hasLabels(name)) return false;
    const whole = if (name[name.len - 1] == '.') name[0 .. name.len - 1] else name;
    const last = whole[(std.mem.lastIndexOfScalar(u8, whole, '.') orelse return false) + 1 ..];
    if (std.ascii.startsWithIgnoreCase(last, "xn--")) return true;
    if (last.len < 2) return false;
    for (last) |c| if (!std.ascii.isAlphabetic(c)) return false;
    return true;
}

fn hasLabels(name: []const u8) bool {
    var labels = std.mem.splitScalar(u8, if (std.mem.endsWith(u8, name, ".")) name[0 .. name.len - 1] else name, '.');
    while (labels.next()) |label| {
        if (label.len == 0 or label.len > 63 or label[0] == '-' or label[label.len - 1] == '-') return false;
        for (label) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return false;
    }
    return true;
}

fn isIp4(name: []const u8) bool {
    return if (std.Io.net.Ip4Address.parse(name, 0)) |_| true else |_| false;
}

fn isLocal(text: []const u8) bool {
    const name = nameIn(text);
    return name[0] == '[' or std.mem.indexOfScalar(u8, name, '.') == null or isIp4(name) or
        std.ascii.endsWithIgnoreCase(name, ".localhost") or std.ascii.endsWithIgnoreCase(name, ".local");
}

pub fn searchFor(gpa: std.mem.Allocator, words: []const u8) std.mem.Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, search_prefix);
    for (words) |c| switch (c) {
        ' ' => try out.append(gpa, '+'),
        'A'...'Z', 'a'...'z', '0'...'9', '-', '_', '.', '~' => try out.append(gpa, c),
        else => try out.print(gpa, "%{X:0>2}", .{c}),
    };
    return out.toOwnedSlice(gpa);
}

/// An address in the parts that a person has to tell apart. The server is what counts, so nothing before it
/// may look like it.
pub const Parts = struct {
    /// What is wrong or special about how the page came. Empty for `https`.
    note: []const u8 = "",
    server: []const u8,
    rest: []const u8,
};

pub fn partsOf(url: []const u8) Parts {
    if (std.ascii.eqlIgnoreCase(url, start_page)) return .{ .server = "", .rest = "" };
    const end = std.mem.indexOf(u8, url, "://") orelse return .{ .server = "", .rest = url };
    const scheme = url[0..end];
    const after = url[end + 3 ..];
    if (std.ascii.eqlIgnoreCase(scheme, "file")) return .{ .note = "File", .server = "", .rest = after };
    const authority = after[0 .. std.mem.indexOfAny(u8, after, "/?#") orelse after.len];
    const server = authority[if (std.mem.lastIndexOfScalar(u8, authority, '@')) |at| at + 1 else 0..];
    const rest = after[authority.len..];
    return .{
        .note = if (std.ascii.eqlIgnoreCase(scheme, "https")) "" else "Not secure",
        .server = server,
        .rest = if (std.mem.eql(u8, rest, "/")) "" else rest,
    };
}

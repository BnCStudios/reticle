//! Bounded local navigation target policy. No network or ambient origin.
//! Callers still bind the returned path to a previously selected origin and
//! independently revalidate at the request sink.
const std = @import("std");

pub const max_path_bytes: usize = 512;

pub const Path = struct {
    bytes: [max_path_bytes]u8 = undefined,
    len: usize = 0,

    pub fn slice(self: *const Path) []const u8 {
        return self.bytes[0..self.len];
    }
};

fn eq(left: []const u8, right: []const u8) bool {
    return std.ascii.eqlIgnoreCase(left, right);
}

fn validSegment(segment: []const u8) bool {
    if (segment.len == 0 or eq(segment, ".") or eq(segment, "..")) return false;
    for (segment) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_' and c != '.') return false;
    }
    return true;
}

/// Validate only ASCII slash-delimited relative or origin-relative paths.
/// No URL decoding, slash collapsing, ambient-base lookup, or dot removal
/// is performed. Syntax that needs those operations is outside this profile.
pub fn validateHref(href: []const u8) !void {
    if (href.len == 0 or href.len > max_path_bytes) return error.InvalidAnchorHref;
    if (href.len == 1 and href[0] == '/') return;
    const begin: usize = if (href[0] == '/') 1 else 0;
    const end = href.len - @as(usize, @intFromBool(href[href.len - 1] == '/'));
    var segments = std.mem.splitScalar(u8, href[begin..end], '/');
    while (segments.next()) |segment| {
        if (!validSegment(segment)) return error.InvalidAnchorHref;
    }
}

/// Admitted target from the provided attribute view. The caller must first
/// establish that this view belongs to a source-authored HTML anchor and
/// report duplicates if its parser normally discards them.
pub fn admittedHref(attributes: anytype) ![]const u8 {
    const href = try authoredHref(attributes);
    try validateHref(href);
    return href;
}

/// Same-context checks only. The explicitly pinned parent-edge caller must
/// establish a source digest and one exact authorized raw value separately.
pub fn authoredHref(attributes: anytype) ![]const u8 {
    var found: ?[]const u8 = null;
    var target_seen = false;
    for (attributes) |attribute| {
        const name: []const u8 = attribute.name;
        if (eq(name, "href")) {
            if (found != null) return error.DuplicateAnchorHref;
            found = attribute.value;
        } else if (eq(name, "target")) {
            if (target_seen or (attribute.value.len != 0 and !eq(attribute.value, "_self")))
                return error.UnsupportedAnchorTarget;
            target_seen = true;
        } else if (eq(name, "download") or eq(name, "ping") or eq(name, "attributionsrc") or
            eq(name, "data-on-click") or (name.len > 2 and eq(name[0..2], "on")))
        {
            return error.UnsupportedAnchorBehavior;
        }
    }
    return found orelse error.MissingAnchorHref;
}

fn htmlSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}

fn attrNameByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == ':' or c == '-' or c == '_' or c == '.';
}

/// Guard an exact source-backed opening token before a first-wins attribute
/// view can erase duplicates. This is an intentionally stricter syntactic
/// validator, not an independent HTML parser or a source-node selector.
pub fn validateOpening(opening: []const u8) !void {
    if (opening.len < 3 or opening[0] != '<' or !eq(opening[1..2], "a") or opening[opening.len - 1] != '>')
        return error.InvalidAnchorOpening;
    if (opening[2] != '>' and opening[2] != '/' and !htmlSpace(opening[2])) return error.InvalidAnchorOpening;
    const end = opening.len - 1;
    var i: usize = 2;
    var href_seen = false;
    var target_seen = false;
    while (i < end) {
        while (i < end and htmlSpace(opening[i])) i += 1;
        if (i == end or (opening[i] == '/' and i + 1 == end)) break;
        const name_at = i;
        while (i < end and attrNameByte(opening[i])) i += 1;
        if (i == name_at) return error.InvalidAnchorOpening;
        if (eq(opening[name_at..i], "href")) {
            if (href_seen) return error.DuplicateAnchorHref;
            href_seen = true;
        } else if (eq(opening[name_at..i], "target")) {
            if (target_seen) return error.UnsupportedAnchorTarget;
            target_seen = true;
        }
        // Whitespace between this name and the next name is legal for a
        // valueless attribute. Re-use it as a delimiter, not as a value.
        const after_name = i;
        while (i < end and htmlSpace(opening[i])) i += 1;
        if (i == end or opening[i] != '=') {
            i = after_name;
            continue;
        }
        i += 1;
        while (i < end and htmlSpace(opening[i])) i += 1;
        if (i == end) return error.InvalidAnchorOpening;
        if (opening[i] == '"' or opening[i] == '\'') {
            const quote = opening[i];
            i += 1;
            while (i < end and opening[i] != quote) : (i += 1) {
                if (opening[i] == 0) return error.InvalidAnchorOpening;
            }
            if (i == end) return error.InvalidAnchorOpening;
            i += 1;
        } else {
            const value_at = i;
            while (i < end and !htmlSpace(opening[i])) : (i += 1) {
                if (opening[i] < ' ' or opening[i] == '<' or opening[i] == '>' or
                    opening[i] == '"' or opening[i] == '\'' or opening[i] == '=' or opening[i] == '`')
                    return error.InvalidAnchorOpening;
            }
            if (i == value_at) return error.InvalidAnchorOpening;
        }
        if (i < end and !htmlSpace(opening[i]) and !(opening[i] == '/' and i + 1 == end))
            return error.InvalidAnchorOpening;
    }
    if (!href_seen) return error.MissingAnchorHref;
}

/// Resolve a safe authored href against the captured document path.
/// Returns owned bytes; transport must recheck the destination independently.
pub fn resolve(document_path: []const u8, href: []const u8) !Path {
    if (document_path.len == 0 or document_path[0] != '/') return error.InvalidAnchorDocumentPath;
    validateHref(document_path) catch return error.InvalidAnchorDocumentPath;
    try validateHref(href);
    const base = if (href[0] == '/') "" else document_path[0 .. std.mem.lastIndexOfScalar(u8, document_path, '/').? + 1];
    const total = base.len + href.len;
    if (total > max_path_bytes) return error.InvalidAnchorHref;
    var result: Path = .{ .len = total };
    @memcpy(result.bytes[0..base.len], base);
    @memcpy(result.bytes[base.len..total], href);
    return result;
}

test "path resolution keeps the trusted directory, not an ambient base or authority" {
    const cases = .{
        .{ "/docs/index", "next", "/docs/next" },
        .{ "/docs/", "chapter/one/", "/docs/chapter/one/" },
        .{ "/docs/index", "/help", "/help" },
        .{ "/docs/index", "/", "/" },
        .{ "/", "about.html", "/about.html" },
        .{ "/docs/index", "assets/a..b", "/docs/assets/a..b" },
    };
    inline for (cases) |case| {
        const path = try resolve(case[0], case[1]);
        try std.testing.expectEqualStrings(case[2], path.slice());
    }
}

test "restricted targets cannot introduce a scheme, authority, alternate URL interpretation or excess bytes" {
    for ([_][]const u8{
        "",      "https://example.com/x", "//example.com/x",     "/a//b",        "/a/./b",
        "../x",  "./x",                   "/%2F%2Fx",            "a?x=y",        "a#top",
        "/a\\b", "http:x",                "javascript:alert(1)", "/a/..",        "/a b",
        "/a\t",  "/a\r\n",                "/a@x",                "/caf\xc3\xa9",
    }) |input| {
        try std.testing.expectError(error.InvalidAnchorHref, resolve("/docs/index", input));
    }
    try std.testing.expectError(error.InvalidAnchorDocumentPath, resolve("//else/index", "next"));
    var limit: [512]u8 = @splat('x');
    try std.testing.expectError(error.InvalidAnchorHref, resolve("/docs/index", &limit));
    limit[0] = '/';
    const exact = try resolve("/", &limit);
    try std.testing.expectEqual(@as(usize, 512), exact.len);
}

test "only same-context default navigation may enter this bounded path" {
    const Attribute = struct { name: []const u8, value: []const u8 };
    const allowed = [_]Attribute{ .{ .name = "HRef", .value = "/x" }, .{ .name = "tARGet", .value = "_SeLf" } };
    try std.testing.expectEqualStrings("/x", try admittedHref(&allowed));
    try std.testing.expectEqualStrings("/x", try admittedHref(&[_]Attribute{
        .{ .name = "href", .value = "/x" }, .{ .name = "target", .value = "" },
    }));
    for ([_][]const u8{ "download", "ping", "attributionsrc", "onclick", "DATA-ON-CLICK" }) |attribute| {
        const denied = [_]Attribute{ .{ .name = "href", .value = "/x" }, .{ .name = attribute, .value = "" } };
        try std.testing.expectError(error.UnsupportedAnchorBehavior, admittedHref(&denied));
    }
    for ([_][]const u8{ "_blank", "_parent", " named", " _self ", "_top" }) |target| {
        const denied = [_]Attribute{ .{ .name = "href", .value = "/x" }, .{ .name = "target", .value = target } };
        try std.testing.expectError(error.UnsupportedAnchorTarget, admittedHref(&denied));
    }
    try std.testing.expectError(error.DuplicateAnchorHref, admittedHref(&[_]Attribute{
        .{ .name = "href", .value = "/x" }, .{ .name = "HREF", .value = "/later" },
    }));
}

test "exact opening validator counts real attribute names without matching quoted bytes" {
    try validateOpening("<A hidden title='href=/fake > x' HREF=foo target=_self>");
    try validateOpening("<a HREF=next aria-label='go > there'>");
    try validateOpening("<a href=next/>");
    try std.testing.expectError(error.DuplicateAnchorHref, validateOpening("<a href=/first HREF='/second'>"));
    try std.testing.expectError(error.UnsupportedAnchorTarget, validateOpening("<a href=/first target=_self TARGET=_blank>"));
    try std.testing.expectError(error.InvalidAnchorOpening, validateOpening("<a href='/x'target=_self>"));
    try std.testing.expectError(error.InvalidAnchorOpening, validateOpening("<a href='/x'>junk>"));
    try std.testing.expectError(error.InvalidAnchorOpening, validateOpening("<a href=/x unexpected!>"));
    try std.testing.expectError(error.MissingAnchorHref, validateOpening("<a title='href=/fake'>"));
}

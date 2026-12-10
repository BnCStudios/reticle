//! Closed CSS @import prefix parser. Resource authority belongs to the caller.
const std = @import("std");

const whitespace = " \t\n\r\x0c";
pub const Rule = struct { href: []const u8, media: []const u8, supports: ?[]const u8 = null };

fn blank(c: u8) bool {
    return std.mem.indexOfScalar(u8, whitespace, c) != null;
}

fn skipTrivia(raw: []const u8, cursor: *usize) !void {
    while (cursor.* < raw.len) {
        if (blank(raw[cursor.*])) {
            cursor.* += 1;
        } else if (std.mem.startsWith(u8, raw[cursor.*..], "/*")) {
            const end = std.mem.indexOfPos(u8, raw, cursor.* + 2, "*/") orelse return error.UnsupportedStylesheetImportSyntax;
            cursor.* = end + 2;
        } else return;
    }
}

fn quoted(raw: []const u8, cursor: *usize) ![]const u8 {
    const quote = raw[cursor.*];
    cursor.* += 1;
    const start = cursor.*;
    while (cursor.* < raw.len) : (cursor.* += 1) {
        const c = raw[cursor.*];
        if (c == quote) {
            const value = raw[start..cursor.*];
            cursor.* += 1;
            return value;
        }
        if (c == '\\' or c == '\r' or c == '\n' or c == '\x0c' or c == 0) return error.UnsupportedStylesheetImportSyntax;
    }
    return error.UnsupportedStylesheetImportSyntax;
}

/// Leave non-import bytes unchanged. A later @import in the remaining
/// stylesheet will still be refused by the normal certified CSS parser.
pub fn parsePrefix(raw: []const u8, offset: *usize) !?Rule {
    var at = offset.*;
    try skipTrivia(raw, &at);
    const head = "@import";
    if (!std.ascii.startsWithIgnoreCase(raw[at..], head)) return null;
    at += head.len;
    if (at == raw.len) return error.UnsupportedStylesheetImportSyntax;
    // @important and at-keywords with longer identifier names are not imports.
    const next = raw[at];
    if (std.ascii.isAlphanumeric(next) or next == '-' or next == '_') return null;
    try skipTrivia(raw, &at);
    if (at == raw.len) return error.UnsupportedStylesheetImportSyntax;
    const href = if (raw[at] == '\'' or raw[at] == '"') try quoted(raw, &at) else url: {
        if (!std.ascii.startsWithIgnoreCase(raw[at..], "url(")) return error.UnsupportedStylesheetImportSyntax;
        at += 4;
        try skipTrivia(raw, &at);
        if (at == raw.len) return error.UnsupportedStylesheetImportSyntax;
        const value = if (raw[at] == '\'' or raw[at] == '"') try quoted(raw, &at) else unquoted: {
            const start = at;
            while (at < raw.len and !blank(raw[at]) and raw[at] != ')') : (at += 1) {
                switch (raw[at]) {
                    '"', 39, 92, '(' => return error.UnsupportedStylesheetImportSyntax,
                    else => {},
                }
            }
            break :unquoted raw[start..at];
        };
        try skipTrivia(raw, &at);
        if (at == raw.len or raw[at] != ')') return error.UnsupportedStylesheetImportSyntax;
        at += 1;
        break :url value;
    };
    if (href.len == 0) return error.UnsupportedStylesheetImportSyntax;
    try skipTrivia(raw, &at);
    var supports: ?[]const u8 = null;
    if (std.ascii.startsWithIgnoreCase(raw[at..], "supports(")) {
        const start = at + "supports(".len - 1;
        at = start + 1;
        var depth: usize = 1;
        while (at < raw.len and depth != 0) : (at += 1) {
            if (std.mem.startsWith(u8, raw[at..], "/*")) {
                const end = std.mem.indexOfPos(u8, raw, at + 2, "*/") orelse return error.UnsupportedStylesheetImportSyntax;
                at = end + 1;
                continue;
            }
            switch (raw[at]) {
                '(' => {
                    depth += 1;
                    if (depth > 8) return error.UnsupportedStylesheetImportSyntax;
                },
                ')' => depth -= 1,
                '{', '}', '@', 92, '"', 39, ';' => return error.UnsupportedStylesheetImportSyntax,
                else => {},
            }
        }
        if (depth != 0) return error.UnsupportedStylesheetImportSyntax;
        supports = raw[start..at];
        try skipTrivia(raw, &at);
    }
    const media_start = at;
    var depth: usize = 0;
    while (at < raw.len) : (at += 1) {
        if (std.mem.startsWith(u8, raw[at..], "/*")) {
            const end = std.mem.indexOfPos(u8, raw, at + 2, "*/") orelse return error.UnsupportedStylesheetImportSyntax;
            at = end + 1;
            continue;
        }
        if (depth == 0 and raw[at] == ';') {
            const media = std.mem.trim(u8, raw[media_start..at], whitespace);
            // Labels and supports() have cascade semantics this profile does
            // not project into a different origin or layer.
            if (std.ascii.startsWithIgnoreCase(media, "layer(") or
                std.ascii.eqlIgnoreCase(media, "layer") or
                std.ascii.startsWithIgnoreCase(media, "layer ") or
                std.ascii.startsWithIgnoreCase(media, "supports("))
                return error.UnsupportedStylesheetImportQualifier;
            offset.* = at + 1;
            return .{ .href = href, .media = media, .supports = supports };
        }
        switch (raw[at]) {
            '(' => depth += 1,
            ')' => {
                if (depth == 0) return error.UnsupportedStylesheetImportSyntax;
                depth -= 1;
            },
            '{', '}', '@', '\\', '"', '\'' => return error.UnsupportedStylesheetImportSyntax,
            else => {},
        }
    }
    return error.UnsupportedStylesheetImportSyntax;
}

/// This profile normalizes comments only at boundaries already separated
/// by authored whitespace. Do not turn a token splice or escape into a
/// different accepted query.
pub fn mediaWithoutTrivia(raw: []const u8, scratch: []u8) ![]const u8 {
    if (std.mem.indexOf(u8, raw, "/*") == null) return raw;
    if (raw.len > scratch.len) return error.UnsupportedStylesheetImportSyntax;
    @memcpy(scratch[0..raw.len], raw);
    var offset: usize = 0;
    while (std.mem.indexOfPos(u8, raw, offset, "/*")) |start| {
        const end = (std.mem.indexOfPos(u8, raw, start + 2, "*/") orelse return error.UnsupportedStylesheetImportSyntax) + 2;
        if (start == 0 or end == raw.len or !blank(raw[start - 1]) or !blank(raw[end]))
            return error.UnsupportedStylesheetImportSyntax;
        @memset(scratch[start..end], ' ');
        offset = end;
    }
    return scratch[0..raw.len];
}

test "closed prefix imports preserve media and CSS tail" {
    const x = "/*hi*/ @IMPORT url( '../common/wide.css' ) screen and (min-width: 30px);\n@import \"a.css\";p{color:red}";
    var a: usize = 0;
    const first = (try parsePrefix(x, &a)).?;
    try std.testing.expectEqualStrings("../common/wide.css", first.href);
    try std.testing.expectEqualStrings("screen and (min-width: 30px)", first.media);
    const second = (try parsePrefix(x, &a)).?;
    try std.testing.expectEqualStrings("a.css", second.href);
    try std.testing.expectEqualStrings("", second.media);
    try std.testing.expectEqual(@as(?Rule, null), try parsePrefix(x, &a));
    try std.testing.expectEqualStrings("p{color:red}", x[a..]);
}

test "unsupported or malformed qualifiers remain fail closed" {
    for ([_][]const u8{ "@import 'a.css' layer(foo);", "@import 'a.css' layer;" }) |x| {
        var a: usize = 0;
        try std.testing.expectError(error.UnsupportedStylesheetImportQualifier, parsePrefix(x, &a));
        try std.testing.expectEqual(@as(usize, 0), a);
    }
    for ([_][]const u8{ "@import 'a.css'", "@import url(a.css); @import url('bad.css);", "@import 'a.css' (min-width:25px; " }) |x| {
        var a: usize = 0;
        if (std.mem.startsWith(u8, x, "@import url(a.css)")) _ = try parsePrefix(x, &a);
        try std.testing.expectError(error.UnsupportedStylesheetImportSyntax, parsePrefix(x, &a));
    }
}

test "import supports delegates a preserved conditional token stream" {
    var cursor: usize = 0;
    const a = (try parsePrefix("@import 'a.css' supports((display:block) and (color:green)) screen;", &cursor)).?;
    try std.testing.expectEqualStrings("((display:block) and (color:green))", a.supports.?);
    try std.testing.expectEqualStrings("screen", a.media);
}

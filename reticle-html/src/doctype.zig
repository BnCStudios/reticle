//! HTML DOCTYPE tokenization and the document mode selected by the initial insertion mode.

const std = @import("std");
const input = @import("input.zig");
const Allocator = std.mem.Allocator;

pub const Mode = enum { no_quirks, limited_quirks, quirks };

pub const Doctype = struct {
    name: ?[]const u8 = null,
    public_id: ?[]const u8 = null,
    system_id: ?[]const u8 = null,
    force_quirks: bool = false,

    pub fn deinit(self: Doctype, allocator: Allocator) void {
        if (self.name) |s| allocator.free(s);
        if (self.public_id) |s| allocator.free(s);
        if (self.system_id) |s| allocator.free(s);
    }

    /// The tree and DOM store the name and identifiers together in Node.text.
    /// Borrow a bare name, otherwise join the fields in the document arena.
    pub fn payload(self: Doctype, arena: Allocator) Allocator.Error![]const u8 {
        const name = self.name orelse "";
        if (self.public_id) |pub_id| {
            const p = quoteFor(pub_id);
            if (self.system_id) |sys_id| {
                const s = quoteFor(sys_id);
                return std.mem.concat(arena, u8, &.{ name, " PUBLIC ", p, pub_id, p, " ", s, sys_id, s });
            }
            return std.mem.concat(arena, u8, &.{ name, " PUBLIC ", p, pub_id, p });
        }
        if (self.system_id) |sys_id| {
            const s = quoteFor(sys_id);
            return std.mem.concat(arena, u8, &.{ name, " SYSTEM ", s, sys_id, s });
        }
        return name;
    }

    fn quoteFor(id: []const u8) []const u8 {
        // An identifier cannot contain the delimiter used to parse it.
        return if (std.mem.indexOfScalar(u8, id, '"') == null) "\"" else "'";
    }

    /// HTML §13.2.6.4.1. Some valid tokens also put a document in quirks mode.
    pub fn mode(self: Doctype) Mode {
        if (self.force_quirks or !std.mem.eql(u8, self.name orelse "", "html")) return .quirks;
        const system = self.system_id orelse "";
        if (std.ascii.eqlIgnoreCase(system, "http://www.ibm.com/data/dtd/v11/ibmxhtml1-transitional.dtd")) return .quirks;

        const public = self.public_id orelse return .no_quirks;
        if (std.ascii.eqlIgnoreCase(public, "HTML") or
            std.ascii.eqlIgnoreCase(public, "-//W3O//DTD W3 HTML Strict 3.0//EN//") or
            std.ascii.eqlIgnoreCase(public, "-/W3C/DTD HTML 4.0 Transitional/EN")) return .quirks;
        for (quirks_prefixes) |prefix| {
            if (std.ascii.startsWithIgnoreCase(public, prefix)) return .quirks;
        }
        if (std.ascii.startsWithIgnoreCase(public, "-//W3C//DTD HTML 4.01 Frameset//") or
            std.ascii.startsWithIgnoreCase(public, "-//W3C//DTD HTML 4.01 Transitional//"))
        {
            return if (system.len == 0) .quirks else .limited_quirks;
        }
        if (std.ascii.startsWithIgnoreCase(public, "-//W3C//DTD XHTML 1.0 Frameset//") or
            std.ascii.startsWithIgnoreCase(public, "-//W3C//DTD XHTML 1.0 Transitional//")) return .limited_quirks;
        return .no_quirks;
    }
};

const whitespace = " \t\n\r\x0c";

/// Parse the bytes after "<!DOCTYPE" up to the first '>' (even within quotes)
/// or EOF. Only a closing '>' sets terminated. Each present field is owned.
pub fn parse(allocator: Allocator, raw: []const u8, terminated: bool, max_name: usize, max_id: usize) Allocator.Error!Doctype {
    var rest = std.mem.trimStart(u8, raw, whitespace);
    if (rest.len == 0) return .{ .force_quirks = true };
    const end = std.mem.indexOfAny(u8, rest, whitespace) orelse rest.len;
    var token = Doctype{
        .name = try input.copy(allocator, input.bounded(rest[0..end], max_name), true, true),
        .force_quirks = !terminated,
    };
    errdefer token.deinit(allocator);
    rest = std.mem.trimStart(u8, rest[end..], whitespace);
    if (rest.len == 0) return token;

    // Missing whitespace before a quote is a parse error but does not force quirks.
    if (std.ascii.startsWithIgnoreCase(rest, "public")) {
        rest = std.mem.trimStart(u8, rest["public".len..], whitespace);
        if (!try identifier(allocator, &rest, &token.public_id, max_id)) {
            token.force_quirks = true;
            return token;
        }
        if (rest.len == 0) return token;
    } else if (std.ascii.startsWithIgnoreCase(rest, "system")) {
        rest = std.mem.trimStart(u8, rest["system".len..], whitespace);
    } else {
        token.force_quirks = true;
        return token;
    }

    if (!try identifier(allocator, &rest, &token.system_id, max_id)) {
        token.force_quirks = true;
    } else if (rest.len != 0) {
        // Trailing junk after a complete system ID enters the bogus state.
        // Even EOF in that state leaves the force-quirks flag off.
        token.force_quirks = false;
    }
    return token;
}

/// A missing opening quote leaves the identifier absent. A missing closing
/// quote preserves the partial identifier. Both cases force quirks.
fn identifier(allocator: Allocator, rest: *[]const u8, field: *?[]const u8, max_id: usize) Allocator.Error!bool {
    const s = rest.*;
    if (s.len == 0 or (s[0] != '\'' and s[0] != '"')) return false;
    const end = std.mem.indexOfScalarPos(u8, s, 1, s[0]) orelse s.len;
    field.* = try input.copy(allocator, input.bounded(s[1..end], max_id), true, false);
    if (end == s.len) return false;
    rest.* = std.mem.trimStart(u8, s[end + 1 ..], whitespace);
    return true;
}

const quirks_prefixes = [_][]const u8{
    "+//Silmaril//dtd html Pro v0r11 19970101//",
    "-//AS//DTD HTML 3.0 asWedit + extensions//",
    "-//AdvaSoft Ltd//DTD HTML 3.0 asWedit + extensions//",
    "-//IETF//DTD HTML 2.0 Level 1//",
    "-//IETF//DTD HTML 2.0 Level 2//",
    "-//IETF//DTD HTML 2.0 Strict Level 1//",
    "-//IETF//DTD HTML 2.0 Strict Level 2//",
    "-//IETF//DTD HTML 2.0 Strict//",
    "-//IETF//DTD HTML 2.0//",
    "-//IETF//DTD HTML 2.1E//",
    "-//IETF//DTD HTML 3.0//",
    "-//IETF//DTD HTML 3.2 Final//",
    "-//IETF//DTD HTML 3.2//",
    "-//IETF//DTD HTML 3//",
    "-//IETF//DTD HTML Level 0//",
    "-//IETF//DTD HTML Level 1//",
    "-//IETF//DTD HTML Level 2//",
    "-//IETF//DTD HTML Level 3//",
    "-//IETF//DTD HTML Strict Level 0//",
    "-//IETF//DTD HTML Strict Level 1//",
    "-//IETF//DTD HTML Strict Level 2//",
    "-//IETF//DTD HTML Strict Level 3//",
    "-//IETF//DTD HTML Strict//",
    "-//IETF//DTD HTML//",
    "-//Metrius//DTD Metrius Presentational//",
    "-//Microsoft//DTD Internet Explorer 2.0 HTML Strict//",
    "-//Microsoft//DTD Internet Explorer 2.0 HTML//",
    "-//Microsoft//DTD Internet Explorer 2.0 Tables//",
    "-//Microsoft//DTD Internet Explorer 3.0 HTML Strict//",
    "-//Microsoft//DTD Internet Explorer 3.0 HTML//",
    "-//Microsoft//DTD Internet Explorer 3.0 Tables//",
    "-//Netscape Comm. Corp.//DTD HTML//",
    "-//Netscape Comm. Corp.//DTD Strict HTML//",
    "-//O'Reilly and Associates//DTD HTML 2.0//",
    "-//O'Reilly and Associates//DTD HTML Extended 1.0//",
    "-//O'Reilly and Associates//DTD HTML Extended Relaxed 1.0//",
    "-//SQ//DTD HTML 2.0 HoTMetaL + extensions//",
    "-//SoftQuad Software//DTD HoTMetaL PRO 6.0::19990601::extensions to HTML 4.0//",
    "-//SoftQuad//DTD HoTMetaL PRO 4.0::19971010::extensions to HTML 4.0//",
    "-//Spyglass//DTD HTML 2.0 Extended//",
    "-//Sun Microsystems Corp.//DTD HotJava HTML//",
    "-//Sun Microsystems Corp.//DTD HotJava Strict HTML//",
    "-//W3C//DTD HTML 3 1995-03-24//",
    "-//W3C//DTD HTML 3.2 Draft//",
    "-//W3C//DTD HTML 3.2 Final//",
    "-//W3C//DTD HTML 3.2//",
    "-//W3C//DTD HTML 3.2S Draft//",
    "-//W3C//DTD HTML 4.0 Frameset//",
    "-//W3C//DTD HTML 4.0 Transitional//",
    "-//W3C//DTD HTML Experimental 19960712//",
    "-//W3C//DTD HTML Experimental 970421//",
    "-//W3C//DTD W3 HTML//",
    "-//W3O//DTD W3 HTML 3.0//",
    "-//WebTechs//DTD Mozilla HTML 2.0//",
    "-//WebTechs//DTD Mozilla HTML//",
};

test "DOCTYPE lowercases only the name and keeps empty and absent identifiers distinct" {
    const a = std.testing.allocator;
    const token = try parse(a, "HTmL pUbLiC'Ab\r\nC\x00'\"\"", true, 128, 256);
    defer token.deinit(a);
    try std.testing.expectEqualStrings("html", token.name.?);
    try std.testing.expectEqualStrings("Ab\nC\u{fffd}", token.public_id.?);
    try std.testing.expectEqualStrings("", token.system_id.?);
    try std.testing.expect(!token.force_quirks);

    const sys = try parse(a, " html SyStEm \"Case.DTD\"", true, 128, 256);
    defer sys.deinit(a);
    try std.testing.expect(sys.public_id == null);
    try std.testing.expectEqualStrings("Case.DTD", sys.system_id.?);
    try std.testing.expect(!sys.force_quirks);
}

test "DOCTYPE malformed identifiers, EOF and bogus state" {
    const a = std.testing.allocator;
    const missing = try parse(a, "\r\n", true, 128, 256);
    defer missing.deinit(a);
    try std.testing.expect(missing.name == null and missing.force_quirks);

    const partial = try parse(a, " html PUBLIC '' 'abc", true, 128, 256);
    defer partial.deinit(a);
    try std.testing.expectEqualStrings("", partial.public_id.?);
    try std.testing.expectEqualStrings("abc", partial.system_id.?);
    try std.testing.expect(partial.force_quirks);

    for ([_][]const u8{ "html", "html PUBLIC 'ok'", "html SYSTEM 'ok' " }) |raw| {
        const token = try parse(a, raw, false, 128, 256);
        defer token.deinit(a);
        try std.testing.expect(token.force_quirks);
    }
    for ([_]bool{ true, false }) |terminated| {
        const bogus = try parse(a, " html SYSTEM 'ok' extra", terminated, 128, 256);
        defer bogus.deinit(a);
        try std.testing.expect(!bogus.force_quirks);
        const unquoted = try parse(a, " html PUBLIC 'ok' extra", terminated, 128, 256);
        defer unquoted.deinit(a);
        try std.testing.expect(unquoted.system_id == null and unquoted.force_quirks);
    }
}

test "DOCTYPE tree payload preserves quotes inside identifiers and drops bogus suffixes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const token = try parse(a, " HTML pUbLiC'A\"b'\"C'd\" junk", true, 128, 256);
    try std.testing.expectEqualStrings("html PUBLIC 'A\"b' \"C'd\"", try token.payload(a));
    const system = try parse(a, " HTML sYstEm 'test.DTD'", true, 128, 256);
    try std.testing.expectEqualStrings("html SYSTEM \"test.DTD\"", try system.payload(a));
}

test "DOCTYPE limits do not change where identifiers end" {
    const a = std.testing.allocator;
    const token = try parse(a, " H\x00ML public 'abcd' 'a\r\nb'", true, 4, 3);
    defer token.deinit(a);
    try std.testing.expectEqualStrings("h\u{fffd}", token.name.?);
    try std.testing.expectEqualStrings("abc", token.public_id.?);
    try std.testing.expectEqualStrings("a\nb", token.system_id.?);
    try std.testing.expect(!token.force_quirks);
}

test "DOCTYPE document modes distinguish legacy prefixes, full matches and system IDs" {
    var token = Doctype{ .name = "html" };
    try std.testing.expectEqual(Mode.no_quirks, token.mode());
    token.public_id = "html5";
    try std.testing.expectEqual(Mode.no_quirks, token.mode());
    token.public_id = "-//ietf//dtd html 2.0//EN";
    try std.testing.expectEqual(Mode.quirks, token.mode());
    token.public_id = "-//W3C//DTD HTML 4.01 Transitional//EN";
    try std.testing.expectEqual(Mode.quirks, token.mode());
    token.system_id = "";
    try std.testing.expectEqual(Mode.quirks, token.mode());
    token.system_id = "s";
    try std.testing.expectEqual(Mode.limited_quirks, token.mode());
    token.public_id = "-//W3C//DTD XHTML 1.0 Frameset//EN";
    token.system_id = null;
    try std.testing.expectEqual(Mode.limited_quirks, token.mode());
    token.force_quirks = true;
    try std.testing.expectEqual(Mode.quirks, token.mode());
}

//! Bounded XML 1.0 reader for the inert XHTML snapshot profile.
//! This is not a general XML processor. It never resolves a DTD or processes
//! application instructions, namespace prefixes, or user-defined entities.
const std = @import("std");

pub const Attribute = struct { name: []const u8, value: []const u8 };
pub const Row = struct {
    pub const Kind = enum { element, text };
    kind: Kind,
    parent: ?u16,
    value: []const u8,
    attrs: []const Attribute = &.{},
};
pub const Limits = struct {
    bytes: usize = 262_144,
    nodes: usize = 4096,
    depth: usize = 64,
};
const ns = "http://www.w3.org/1999/xhtml";
const attrs_limit = 64;
const E = error{
    OutOfMemory,
    XmlInputLimit,
    XmlMalformed,
    XmlUnsupportedSyntax,
    XmlUnsupportedNamespace,
    XmlUnsupportedEntity,
    XmlUnsupportedDoctype,
    XmlUnsupportedEncoding,
};

/// All allocations, including normalized source and borrowed slices, belong
/// to a caller-owned scratch arena that must outlive the rows.
pub fn parse(allocator: std.mem.Allocator, input: []const u8, limits: Limits) E![]Row {
    if (input.len > limits.bytes or limits.nodes == 0 or limits.nodes > 65_536 or
        limits.depth == 0 or limits.depth > 256) return error.XmlInputLimit;
    const bytes = if (std.mem.startsWith(u8, input, "\xef\xbb\xbf")) input[3..] else input;
    var view = std.unicode.Utf8View.init(bytes) catch return error.XmlUnsupportedEncoding;
    var chars = view.iterator();
    while (chars.nextCodepoint()) |cp| if (!xmlChar(cp)) return error.XmlMalformed;
    const normalized = if (std.mem.indexOfScalar(u8, bytes, '\r') != null) try normalize(allocator, bytes) else bytes;
    var p: Parser = .{ .a = allocator, .rest = normalized, .limits = limits };
    if (p.prefix("<?xml") and p.rest.len > 5 and space(p.rest[5])) try p.xmlDeclaration();
    while (p.rest.len != 0) {
        if (p.take("<!--")) {
            const end = std.mem.indexOf(u8, p.rest, "--") orelse return error.XmlMalformed;
            p.rest = p.rest[end..];
            if (!p.take("-->")) return error.XmlMalformed;
        } else if (p.take("<![CDATA[")) {
            if (p.depth == 0) return error.XmlMalformed;
            const end = std.mem.indexOf(u8, p.rest, "]]>") orelse return error.XmlMalformed;
            try p.appendText(p.rest[0..end]);
            p.rest = p.rest[end + 3 ..];
        } else if (p.take("<!DOCTYPE")) {
            try p.doctype();
        } else if (p.take("</")) {
            try p.endTag();
        } else if (p.prefix("<?") or p.prefix("<!")) {
            return error.XmlUnsupportedSyntax;
        } else if (p.take("<")) {
            try p.startTag();
        } else {
            const end = std.mem.indexOfScalar(u8, p.rest, '<') orelse p.rest.len;
            const raw = p.rest[0..end];
            p.rest = p.rest[end..];
            if (p.depth == 0) {
                for (raw) |c| if (!space(c)) return error.XmlMalformed;
                continue;
            }
            if (std.mem.indexOf(u8, raw, "]]>") != null) return error.XmlMalformed;
            try p.appendText(try decode(allocator, raw, false, p.hasStockCharacterEntities()));
        }
    }
    if (!p.root_seen or p.depth != 0) return error.XmlMalformed;
    return p.rows.toOwnedSlice(allocator);
}

fn space(c: u8) bool {
    return c == ' ' or c == '\r' or c == '\n' or c == '\t';
}

fn xmlChar(c: u21) bool {
    return c == 9 or c == 10 or c == 13 or (c >= 0x20 and c <= 0xd7ff) or
        (c >= 0xe000 and c <= 0xfffd) or (c >= 0x10000 and c <= 0x10ffff);
}

fn normalize(a: std.mem.Allocator, raw: []const u8) E![]const u8 {
    const out = try a.alloc(u8, raw.len);
    var n: usize = 0;
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        if (raw[i] == '\r') {
            out[n] = '\n';
            if (i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
        } else out[n] = raw[i];
        n += 1;
    }
    return out[0..n];
}

/// An entity never expands to more bytes than its spelling.
fn decode(a: std.mem.Allocator, raw: []const u8, attr: bool, stock_character_entities: bool) E![]const u8 {
    if (std.mem.indexOfScalar(u8, raw, '&') == null and
        (!attr or std.mem.indexOfAny(u8, raw, "\t\n") == null)) return raw;
    const out = try a.alloc(u8, raw.len);
    var n: usize = 0;
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        if (raw[i] != '&') {
            out[n] = if (attr and space(raw[i])) ' ' else raw[i];
            n += 1;
            continue;
        }
        const end = std.mem.indexOfScalarPos(u8, raw, i + 1, ';') orelse return error.XmlMalformed;
        const value = raw[i + 1 .. end];
        if (value.len == 0) return error.XmlMalformed;
        const cp: u21 = if (value[0] == '#') blk: {
            const hex = value.len > 1 and value[1] == 'x';
            const digits = value[if (hex) @as(usize, 2) else 1..];
            if (digits.len == 0) return error.XmlMalformed;
            for (digits) |c| {
                if (if (hex) !std.ascii.isHex(c) else !std.ascii.isDigit(c)) return error.XmlMalformed;
            }
            break :blk std.fmt.parseInt(u21, digits, if (hex) 16 else 10) catch return error.XmlMalformed;
        } else blk: {
            for ([_]struct { []const u8, u21 }{
                .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "apos", '\'' }, .{ "quot", '"' },
            }) |pair| if (std.mem.eql(u8, pair[0], value)) break :blk pair[1];
            // XHTML 1.0 Appendix A.2.1 and XHTML 1.1's Latin-1 module.
            // Admit only this verified scalar for the closed stock DTDs;
            // there is no external subset read or expansion of markup.
            if (stock_character_entities and std.mem.eql(u8, value, "nbsp")) break :blk 0x00a0;
            return error.XmlUnsupportedEntity;
        };
        if (!xmlChar(cp)) return error.XmlMalformed;
        n += std.unicode.utf8Encode(cp, out[n..]) catch return error.XmlMalformed;
        i = end;
    }
    return out[0..n];
}

const Parser = struct {
    a: std.mem.Allocator,
    rest: []const u8,
    limits: Limits,
    rows: std.ArrayList(Row) = .empty,
    stack: [256]u16 = undefined,
    depth: usize = 0,
    root_seen: bool = false,
    doctype_seen: bool = false,
    stock_doctype: bool = false,
    standalone: bool = false,
    mergeable: bool = false,
    text_buffer: std.ArrayList(u8) = .empty,

    fn hasStockCharacterEntities(p: *const Parser) bool {
        return p.stock_doctype and !p.standalone;
    }

    fn prefix(p: *const Parser, s: []const u8) bool {
        return std.mem.startsWith(u8, p.rest, s);
    }
    fn take(p: *Parser, s: []const u8) bool {
        if (!p.prefix(s)) return false;
        p.rest = p.rest[s.len..];
        return true;
    }
    fn ws(p: *Parser) bool {
        var n: usize = 0;
        while (n < p.rest.len and space(p.rest[n])) : (n += 1) {}
        p.rest = p.rest[n..];
        return n != 0;
    }
    fn parent(p: *const Parser) ?u16 {
        return if (p.depth == 0) null else p.stack[p.depth - 1];
    }
    fn name(p: *Parser) E![]const u8 {
        if (p.rest.len == 0) return error.XmlMalformed;
        if (!std.ascii.isLower(p.rest[0]) and p.rest[0] != '_') return error.XmlUnsupportedSyntax;
        var n: usize = 1;
        while (n < p.rest.len) : (n += 1) {
            const c = p.rest[n];
            if (c == ':' or std.ascii.isUpper(c) or c >= 128) return error.XmlUnsupportedSyntax;
            if (!std.ascii.isLower(c) and !std.ascii.isDigit(c) and c != '_' and c != '-' and c != '.') break;
        }
        const result = p.rest[0..n];
        p.rest = p.rest[n..];
        return result;
    }
    fn quoted(p: *Parser) E![]const u8 {
        if (p.rest.len == 0 or (p.rest[0] != '\'' and p.rest[0] != '"')) return error.XmlMalformed;
        const end = std.mem.indexOfScalarPos(u8, p.rest, 1, p.rest[0]) orelse return error.XmlMalformed;
        const value = p.rest[1..end];
        p.rest = p.rest[end + 1 ..];
        return value;
    }
    fn valueFor(p: *Parser, key: []const u8) E![]const u8 {
        if (!p.take(key)) return error.XmlMalformed;
        _ = p.ws();
        if (!p.take("=")) return error.XmlMalformed;
        _ = p.ws();
        return p.quoted();
    }
    fn xmlDeclaration(p: *Parser) E!void {
        p.rest = p.rest[5..];
        _ = p.ws();
        if (!std.mem.eql(u8, try p.valueFor("version"), "1.0")) return error.XmlUnsupportedSyntax;
        var separated = p.ws();
        if (separated and p.prefix("encoding")) {
            if (!std.ascii.eqlIgnoreCase(try p.valueFor("encoding"), "utf-8")) return error.XmlUnsupportedEncoding;
            separated = p.ws();
        }
        if (separated and p.prefix("standalone")) {
            const value = try p.valueFor("standalone");
            if (!std.mem.eql(u8, value, "yes") and !std.mem.eql(u8, value, "no")) return error.XmlMalformed;
            p.standalone = std.mem.eql(u8, value, "yes");
            _ = p.ws();
        }
        if (!p.take("?>")) return error.XmlMalformed;
    }
    fn doctype(p: *Parser) E!void {
        if (p.doctype_seen or p.root_seen or !p.ws()) return error.XmlUnsupportedDoctype;
        if (!std.mem.eql(u8, try p.name(), "html")) return error.XmlUnsupportedDoctype;
        const separated = p.ws();
        if (!p.take(">")) {
            if (!separated or !p.take("PUBLIC") or !p.ws()) return error.XmlUnsupportedDoctype;
            const public = try p.quoted();
            if (!p.ws()) return error.XmlUnsupportedDoctype;
            const system = try p.quoted();
            const known = [_]struct { []const u8, []const u8 }{
                .{ "-//W3C//DTD XHTML 1.0 Strict//EN", "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd" },
                .{ "-//W3C//DTD XHTML 1.0 Transitional//EN", "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd" },
                .{ "-//W3C//DTD XHTML 1.0 Frameset//EN", "http://www.w3.org/TR/xhtml1/DTD/xhtml1-frameset.dtd" },
                .{ "-//W3C//DTD XHTML 1.1//EN", "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd" },
            };
            for (known) |pair| {
                if (std.mem.eql(u8, pair[0], public) and std.mem.eql(u8, pair[1], system)) break;
            } else return error.XmlUnsupportedDoctype;
            _ = p.ws();
            if (!p.take(">")) return error.XmlUnsupportedDoctype;
            p.stock_doctype = true;
        }
        p.doctype_seen = true;
    }
    fn pushRow(p: *Parser, row: Row) E!u16 {
        if (p.rows.items.len == p.limits.nodes) return error.XmlInputLimit;
        const id: u16 = @intCast(p.rows.items.len);
        try p.rows.append(p.a, row);
        return id;
    }
    fn appendText(p: *Parser, value: []const u8) E!void {
        if (value.len == 0) return;
        if (p.mergeable) {
            // Only the immediately preceding text sibling can merge. Use a
            // separate buffer with amortized growth to bound tiny CDATA runs.
            const last = &p.rows.items[p.rows.items.len - 1];
            std.debug.assert(last.kind == .text and last.parent == p.parent());
            try p.text_buffer.appendSlice(p.a, value);
            last.value = p.text_buffer.items;
            return;
        }
        try p.text_buffer.appendSlice(p.a, value);
        _ = try p.pushRow(.{ .kind = .text, .parent = p.parent(), .value = p.text_buffer.items });
        p.mergeable = true;
    }
    fn finishText(p: *Parser) void {
        p.mergeable = false;
        p.text_buffer = .empty;
    }
    fn startTag(p: *Parser) E!void {
        p.finishText();
        const tag = try p.name();
        if (p.depth >= p.limits.depth) return error.XmlInputLimit;
        const is_root = p.depth == 0;
        if (is_root and (p.root_seen or !std.mem.eql(u8, tag, "html"))) return error.XmlMalformed;
        var attrs: std.ArrayList(Attribute) = .empty;
        var found_ns = false;
        var count: usize = 0;
        const empty = while (true) {
            const separated = p.ws();
            if (p.take("/>")) break true;
            if (p.take(">")) break false;
            if (!separated) return error.XmlMalformed;
            if (count == attrs_limit) return error.XmlInputLimit;
            count += 1;
            const key = try p.name();
            _ = p.ws();
            if (!p.take("=")) return error.XmlMalformed;
            _ = p.ws();
            const raw = try p.quoted();
            if (std.mem.indexOfScalar(u8, raw, '<') != null) return error.XmlMalformed;
            const v = try decode(p.a, raw, true, p.hasStockCharacterEntities());
            if (std.mem.eql(u8, key, "xmlns")) {
                if (found_ns or !is_root or !std.mem.eql(u8, v, ns)) return error.XmlUnsupportedNamespace;
                found_ns = true;
                // Preserve the visible namespace declaration for attribute
                // selectors; the host may choose to refuse them conservatively.
            }
            for (attrs.items) |prior| if (std.mem.eql(u8, key, prior.name)) return error.XmlMalformed;
            try attrs.append(p.a, .{ .name = key, .value = v });
        };
        if (is_root and !found_ns) return error.XmlUnsupportedNamespace;
        const id = try p.pushRow(.{ .kind = .element, .parent = p.parent(), .value = tag, .attrs = try attrs.toOwnedSlice(p.a) });
        if (is_root) p.root_seen = true;
        if (!empty) {
            p.stack[p.depth] = id;
            p.depth += 1;
        }
    }
    fn endTag(p: *Parser) E!void {
        p.finishText();
        const node = p.parent() orelse return error.XmlMalformed;
        const tag = try p.name();
        _ = p.ws();
        if (!p.take(">") or !std.mem.eql(u8, p.rows.items[node].value, tag)) return error.XmlMalformed;
        p.depth -= 1;
    }
};

test "XHTML XML declaration, comments, standard doctype, balanced tree and CDATA" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const source = "\xef\xbb\xbf<?xml version = '1.0' encoding='UTF-8' standalone='yes'?>\r\n" ++
        "<!--before--><!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Strict//EN' 'http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd'>" ++
        "<html xmlns='" ++ ns ++ "'><head><style><![CDATA[p{background:red}]]><!--ignored--><![CDATA[div{color:green}]]></style></head>" ++
        "<body><p class='a\tb&#x9;c' data-value='&quot;a&apos;'/>a\r\n&lt;&#128512;</body></html>";
    const rows = try parse(arena.allocator(), source, .{});
    try std.testing.expectEqual(@as(usize, 7), rows.len);
    try std.testing.expectEqualStrings("p{background:red}div{color:green}", rows[3].value);
    try std.testing.expectEqual(@as(?u16, 2), rows[3].parent);
    try std.testing.expectEqualStrings("a b\tc", rows[5].attrs[0].value);
    try std.testing.expectEqualStrings("\"a'", rows[5].attrs[1].value);
    try std.testing.expectEqualStrings("a\n<😀", rows[6].value);
}

test "XML tree does not infer HTML closes, namespaces, or missing elements" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.XmlMalformed, parse(a, "<html xmlns='" ++ ns ++ "'><p><p></p></html>", .{}));
    try std.testing.expectError(error.XmlUnsupportedNamespace, parse(a, "<html/>", .{}));
    try std.testing.expectError(error.XmlUnsupportedNamespace, parse(a, "<html xmlns='" ++ ns ++ "'><p xmlns=''/></html>", .{}));
    try std.testing.expectError(error.XmlUnsupportedSyntax, parse(a, "<html xmlns='" ++ ns ++ "'><svg:p/></html>", .{}));
    try std.testing.expectError(error.XmlMalformed, parse(a, "<html xmlns='" ++ ns ++ "'/><html xmlns='" ++ ns ++ "'/>", .{}));
    try std.testing.expectError(error.XmlMalformed, parse(a, "<html xmlns='" ++ ns ++ "'><p a='1' a='2'/></html>", .{}));
    try std.testing.expectError(error.XmlUnsupportedSyntax, parse(a, "<html xmlns='" ++ ns ++ "'><DIV/></html>", .{}));
}

test "XHTML excludes unsupported markup and entity mechanisms, and rejects invalid scalars" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.XmlUnsupportedDoctype, parse(a, "<!DOCTYPE html SYSTEM 'unknown'><html xmlns='" ++ ns ++ "'/>", .{}));
    try std.testing.expectError(error.XmlUnsupportedDoctype, parse(a, "<!DOCTYPE html [ ]><html xmlns='" ++ ns ++ "'/>", .{}));
    try std.testing.expectError(error.XmlUnsupportedEntity, parse(a, "<html xmlns='" ++ ns ++ "'>&nbsp;</html>", .{}));
    try std.testing.expectError(error.XmlMalformed, parse(a, "<html xmlns='" ++ ns ++ "'>&#xD800;</html>", .{}));
    try std.testing.expectError(error.XmlMalformed, parse(a, "<html xmlns='" ++ ns ++ "'>&#0;</html>", .{}));
    try std.testing.expectError(error.XmlMalformed, parse(a, "<html xmlns='" ++ ns ++ "'><!--bad--x--></html>", .{}));
    try std.testing.expectError(error.XmlUnsupportedEncoding, parse(a, "<?xml version='1.0' encoding='ISO-8859-1'?><html xmlns='" ++ ns ++ "'/>", .{}));
}

test "bounded XHTML tree preserves whitespace nodes but not empty CDATA or comments" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const raw = "<html xmlns='" ++ ns ++ "'><p><!--not content--><![CDATA[]]></p><p> </p></html>";
    const rows = try parse(a, raw, .{});
    try std.testing.expectEqual(@as(usize, 4), rows.len);
    try std.testing.expectEqualStrings(" ", rows[3].value);
    try std.testing.expectEqual(@as(?u16, 2), rows[3].parent);
    try std.testing.expectError(error.XmlInputLimit, parse(a, raw, .{ .nodes = 3 }));
    try std.testing.expectError(error.XmlInputLimit, parse(a, raw, .{ .depth = 1 }));
    try std.testing.expectError(error.XmlInputLimit, parse(a, raw, .{ .bytes = raw.len - 1 }));
}

test "stock XHTML external subset identifies a built-in nonbreaking-space scalar only" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const stock = "<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Strict//EN' 'http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd'>";
    const rows = try parse(a, stock ++ "<html xmlns='" ++ ns ++ "' title='x&nbsp;y'>x&nbsp;y<![CDATA[&nbsp;]]></html>", .{});
    try std.testing.expectEqualStrings("x\xc2\xa0y", rows[0].attrs[1].value);
    try std.testing.expectEqualStrings("x\xc2\xa0y&nbsp;", rows[1].value);
    try std.testing.expectError(error.XmlUnsupportedEntity, parse(a, stock ++ "<html xmlns='" ++ ns ++ "'>&NBSP;</html>", .{}));
    try std.testing.expectError(error.XmlUnsupportedEntity, parse(a, stock ++ "<html xmlns='" ++ ns ++ "'>&unverified;</html>", .{}));
    try std.testing.expectError(error.XmlUnsupportedEntity, parse(a, "<?xml version='1.0' standalone='yes'?>" ++ stock ++ "<html xmlns='" ++ ns ++ "'>&nbsp;</html>", .{}));
    try std.testing.expectError(error.XmlUnsupportedDoctype, parse(a, "<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Strict//EN' 'other'><html xmlns='" ++ ns ++ "'>&nbsp;</html>", .{}));
}

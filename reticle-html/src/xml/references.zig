//! What `&...;` stands for, in content and in attribute values. An entity can use others, so its text
//! counts each time that it is read: the depth and the growth of the document are bounded.

const std = @import("std");
const chars = @import("chars.zig");
const html_entities = @import("../entities.zig");
const parser_mod = @import("parser.zig");

const Error = parser_mod.Error;
const Parser = parser_mod.Parser;

/// Even an empty entity costs this many bytes of growth.
pub const fixed_cost = 20;
const max_entity_depth = 40;

pub const Entity = struct {
    /// Null for one that is in another file, which is never read.
    text: ?[]const u8,
    is_unparsed: bool = false,
    /// While it is read, as then it may not be used.
    is_open: bool = false,
};

/// The reference at the start of what is left of a text, and what it means.
const Meaning = union(enum) {
    text: []const u8,
    entity: *Entity,
    /// It may be declared where nobody has looked.
    unknown,
};

/// Reads the reference in `text` at `pos.*`. `buffer` holds a character.
fn read(self: *Parser, text: []const u8, pos: *usize, buffer: *[8]u8) Error!struct { Meaning, []const u8 } {
    const rest = text[pos.* + 1 ..];
    // Failures inside of a value show the place after it.
    const shown = if (text.ptr == self.text.ptr) &self.pos else null;
    if (std.mem.startsWith(u8, rest, "#")) {
        const is_hex = std.mem.startsWith(u8, rest, "#x");
        const digits = rest[if (is_hex) 2 else 1..];
        var len: usize = 0;
        var code: u32 = 0;
        while (len < digits.len) : (len += 1) {
            const digit = std.fmt.charToDigit(digits[len], if (is_hex) 16 else 10) catch break;
            // Larger than any character, and it stays that.
            code = @min(code *| @as(u32, if (is_hex) 16 else 10) +| digit, 0x11_0000);
        }
        if (len == 0) return self.stop("xmlParseCharRef: invalid {s} value", .{if (is_hex) "hexadecimal" else "decimal"});
        if (len == digits.len or digits[len] != ';') return self.stop("xmlParseCharRef: expecting ';'", .{});
        pos.* += 1 + (if (is_hex) @as(usize, 2) else 1) + len + 1;
        if (shown) |place| place.* = pos.*;
        if (code >= 0x11_0000 or !chars.isChar(@intCast(code))) return self.stop("xmlParseCharRef: invalid xmlChar value {d}", .{code});
        const size = std.unicode.utf8Encode(@intCast(code), buffer) catch return self.stop("xmlParseCharRef: invalid xmlChar value {d}", .{code});
        return .{ .{ .text = buffer[0..size] }, "" };
    }
    const len = chars.nameLength(rest);
    if (len == 0) {
        if (shown) |place| place.* = pos.* + 1;
        return self.stop("xmlParseEntityRef: no name", .{});
    }
    const name = rest[0..len];
    pos.* += 1 + len;
    if (shown) |place| place.* = pos.*;
    if (len == rest.len or rest[len] != ';') return self.stop("EntityRef: expecting ';'", .{});
    pos.* += 1;
    if (shown) |place| place.* = pos.*;
    const own = [_]struct { []const u8, []const u8 }{ .{ "lt", "<" }, .{ "gt", ">" }, .{ "amp", "&" }, .{ "quot", "\"" }, .{ "apos", "'" } };
    for (own) |known| if (std.mem.eql(u8, known[0], name)) return .{ .{ .text = known[1] }, name };
    if (self.declarations.entities.getPtr(name)) |entity| return .{ .{ .entity = entity }, name };
    if (self.declarations.has_html_names) if (htmlEntity(name, buffer)) |text_of| return .{ .{ .text = text_of }, name };
    if (self.declarations.isComplete()) return self.stop("Entity '{s}' not defined", .{name});
    return .{ .unknown, name };
}

fn htmlEntity(name: []const u8, buffer: *[8]u8) ?[]const u8 {
    const codes: [2]u21 = if (html_entities.lookupNamed(name)) |one| .{ one, 0 } else html_entities.lookupNamedMulti(name) orelse return null;
    var len: usize = 0;
    for (codes) |code| if (code != 0) {
        len += std.unicode.utf8Encode(code, buffer[len..]) catch return null;
    };
    return buffer[0..len];
}

fn enter(self: *Parser, entity: *Entity, text: []const u8) Error!void {
    if (entity.is_open or self.entity_depth >= max_entity_depth) return self.stop("Detected an entity reference loop", .{});
    try self.grow(fixed_cost + text.len);
    entity.is_open = true;
    self.entity_depth += 1;
}

fn leave(self: *Parser, entity: *Entity) void {
    entity.is_open = false;
    self.entity_depth -= 1;
}

/// The reference where the parser is. The text of an entity is read as if it stood there.
pub fn inContent(self: *Parser) Error!void {
    var buffer: [8]u8 = undefined;
    var pos = self.pos;
    const meaning, const name = try read(self, self.text, &pos, &buffer);
    self.pos = pos;
    const entity = switch (meaning) {
        .text => |text| return self.pending.appendSlice(self.arena, text),
        .unknown => return,
        .entity => |found| found,
    };
    if (entity.is_unparsed) return self.stop("Entity reference to unparsed entity {s}", .{name});
    const text = entity.text orelse return;
    try enter(self, entity, text);
    const outer = .{ self.text, self.pos, self.outer };
    self.outer = self.outer orelse self.pos;
    self.text = text;
    self.pos = 0;
    const base = self.open.items.len;
    try self.content(base);
    if (self.open.items.len > base) return self.stopAtEnd();
    self.text, self.pos, self.outer = outer;
    leave(self, entity);
}

/// The value that `raw` between the quotation marks stands for.
pub fn attributeValue(self: *Parser, raw: []const u8, is_plain: bool) Error![]const u8 {
    if (is_plain and std.mem.indexOfAny(u8, raw, "&<\t\n") == null) return raw;
    var out: std.ArrayList(u8) = .empty;
    try appendValue(self, &out, raw, null);
    if (is_plain) return out.items;
    // Of any other type than CDATA.
    var words = std.mem.tokenizeScalar(u8, out.items, ' ');
    var len: usize = 0;
    while (words.next()) |word| {
        if (len > 0) {
            out.items[len] = ' ';
            len += 1;
        }
        std.mem.copyForwards(u8, out.items[len..], word);
        len += word.len;
    }
    return out.items[0..len];
}

fn appendValue(self: *Parser, out: *std.ArrayList(u8), text: []const u8, inside: ?[]const u8) Error!void {
    var pos: usize = 0;
    while (pos < text.len) switch (text[pos]) {
        '\t', '\n', '\r' => {
            try out.append(self.arena, ' ');
            pos += 1;
        },
        '<' => {
            if (inside) |name| return self.stop("'<' in entity '{s}' is not allowed in attributes values", .{name});
            // The value was read already, up to the quotation mark.
            self.pos -= text.len - pos + 1;
            return self.stop("Unescaped '<' not allowed in attributes values", .{});
        },
        '&' => {
            var buffer: [8]u8 = undefined;
            const meaning, const name = try read(self, text, &pos, &buffer);
            const entity = switch (meaning) {
                .text => |found| {
                    try out.appendSlice(self.arena, found);
                    continue;
                },
                .unknown => continue,
                .entity => |found| found,
            };
            if (entity.is_unparsed) return self.stop("Entity reference to unparsed entity {s}", .{name});
            const inner = entity.text orelse return self.stop("Attribute references external entity '{s}'", .{name});
            try enter(self, entity, inner);
            try appendValue(self, out, inner, name);
            leave(self, entity);
        },
        else => {
            const end = std.mem.indexOfAnyPos(u8, text, pos, "&<\t\n\r") orelse text.len;
            try out.appendSlice(self.arena, text[pos..end]);
            pos = end;
        },
    };
}

/// The text of an entity from its declaration, where only references to characters are read.
pub fn entityValue(self: *Parser, raw: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var pos: usize = 0;
    while (std.mem.indexOfAnyPos(u8, raw, pos, "&%")) |at| {
        try out.appendSlice(self.arena, raw[pos..at]);
        pos = at;
        if (raw[at] == '%') return self.stop("PEReferences forbidden in internal subset", .{});
        if (std.mem.startsWith(u8, raw[at..], "&#")) {
            var buffer: [8]u8 = undefined;
            const meaning, _ = try read(self, raw, &pos, &buffer);
            try out.appendSlice(self.arena, meaning.text);
            continue;
        }
        const len = chars.nameLength(raw[at + 1 ..]);
        if (len == 0 or at + 1 + len == raw.len or raw[at + 1 + len] != ';') return self.stop("EntityValue: '&' forbidden except for entities references", .{});
        try out.appendSlice(self.arena, raw[at..][0 .. len + 2]);
        pos = at + len + 2;
    }
    try out.appendSlice(self.arena, raw[pos..]);
    return out.items;
}

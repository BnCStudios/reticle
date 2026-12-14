//! Distinct raw opening-tag and recovered, already-decoded attribute paths.
//! The raw name must refer into the original source. Callers supply scratch,
//! and can grant one scoped character-reference capability where proven.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");

pub const CharacterReference = struct { consumed: usize, utf8_len: u4 };

pub const CharacterReferenceResolver = *const fn ([]const u8, bool, *[8]u8) ?CharacterReference;

pub const Attrs = struct {
    id: ?[]const u8 = null,
    classes: ?[]const u8 = null,
    style: ?[]const u8 = null,
    media: ?[]const u8 = null,
    kind: ?[]const u8 = null,
    type_value_exact: bool = true,
    rel: ?[]const u8 = null,
    href: ?[]const u8 = null,
    duplicate_href: bool = false,
    duplicate_heading_metadata: bool = false,
    title: ?[]const u8 = null,
    integrity: ?[]const u8 = null,
    crossorigin: ?[]const u8 = null,
    referrerpolicy: ?[]const u8 = null,
    hidden: bool = false,
    disabled: bool = false,
};

/// Positive evidence that this exact initial HTML link contributes no sheet.
/// Callers own the authored head scope and independent resource admission.
/// Do not interpret a response error, an empty href, or arbitrary type syntax
/// as proof that an otherwise required stylesheet may be omitted.
pub fn recoveredInactiveStylesheet(rel: ?[]const u8, href: ?[]const u8, disabled: bool, kind: ?[]const u8) bool {
    if (!dom.eq(dom.trim(rel orelse return false), "stylesheet")) return false;
    if (href == null or disabled) return true;
    const hint = dom.trim(kind orelse return false);
    return dom.eq(hint, "text/plain") or dom.eq(hint, "application/json");
}

pub const Opening = struct { attrs: Attrs, after: usize };

pub fn whitespace(c: u8) bool {
    return switch (c) {
        ' ', '\n', '\r', '\x0c', '\t' => true,
        else => false,
    };
}

pub const AttributeBuffer = struct {
    storage: []cascade.Attribute,
    used: usize = 0,
    decoded: []u8,
    decoded_used: usize = 0,
    html_character_reference: ?CharacterReferenceResolver = null,
    authenticated_class_reference: ?CharacterReferenceResolver = null,
    authenticated_type_reference: ?CharacterReferenceResolver = null,
    stock_unquoted_anchor_href: bool = false,
    raw_name_inventory: bool = false,

    fn append(self: *AttributeBuffer, start: usize, key: []const u8, value: []const u8) !void {
        for (self.storage[start..self.used]) |attribute| {
            if (dom.eq(attribute.name, key)) return;
        }
        if (self.used == self.storage.len) return error.AttributeLimit;
        self.storage[self.used] = .{ .name = key, .value = value };
        self.used += 1;
    }

    pub fn decode(self: *AttributeBuffer, raw: []const u8, class_value: bool) ![]const u8 {
        if (self.html_character_reference orelse (if (class_value) self.authenticated_class_reference else null)) |resolve| {
            return self.decodeResolved(raw, resolve);
        }
        if (std.mem.indexOfScalar(u8, raw, '&') == null) return raw;
        const start = self.decoded_used;
        var i: usize = 0;
        while (i < raw.len) {
            if (self.decoded_used == self.decoded.len) return error.AttributeLimit;
            if (raw[i] == '&') {
                if (asciiEntity(raw[i..]) catch null) |entity| {
                    self.decoded[self.decoded_used] = entity.byte;
                    self.decoded_used += 1;
                    i += entity.consumed;
                    continue;
                }
            }
            self.decoded[self.decoded_used] = raw[i];
            self.decoded_used += 1;
            i += 1;
        }
        return self.decoded[start..self.decoded_used];
    }

    fn decodeResolved(self: *AttributeBuffer, raw: []const u8, resolve: CharacterReferenceResolver) ![]const u8 {
        if (std.mem.indexOfAny(u8, raw, "&\r") == null) return raw;
        const start = self.decoded_used;
        var i: usize = 0;
        while (i < raw.len) {
            if (raw[i] == '&') {
                var utf8: [8]u8 = undefined;
                if (resolve(raw[i..], true, &utf8)) |ref| {
                    try self.appendDecoded(utf8[0..ref.utf8_len]);
                    i += ref.consumed;
                    continue;
                }
            }
            if (raw[i] == '\r') {
                if (i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
                try self.appendDecoded("\n");
            } else try self.appendDecoded(raw[i..][0..1]);
            i += 1;
        }
        return self.decoded[start..self.decoded_used];
    }

    fn appendDecoded(self: *AttributeBuffer, bytes: []const u8) !void {
        if (bytes.len > self.decoded.len - self.decoded_used) return error.AttributeLimit;
        @memcpy(self.decoded[self.decoded_used..][0..bytes.len], bytes);
        self.decoded_used += bytes.len;
    }
};

pub fn opening(source: []const u8, name: []const u8, sink: ?*AttributeBuffer) !Opening {
    // DOM element name slices borrow directly from the original document.
    var i = @intFromPtr(name.ptr) - @intFromPtr(source.ptr) + name.len;
    var attrs: Attrs = .{};
    var saw_target = false;
    const attr_start = if (sink) |buffer| buffer.used else 0;
    while (i < source.len) {
        if (whitespace(source[i]) or (source[i] == '/' and i + 1 < source.len and source[i + 1] == '>')) {
            i += 1;
            continue;
        }
        if (source[i] == '>') return .{ .attrs = attrs, .after = i + 1 };
        const start = i;
        while (i < source.len and !whitespace(source[i]) and std.mem.indexOfScalar(u8, "='\"<>/", source[i]) == null) : (i += 1) {}
        if (i == start) return error.UnsupportedAttributeSyntax;
        const key = source[start..i];
        while (i < source.len and whitespace(source[i])) : (i += 1) {}
        var value: []const u8 = "";
        if (i < source.len and source[i] == '=') {
            i += 1;
            while (i < source.len and whitespace(source[i])) : (i += 1) {}
            if (i == source.len or source[i] == '>') return error.UnsupportedAttributeSyntax;
            const quote = source[i];
            if (quote == '"' or quote == '\'') {
                i += 1;
                const end = std.mem.indexOfScalarPos(u8, source, i, quote) orelse return error.UnsupportedAttributeSyntax;
                value = source[i..end];
                i = end + 1;
                if (i < source.len and !whitespace(source[i]) and source[i] != '>' and source[i] != '/') return error.UnsupportedAttributeSyntax;
            } else {
                const begin = i;
                const allow_url_equals = if (sink) |buffer| buffer.stock_unquoted_anchor_href and dom.eq(name, "a") and dom.eq(key, "href") else false;
                while (i < source.len and !whitespace(source[i]) and source[i] != '>') : (i += 1) {
                    // HTML records a parse error for '=' here but keeps it
                    // as part of the unquoted attribute value. Preserve it
                    // only for passive anchor URLs in the bounded capture.
                    if (source[i] == '=' and allow_url_equals) continue;
                    if (std.mem.indexOfScalar(u8, "='\"`<", source[i]) != null) return error.UnsupportedAttributeSyntax;
                }
                value = source[begin..i];
            }
        }
        const first_type = attrs.kind == null and dom.eq(key, "type");
        if (first_type and std.mem.indexOfAny(u8, value, "&\r\x00") != null) attrs.type_value_exact = false;
        if (sink) |buffer| {
            if (!buffer.raw_name_inventory) {
                const type_ref = if (first_type) buffer.html_character_reference orelse buffer.authenticated_type_reference else null;
                if (type_ref) |resolve| {
                    attrs.type_value_exact = std.mem.indexOfScalar(u8, value, 0) == null;
                    value = try buffer.decodeResolved(value, resolve);
                } else value = try buffer.decode(value, dom.eq(key, "class"));
            }
            try buffer.append(attr_start, key, value);
        }
        if (dom.eq(key, "hidden")) attrs.hidden = true;
        if (dom.eq(key, "disabled")) attrs.disabled = true;
        if (dom.eq(key, "href") and attrs.href != null) attrs.duplicate_href = true;
        if (dom.eq(key, "rel") and attrs.rel != null) attrs.duplicate_heading_metadata = true;
        if (dom.eq(key, "target")) {
            attrs.duplicate_heading_metadata = attrs.duplicate_heading_metadata or saw_target;
            saw_target = true;
        }
        const slots = .{
            .{ "id", &attrs.id },                   .{ "class", &attrs.classes },                 .{ "style", &attrs.style },
            .{ "media", &attrs.media },             .{ "type", &attrs.kind },                     .{ "rel", &attrs.rel },
            .{ "href", &attrs.href },               .{ "title", &attrs.title },                   .{ "integrity", &attrs.integrity },
            .{ "crossorigin", &attrs.crossorigin }, .{ "referrerpolicy", &attrs.referrerpolicy },
        };
        inline for (slots) |slot| {
            if (dom.eq(key, slot[0]) and slot[1].* == null) slot[1].* = value;
        }
    }
    return error.UnsupportedAttributeSyntax;
}

/// Read-only attributes from the same tree revision as the nodes. These are
/// already decoded by HTML parsing and must not be interpreted as source.
pub const TreeAttrs = struct {
    attributes: []const cascade.Attribute = &.{},
    hidden_override: ?bool = null,
};

pub fn parsedAttrs(item: TreeAttrs, buffer: *AttributeBuffer) !Attrs {
    const start = buffer.used;
    var out: Attrs = .{};
    var saw_target = false;
    for (item.attributes) |attr| {
        if (item.hidden_override == false and dom.eq(attr.name, "hidden")) continue;
        try buffer.append(start, attr.name, attr.value);
        if (dom.eq(attr.name, "hidden")) out.hidden = true;
        if (dom.eq(attr.name, "disabled")) out.disabled = true;
        if (dom.eq(attr.name, "href") and out.href != null) out.duplicate_href = true;
        if (dom.eq(attr.name, "rel") and out.rel != null) out.duplicate_heading_metadata = true;
        if (dom.eq(attr.name, "target")) {
            out.duplicate_heading_metadata = out.duplicate_heading_metadata or saw_target;
            saw_target = true;
        }
        const fields = .{
            .{ "id", &out.id },                   .{ "class", &out.classes },                 .{ "style", &out.style },
            .{ "media", &out.media },             .{ "type", &out.kind },                     .{ "rel", &out.rel },
            .{ "href", &out.href },               .{ "title", &out.title },                   .{ "integrity", &out.integrity },
            .{ "crossorigin", &out.crossorigin }, .{ "referrerpolicy", &out.referrerpolicy },
        };
        inline for (fields) |slot| if (dom.eq(attr.name, slot[0]) and slot[1].* == null) {
            slot[1].* = attr.value;
        };
    }
    if (item.hidden_override == true) {
        out.hidden = true;
        try buffer.append(start, "hidden", "");
    }
    return out;
}

pub fn asciiEntity(source: []const u8) !?struct { byte: u8, consumed: usize } {
    if (source.len < 2 or !(std.ascii.isAlphabetic(source[1]) or source[1] == '#')) return null;
    var end: usize = 2;
    while (end < source.len and std.ascii.isAlphanumeric(source[end])) : (end += 1) {}
    if (end == source.len or source[end] != ';') return error.UnsupportedTextEntity;
    const token = source[1..end];
    const byte: u8 = if (token[0] == '#') blk: {
        const hex = token.len > 1 and (token[1] == 'x' or token[1] == 'X');
        const digits = token[(if (hex) @as(usize, 2) else 1)..];
        if (digits.len == 0) return error.UnsupportedTextEntity;
        const value = std.fmt.parseInt(u8, digits, if (hex) 16 else 10) catch return error.UnsupportedTextEntity;
        if (!whitespace(value) and (value < 0x20 or value >= 0x7f)) return error.UnsupportedTextEntity;
        break :blk value;
    } else found: {
        for ([_]struct { []const u8, u8 }{ .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "apos", '\'' }, .{ "quot", '"' } }) |entry| {
            if (std.mem.eql(u8, token, entry[0])) break :found entry[1];
        }
        return error.UnsupportedTextEntity;
    };
    return .{ .byte = byte, .consumed = end + 1 };
}

test "passive capture preserves the unquoted anchor query separator without broadening general syntax" {
    const html = "<a href=https://example.test/path?form=example></a>";
    var storage: [4]cascade.Attribute = undefined;
    var decoded: [128]u8 = undefined;
    var buffer: AttributeBuffer = .{ .storage = &storage, .decoded = &decoded };
    try std.testing.expectError(error.UnsupportedAttributeSyntax, opening(html, html[1..2], &buffer));
    buffer.stock_unquoted_anchor_href = true;
    const parsed = try opening(html, html[1..2], &buffer);
    try std.testing.expectEqualStrings("https://example.test/path?form=example", parsed.attrs.href.?);
    const other = "<link href=/theme.css?variant=light>";
    try std.testing.expectError(error.UnsupportedAttributeSyntax, opening(other, other[1..5], &buffer));
}

test "recovered attributes retain literal bytes and hidden provenance" {
    var storage: [4]cascade.Attribute = undefined;
    var decoded: [48]u8 = undefined;
    var scratch: AttributeBuffer = .{ .storage = &storage, .decoded = &decoded };
    const attrs: []const cascade.Attribute = &.{
        .{ .name = "CLASS", .value = "a&amp;b" },
        .{ .name = "class", .value = "ignored" },
        .{ .name = "hidden", .value = "" },
    };
    const recovered = try parsedAttrs(.{ .attributes = attrs, .hidden_override = false }, &scratch);
    try std.testing.expect(!recovered.hidden);
    try std.testing.expectEqualStrings("a&amp;b", recovered.classes.?);
    try std.testing.expectEqual(@as(usize, 1), scratch.used);
    try std.testing.expectEqual(@as(usize, 0), scratch.decoded_used);
    scratch.used = 0;
    const html = "<div CLASS=a&amp;b class=ignored hidden>";
    const raw = try opening(html, html[1..4], &scratch);
    try std.testing.expect(raw.attrs.hidden);
    try std.testing.expectEqualStrings("a&b", raw.attrs.classes.?);
    try std.testing.expectEqual(@as(usize, 2), scratch.used);
}

test "recovered sheet inactivity is authored evidence, not a transport failure" {
    try std.testing.expect(recoveredInactiveStylesheet("stylesheet", null, false, null));
    try std.testing.expect(recoveredInactiveStylesheet(" StyleSheet ", "/known.css", true, null));
    try std.testing.expect(recoveredInactiveStylesheet("stylesheet", "/known.css", false, " text/plain "));
    try std.testing.expect(recoveredInactiveStylesheet("stylesheet", "/known.css", false, "APPLICATION/JSON"));
    try std.testing.expect(!recoveredInactiveStylesheet("stylesheet", "", false, null));
    try std.testing.expect(!recoveredInactiveStylesheet("stylesheet", "/known.css", false, ""));
    try std.testing.expect(!recoveredInactiveStylesheet("stylesheet", "/known.css", false, "text/css"));
    try std.testing.expect(!recoveredInactiveStylesheet("stylesheet", "/known.css", false, "text/css; charset=utf-8"));
    try std.testing.expect(!recoveredInactiveStylesheet("stylesheet preload", null, true, "text/plain"));
    try std.testing.expect(!recoveredInactiveStylesheet(null, null, true, "text/plain"));
}

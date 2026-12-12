//! Byte-stage HTML encoding hints, separate from final tree construction.
const std = @import("std");
const token = @import("tokenizer.zig");
const refs = @import("text_refs.zig");
const Encoding = @import("byte_index.zig").Encoding;
const Resolver = *const fn ([]const u8) ?Encoding;
pub const unconditional_bytes = 1024;

pub fn portable(bytes: []const u8, resolve: Resolver) ?Encoding {
    // A bounded, speculative HTML scan. Do not mistake text resembling
    // markup in a text element for an encoding declaration. This doesn't
    // model tree-time encoding restart, namespace scope or fetches.
    // Preserve the existing policy for raw declaration attribute values.
    var scan: token.Tokenizer = .{ .source = bytes };
    while (scan.next()) |item| {
        if (item.kind != .start_tag) continue;
        const name = item.value;
        if (token.htmlTextMode(name, false)) |mode| scan.enterText(mode, name);
        if (token.eq(name, "meta")) {
            if (portableLabel(item.attributes, resolve)) |encoding| return switch (encoding) {
                .@"utf-16le", .@"utf-16be" => .@"utf-8",
                .@"x-user-defined" => .@"windows-1252",
                else => encoding,
            };
        }
    }
    return null;
}

const RawAttr = struct { name: []const u8, value: []const u8 };
fn rawAttr(raw: []const u8, i: *usize) ?RawAttr {
    while (i.* < raw.len and (token.whitespace(raw[i.*]) or raw[i.*] == '/')) i.* += 1;
    if (i.* == raw.len) return null;
    const start = i.*;
    i.* += 1;
    while (i.* < raw.len and !token.whitespace(raw[i.*]) and raw[i.*] != '/' and raw[i.*] != '=') i.* += 1;
    const attr = raw[start..i.*];
    while (i.* < raw.len and token.whitespace(raw[i.*])) i.* += 1;
    if (i.* == raw.len or raw[i.*] != '=') return .{ .name = attr, .value = "" };
    i.* += 1;
    while (i.* < raw.len and token.whitespace(raw[i.*])) i.* += 1;
    if (i.* == raw.len) return .{ .name = attr, .value = "" };
    const quo = raw[i.*];
    if (quo == '\'' or quo == '"') {
        i.* += 1;
        const begin = i.*;
        while (i.* < raw.len and raw[i.*] != quo) i.* += 1;
        const val = raw[begin..i.*];
        if (i.* < raw.len) i.* += 1;
        return .{ .name = attr, .value = val };
    }
    const begin = i.*;
    while (i.* < raw.len and !token.whitespace(raw[i.*])) i.* += 1;
    return .{ .name = attr, .value = raw[begin..i.*] };
}
fn portableLabel(raw: []const u8, resolve: Resolver) ?Encoding {
    var source: ?[]const u8 = null;
    var content: ?[]const u8 = null;
    var pragma: ?bool = null;
    var i: usize = 0;
    while (rawAttr(raw, &i)) |v| {
        if (source == null and token.eq(v.name, "charset")) source = v.value;
        if (content == null and token.eq(v.name, "content")) content = v.value;
        if (pragma == null and token.eq(v.name, "http-equiv")) pragma = token.eq(v.value, "content-type");
    }
    const enc = if (source) |label|
        resolve(label)
    else if ((pragma orelse false) and content != null)
        if (contentLabel(content.?)) |label| resolve(label) else null
    else
        null;
    return if (enc != null and enc.? != .replacement) enc else null;
}

fn contentLabel(s: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (s.len - i >= "charset".len) : (i += 1) {
        if (!token.eq(s[i..][0.."charset".len], "charset")) continue;
        var end = i + "charset".len;
        while (end < s.len and token.whitespace(s[end])) end += 1;
        if (end == s.len or s[end] != '=') continue;
        end += 1;
        while (end < s.len and token.whitespace(s[end])) end += 1;
        if (end == s.len) return null;
        if (s[end] == '"' or s[end] == '\'') {
            const q = s[end];
            end += 1;
            const terminator = std.mem.indexOfScalarPos(u8, s, end, q) orelse return null;
            return s[end..terminator];
        }
        const start = end;
        while (end < s.len and !token.whitespace(s[end]) and s[end] != ';') end += 1;
        return s[start..end];
    }
    return null;
}

/// Top-level response compatibility only. The caller has already enforced
/// the HTTP Content-Type and raw response-byte limit. Author script, links,
/// and the DOM are not executed or exposed by this byte prescan.
pub fn chromiumTopLevel(bytes: []const u8, resolve: Resolver) !?Encoding {
    var scan: token.Tokenizer = .{ .source = bytes };
    var head_open = true;
    while (scan.next()) |item| {
        switch (item.kind) {
            .start_tag, .end_tag => {
                const start = item.kind == .start_tag;
                if (start) {
                    if (token.eq(item.value, "meta")) {
                        if (try browserLabel(item.attributes, resolve)) |encoding| return switch (encoding) {
                            .@"utf-16le", .@"utf-16be" => .@"utf-8",
                            .@"x-user-defined" => .@"windows-1252",
                            else => encoding,
                        };
                    }
                    if (token.htmlTextMode(item.value, true)) |mode| scan.enterText(mode, item.value);
                }
                if (head_open and !headBoundaryExempt(item.value, start)) head_open = false;
            },
            else => {},
        }
        // While the speculative head is still open, this is a minimum, not
        // a truncation of an already started, complete tag.
        if (!head_open and scan.pos >= unconditional_bytes) break;
    }
    return null;
}

fn headBoundaryExempt(name: []const u8, start: bool) bool {
    if (start and (token.eq(name, "html") or token.eq(name, "head"))) return true;
    for ([_][]const u8{ "base", "link", "meta", "noscript", "object", "script", "style", "title" }) |present| {
        if (token.eq(name, present)) return true;
    }
    return false;
}

fn browserLabel(raw: []const u8, resolve: Resolver) !?Encoding {
    var source: ?[]const u8 = null;
    var content: ?[]const u8 = null;
    var pragma: ?[]const u8 = null;
    var i: usize = 0;
    while (rawAttr(raw, &i)) |attr| {
        if (source == null and token.eq(attr.name, "charset")) source = attr.value;
        if (content == null and token.eq(attr.name, "content")) content = attr.value;
        if (pragma == null and token.eq(attr.name, "http-equiv")) pragma = attr.value;
    }
    // Scratch is restricted to potential encoding-bearing attributes;
    // ordinary attribute text is borrowed. Don't truncate decoded values.
    var decoded: [2048]u8 = undefined;
    const encoding = if (source) |label|
        resolve(try decodedAttribute(label, &decoded))
    else fallback: {
        const h = pragma orelse return null;
        const c = content orelse return null;
        if (!token.eq(try decodedAttribute(h, &decoded), "content-type")) return null;
        const label = contentLabel(try decodedAttribute(c, &decoded)) orelse return null;
        break :fallback resolve(label);
    };
    return if (encoding == .replacement) null else encoding;
}

/// Attribute-context character references and raw CRLF/NUL normalization;
/// the decoded value is data only and never re-tokenized as markup.
fn decodedAttribute(input: []const u8, dest: []u8) ![]const u8 {
    if (std.mem.indexOfAny(u8, input, "&\r\x00") == null) return input;
    var cursor: usize = 0;
    var used: usize = 0;
    while (cursor < input.len) {
        var scratch: [8]u8 = undefined;
        const first = input[cursor];
        if (first == '&') {
            if (refs.consumeReference(input[cursor..], .attribute, &scratch)) |ref| {
                if (ref.utf8_len > dest.len - used) return error.MetaAttributeDecodeLimit;
                @memcpy(dest[used..][0..ref.utf8_len], scratch[0..ref.utf8_len]);
                used += ref.utf8_len;
                cursor += ref.consumed;
                continue;
            }
        }
        if (first == 0) {
            if (dest.len - used < 3) return error.MetaAttributeDecodeLimit;
            @memcpy(dest[used..][0..3], "\xef\xbf\xbd");
            used += 3;
        } else {
            if (used == dest.len) return error.MetaAttributeDecodeLimit;
            dest[used] = if (first == '\r') '\n' else first;
            used += 1;
        }
        cursor += 1;
        if (first == '\r' and cursor < input.len and input[cursor] == '\n') cursor += 1;
    }
    return dest[0..used];
}

const std = @import("std");
const index = @import("byte_index.zig");
const token = @import("tokenizer.zig");
const multibyte = @import("japanese_bytes.zig");
const iso2022jp = @import("iso2022jp.zig");
const simplified_chinese = @import("gb18030.zig");
const Allocator = std.mem.Allocator;
pub const Encoding = index.Encoding;
pub const InvalidMode = enum { replace, fatal };
pub const Provenance = enum { bom, transport, meta_prescan, xml_prescan, fallback };
pub const max_prescan = 1024;
const replacement: u21 = 0xfffd;

pub const DecodedDocument = struct {
    utf8: []const u8,
    encoding: Encoding,
    provenance: Provenance,
};
pub const Options = struct {
    transport_label: ?[]const u8 = null,
    fallback: Encoding = .@"windows-1252",
    max_decoded_bytes: usize = 1024 * 1024,
};

pub fn resolveLabel(raw: []const u8) ?Encoding {
    const label = std.mem.trim(u8, raw, " \t\r\n\x0c");
    if (label.len == 0 or label.len > 64) return null;
    // WHATWG labels are a fixed table of ASCII names, sorted for bounded lookup.
    var lo: usize = 0;
    var hi: usize = index.labels.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const candidate = index.labels[mid];
        var cmp: std.math.Order = .eq;
        for (label[0..@min(label.len, candidate.name.len)], candidate.name[0..@min(label.len, candidate.name.len)]) |a, b| {
            cmp = std.math.order(std.ascii.toLower(a), b);
            if (cmp != .eq) break;
        }
        if (cmp == .eq) cmp = std.math.order(label.len, candidate.name.len);
        switch (cmp) {
            .lt => hi = mid,
            .gt => lo = mid + 1,
            .eq => return candidate.encoding,
        }
    }
    return null;
}

pub fn canDecode(encoding: Encoding) bool {
    return switch (encoding) {
        .@"utf-8", .@"utf-16le", .@"utf-16be", .@"x-user-defined", .shift_jis, .@"euc-jp", .@"euc-kr", .big5, .@"iso-2022-jp", .gbk, .gb18030 => true,
        else => index.singleByteIndex(encoding) != null,
    };
}

/// Decode one complete input buffer. The max output size applies equally to
/// borrowed, valid UTF-8 and to allocated output for all other encodings.
pub fn decode(a: Allocator, bytes: []const u8, encoding: Encoding, ignore_bom: bool, invalid: InvalidMode, limit: usize) ![]const u8 {
    const start = if (ignore_bom) 0 else matchingBom(bytes, encoding);
    return decodePayload(a, bytes[start..], encoding, invalid, limit);
}

/// Offline HTML input prefix: BOM wins over transport, then the bounded
/// prescan of declarations, then caller's chosen fallback. This does not run
/// parser-time reload, load resources, or inherit encoding from another frame.
pub fn decodeDocument(a: Allocator, bytes: []const u8, options: Options) !DecodedDocument {
    const choice = choose(bytes, options);
    const text = try decodePayload(a, bytes[choice.skip..], choice.encoding, .replace, options.max_decoded_bytes);
    return .{ .utf8 = text, .encoding = choice.encoding, .provenance = choice.provenance };
}

const Choice = struct { encoding: Encoding, provenance: Provenance, skip: usize = 0 };

fn choose(bytes: []const u8, options: Options) Choice {
    const unicode = [_]Encoding{ .@"utf-8", .@"utf-16le", .@"utf-16be" };
    for (unicode) |encoding| {
        const count = matchingBom(bytes, encoding);
        if (count != 0) return .{ .encoding = encoding, .provenance = .bom, .skip = count };
    }
    if (options.transport_label) |name| {
        if (resolveLabel(name)) |encoding| {
            if (encoding != .replacement) return .{ .encoding = encoding, .provenance = .transport };
        }
    }
    const prefix = bytes[0..@min(bytes.len, max_prescan)];
    if (utf16XmlSignature(prefix)) |encoding| return .{ .encoding = encoding, .provenance = .xml_prescan };
    if (metaPrescan(prefix)) |encoding| return .{ .encoding = encoding, .provenance = .meta_prescan };
    if (xmlLabel(prefix)) |encoding| return .{ .encoding = encoding, .provenance = .xml_prescan };
    return .{ .encoding = options.fallback, .provenance = .fallback };
}

/// WHATWG HTML §13.2.3.2, observation of legacy byte declarations in HTML.
fn utf16XmlSignature(prefix: []const u8) ?Encoding {
    if (std.mem.startsWith(u8, prefix, "<\x00?\x00x\x00")) return .@"utf-16le";
    if (std.mem.startsWith(u8, prefix, "\x00<\x00?\x00x")) return .@"utf-16be";
    return null;
}

/// The legacy XML-shaped declaration is a label hint only, not XML parsing.
fn xmlLabel(prefix: []const u8) ?Encoding {
    if (!std.mem.startsWith(u8, prefix, "<?xml")) return null;
    const end = std.mem.indexOfScalar(u8, prefix, '>') orelse return null;
    const declaration = prefix[0..end];
    const name = "encoding";
    const at = std.mem.indexOf(u8, declaration, name) orelse return null;
    var after = declaration[at + name.len ..];
    while (after.len != 0 and after[0] <= 0x20) after = after[1..];
    if (after.len == 0 or after[0] != '=') return null;
    after = after[1..];
    while (after.len != 0 and after[0] <= 0x20) after = after[1..];
    if (after.len == 0 or (after[0] != '\'' and after[0] != '"')) return null;
    const label_end = std.mem.indexOfScalarPos(u8, after, 1, after[0]) orelse return null;
    const label = after[1..label_end];
    for (label) |c| if (c <= 0x20) return null;
    const encoding = resolveLabel(label) orelse return null;
    return switch (encoding) {
        .@"utf-16be", .@"utf-16le" => .@"utf-8",
        .replacement => null,
        else => encoding,
    };
}

fn matchingBom(bytes: []const u8, enc: Encoding) usize {
    const mark: []const u8 = switch (enc) {
        .@"utf-8" => "\xef\xbb\xbf",
        .@"utf-16le" => "\xff\xfe",
        .@"utf-16be" => "\xfe\xff",
        else => return 0,
    };
    return if (std.mem.startsWith(u8, bytes, mark)) mark.len else 0;
}

fn decodePayload(a: Allocator, bytes: []const u8, encoding: Encoding, mode: InvalidMode, max_bytes: usize) ![]const u8 {
    if (encoding == .@"utf-8" and std.unicode.utf8ValidateSlice(bytes)) {
        if (bytes.len > max_bytes) return error.DecodedInputTooLarge;
        return bytes;
    }
    var out: Decoded = .{ .allocator = a, .limit = max_bytes, .mode = mode };
    errdefer out.buf.deinit(a);
    switch (encoding) {
        .@"utf-8" => try out.utf8(bytes),
        .@"utf-16le" => try out.utf16(bytes, .little),
        .@"utf-16be" => try out.utf16(bytes, .big),
        .shift_jis, .@"euc-jp", .@"euc-kr", .big5 => {
            var cursor: multibyte.Cursor = .{ .mode = switch (encoding) {
                .shift_jis => .shift_jis,
                .@"euc-jp" => .euc_jp,
                .@"euc-kr" => .euc_kr,
                .big5 => .big5,
                else => unreachable,
            } };
            try out.multibyte(bytes, &cursor);
        },
        .gbk, .gb18030 => {
            var cursor: simplified_chinese.Cursor = .{};
            try out.multibyte(bytes, &cursor);
        },
        .@"iso-2022-jp" => {
            var cursor: iso2022jp.Cursor = .{};
            try out.multibyte(bytes, &cursor);
        },
        .@"x-user-defined" => for (bytes) |b| {
            try out.push(if (b < 0x80) b else @as(u21, b) + 0xf700);
        },
        else => {
            const lookup = index.singleByteIndex(encoding) orelse return error.UnsupportedEncoding;
            for (bytes) |b| {
                if (b < 0x80) {
                    try out.push(b);
                } else {
                    const cp = lookup[b - 0x80];
                    if (cp == replacement) try out.fail() else try out.push(cp);
                }
            }
        },
    }
    return out.buf.toOwnedSlice(a);
}

const Decoded = struct {
    allocator: Allocator,
    limit: usize,
    mode: InvalidMode,
    buf: std.ArrayList(u8) = .empty,

    fn push(self: *Decoded, cp: u21) !void {
        var transient: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &transient) catch unreachable;
        if (n > self.limit - self.buf.items.len) return error.DecodedInputTooLarge;
        try self.buf.appendSlice(self.allocator, transient[0..n]);
    }

    fn fail(self: *Decoded) !void {
        if (self.mode == .fatal) return error.InvalidEncoding;
        try self.push(replacement);
    }

    fn multibyte(self: *Decoded, input: []const u8, cursor: anytype) !void {
        while (cursor.next(input)) |unit| switch (unit) {
            .scalar => |cp| try self.push(cp),
            .pair => |pair| for (pair) |cp| try self.push(cp),
            .invalid => try self.fail(),
        };
    }

    fn utf8(self: *Decoded, input: []const u8) !void {
        var i: usize = 0;
        while (i < input.len) {
            const first = input[i];
            i += 1;
            if (first <= 0x7f) {
                try self.push(first);
                continue;
            }
            const length: usize = switch (first) {
                0xc2...0xdf => 2,
                0xe0...0xef => 3,
                0xf0...0xf4 => 4,
                else => {
                    try self.fail();
                    continue;
                },
            };
            var lo: u8 = switch (first) {
                0xe0 => 0xa0,
                0xf0 => 0x90,
                else => 0x80,
            };
            var hi: u8 = switch (first) {
                0xed => 0x9f,
                0xf4 => 0x8f,
                else => 0xbf,
            };
            var cp: u21 = first & (@as(u8, 0x7f) >> @as(u3, @intCast(length)));
            var consumed: usize = 1;
            while (consumed < length and i < input.len) : (consumed += 1) {
                const next = input[i];
                if (next < lo or next > hi) break;
                cp = (cp << 6) | (next & 0x3f);
                i += 1;
                lo = 0x80;
                hi = 0xbf;
            }
            if (consumed != length) try self.fail() else try self.push(cp);
        }
    }

    fn utf16(self: *Decoded, input: []const u8, endian: std.builtin.Endian) !void {
        var i: usize = 0;
        while (i < input.len) {
            if (input.len - i < 2) return self.fail();
            const first = std.mem.readInt(u16, input[i..][0..2], endian);
            i += 2;
            switch (first) {
                0xd800...0xdbff => {
                    if (input.len - i < 2) return self.fail();
                    const low = std.mem.readInt(u16, input[i..][0..2], endian);
                    if (low >= 0xdc00 and low <= 0xdfff) {
                        const cp = 0x10000 + ((@as(u21, first) - 0xd800) << 10) + (@as(u21, low) - 0xdc00);
                        try self.push(cp);
                        i += 2;
                    } else {
                        try self.fail();
                    }
                },
                0xdc00...0xdfff => try self.fail(),
                else => try self.push(first),
            }
        }
    }
};

fn metaPrescan(bytes: []const u8) ?Encoding {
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
            if (metaLabel(item.attributes)) |encoding| return switch (encoding) {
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
fn metaLabel(raw: []const u8) ?Encoding {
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
        resolveLabel(label)
    else if ((pragma orelse false) and content != null)
        if (contentLabel(content.?)) |label| resolveLabel(label) else null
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

test "UTF-8 reconsumes malformed continuation and UTF-16 preserves following unit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("�<&😀", try decode(a, "\xe1\x80<&\xf0\x9f\x98\x80", .@"utf-8", false, .replace, 40));
    try std.testing.expectEqualStrings("�A�", try decode(a, "\xff\xfe\x00\xd8A\x00\x00\xd8\xff", .@"utf-16le", false, .replace, 40));
    try std.testing.expectEqualStrings("\xef\xbb\xbf", try decode(a, "\xef\xbb\xbf\xef\xbb\xbf", .@"utf-8", false, .replace, 40));
    try std.testing.expectError(error.InvalidEncoding, decode(a, "\xff", .@"utf-8", false, .fatal, 40));
    try std.testing.expectError(error.DecodedInputTooLarge, decode(a, "\x80", .@"windows-1252", false, .replace, 1));
}

test "HTML byte sniffing precedence and bounded declarations" {
    try std.testing.expectEqual(Encoding.@"windows-1252", resolveLabel(" \tLATIN1\n").?);
    try std.testing.expectEqual(Encoding.@"utf-8", choose("\xef\xbb\xbf<meta charset=latin1>", .{ .transport_label = "latin1" }).encoding);
    try std.testing.expectEqual(Encoding.@"iso-8859-15", choose("<meta charset=utf-8>", .{ .transport_label = "iso-8859-15" }).encoding);
    try std.testing.expectEqual(Encoding.@"iso-8859-15", choose("<!-- <meta charset=latin1> --><meta content=\"text/html; charset='iso-8859-15'\" http-equiv=content-type>", .{}).encoding);
    try std.testing.expectEqual(Encoding.@"utf-8", choose("<meta charset=utf-16be>", .{}).encoding);
    var late: [1100]u8 = @splat(' ');
    const hint = "<meta charset=utf-8>";
    @memcpy(late[max_prescan..][0..hint.len], hint);
    try std.testing.expectEqual(Encoding.@"windows-1252", choose(&late, .{}).encoding);
}

test "legacy Japanese complete input retains tokenizer-visible ASCII and decode boundaries" {
    const a = std.testing.allocator;
    const first = try decode(a, "\x82\xa0\xf0\x40\x80\x82<\x82", .shift_jis, false, .replace, 64);
    defer a.free(first);
    try std.testing.expectEqualStrings("あ\u{e000}\u{0080}�<�", first);
    const second = try decode(a, "\xa4\xa2\x8e\xb1\x8f\xa2\xaf\x8f\xa2<\x8f", .@"euc-jp", false, .replace, 64);
    defer a.free(second);
    try std.testing.expectEqualStrings("あｱ˘�<�", second);
    try std.testing.expectError(error.InvalidEncoding, decode(a, "\x82<", .shift_jis, false, .fatal, 64));
    try std.testing.expectError(error.InvalidEncoding, decode(a, "\x8f\xa2", .@"euc-jp", false, .fatal, 64));
    try std.testing.expectError(error.DecodedInputTooLarge, decode(a, "\xa4\xa2", .@"euc-jp", false, .replace, 2));
    const html = try decodeDocument(a, "<meta charset=MS932><p>\x82\xa0</p>", .{});
    defer a.free(html.utf8);
    try std.testing.expectEqual(Encoding.shift_jis, html.encoding);
    try std.testing.expectEqual(Provenance.meta_prescan, html.provenance);
    try std.testing.expectEqualStrings("<meta charset=MS932><p>あ</p>", html.utf8);
    const transported = try decodeDocument(a, "<meta charset=MS932><p>\xa4\xa2</p>", .{ .transport_label = "X-EUC-JP" });
    defer a.free(transported.utf8);
    try std.testing.expectEqual(Encoding.@"euc-jp", transported.encoding);
    try std.testing.expectEqual(Provenance.transport, transported.provenance);
    try std.testing.expectEqualStrings("<meta charset=MS932><p>あ</p>", transported.utf8);
    const bom = try decodeDocument(a, "\xef\xbb\xbf<p>あ</p>", .{ .transport_label = "euc-jp" });
    try std.testing.expectEqual(Encoding.@"utf-8", bom.encoding);
    try std.testing.expectEqual(Provenance.bom, bom.provenance);
    try std.testing.expectEqualStrings("<p>あ</p>", bom.utf8);
}

test "Korean indexed byte pairs and stateful Japanese escape recovery are bounded" {
    const a = std.testing.allocator;
    const kr = try decode(a, "\xc7\xd1\xb1\xdb\x81!\x81", .@"euc-kr", false, .replace, 64);
    defer a.free(kr);
    try std.testing.expectEqualStrings("한글�!�", kr);
    const iso = try decode(a, "\x1b(J\\~\x1b$B$\"\x1b(I1\x1b(B#", .@"iso-2022-jp", false, .replace, 64);
    defer a.free(iso);
    try std.testing.expectEqualStrings("¥‾あｱ#", iso);
    const redundant = try decode(a, "\x1b(B\x1b(J\\\x1b(", .@"iso-2022-jp", false, .replace, 64);
    defer a.free(redundant);
    try std.testing.expectEqualStrings("�¥�(", redundant);
    try std.testing.expectError(error.InvalidEncoding, decode(a, "\x1b$B$", .@"iso-2022-jp", false, .fatal, 64));
    try std.testing.expectError(error.DecodedInputTooLarge, decode(a, "\x1b$B$\"", .@"iso-2022-jp", false, .replace, 2));
    const sniff = try decodeDocument(a, "<meta charset=korean><title>\xc7\xd1</title>", .{});
    defer a.free(sniff.utf8);
    try std.testing.expectEqual(Encoding.@"euc-kr", sniff.encoding);
    try std.testing.expectEqual(Provenance.meta_prescan, sniff.provenance);
    try std.testing.expectEqualStrings("<meta charset=korean><title>한</title>", sniff.utf8);
}

test "Big5 paired scalars, supplementary mappings, ASCII reconsideration and limits" {
    const a = std.testing.allocator;
    const actual = try decode(a, "\x88\x62\x88\x64\x88\xa3\x88\xa5\x87\x45", .big5, true, .fatal, 20);
    defer a.free(actual);
    try std.testing.expectEqualStrings("Ê̄Ê̌ê̄ê̌𧉧", actual);
    try std.testing.expectError(error.DecodedInputTooLarge, decode(a, "\x88\x62", .big5, true, .replace, 3));
    try std.testing.expectError(error.InvalidEncoding, decode(a, "\x81<", .big5, true, .fatal, 4));
    const recovered = try decode(a, "\x81<\x81", .big5, true, .replace, 9);
    defer a.free(recovered);
    try std.testing.expectEqualStrings("�<�", recovered);
    const doc = try decodeDocument(a, "<meta charset=Big5-HKSCS>\xa4\xa4\xa4\xe5", .{});
    defer a.free(doc.utf8);
    try std.testing.expectEqual(Encoding.big5, doc.encoding);
    try std.testing.expectEqual(Provenance.meta_prescan, doc.provenance);
    try std.testing.expectEqualStrings("<meta charset=Big5-HKSCS>中文", doc.utf8);
}

test "legacy XML-shaped encoding hint is bounded and does not outrank HTTP, BOM or valid HTML meta" {
    const hint = "<?xml version='1.0' encoding='windows-1251'?>";
    try std.testing.expectEqual(Encoding.@"windows-1251", choose(hint, .{}).encoding);
    try std.testing.expectEqual(Provenance.xml_prescan, choose(hint, .{}).provenance);
    try std.testing.expectEqual(Encoding.@"utf-8", choose("\xef\xbb\xbf" ++ hint, .{ .transport_label = "GBK" }).encoding);
    try std.testing.expectEqual(Encoding.gbk, choose(hint, .{ .transport_label = "GBK" }).encoding);
    try std.testing.expectEqual(Encoding.@"windows-1253", choose(hint ++ "<meta charset=windows-1253>", .{}).encoding);
    try std.testing.expectEqual(Encoding.@"utf-8", choose("<?xml encoding='UTF-16LE'?>", .{}).encoding);
    try std.testing.expectEqual(Provenance.fallback, choose(" <?xml encoding='windows-1251'?>", .{}).provenance);
    try std.testing.expectEqual(Provenance.fallback, choose("<?xml encoding=' windows-1251'?>", .{}).provenance);
    try std.testing.expectEqual(Provenance.fallback, choose("<?xml ENCODING='windows-1251'?>", .{}).provenance);
    var late: [max_prescan + 1]u8 = @splat(' ');
    @memcpy(late[0..15], "<?xml version=1");
    @memcpy(late[1002..][0..22], "encoding='windows-1251");
    late[max_prescan] = '>';
    try std.testing.expectEqual(Provenance.fallback, choose(&late, .{}).provenance);
}

test "BOMless UTF-16 signature at byte zero selects only complete recognized prefixes" {
    const little = "<\x00?\x00x\x00";
    const big = "\x00<\x00?\x00x";
    try std.testing.expectEqual(Encoding.@"utf-16le", choose(little, .{}).encoding);
    try std.testing.expectEqual(Encoding.@"utf-16be", choose(big, .{}).encoding);
    try std.testing.expectEqual(Provenance.xml_prescan, choose(little, .{}).provenance);
    try std.testing.expectEqual(Provenance.fallback, choose(little[0..5], .{}).provenance);
    try std.testing.expectEqual(Encoding.@"utf-8", choose(big, .{ .transport_label = "UTF-8" }).encoding);
}

test "bounded meta prescan does not mistake raw or RCDATA text for declarations" {
    const sample = "<meta charset=iso-8859-2>";
    for ([_][]const u8{ "title", "textarea", "script", "style", "xmp", "iframe", "noembed", "noframes" }) |tag| {
        const raw = try std.fmt.allocPrint(std.testing.allocator, "<{s}>" ++ sample ++ "</{s}><meta charset=windows-1251>", .{ tag, tag });
        defer std.testing.allocator.free(raw);
        const result = choose(raw, .{});
        try std.testing.expectEqual(Encoding.@"windows-1251", result.encoding);
        try std.testing.expectEqual(Provenance.meta_prescan, result.provenance);
    }
    const never = choose("<plaintext>" ++ sample, .{});
    try std.testing.expectEqual(Encoding.@"windows-1252", never.encoding);
    try std.testing.expectEqual(Provenance.fallback, never.provenance);
}

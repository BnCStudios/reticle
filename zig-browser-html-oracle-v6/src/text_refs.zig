const std = @import("std");
const names = @import("text_named.zig");

pub const Mode = enum { data, rcdata, raw_text, attribute };
const replacement = "\xef\xbf\xbd";

pub const Reference = struct {
    consumed: usize,
    utf8_len: u4,
};

/// Resolve exactly one ampersand-led reference in tokenizer context. The
/// caller owns the scratch and decides how the emitted scalar(s) are used.
/// In particular, decoded text is never scanned again as HTML or as refs.
pub fn consumeReference(input: []const u8, mode: Mode, scratch: *[8]u8) ?Reference {
    if (mode == .raw_text or input.len < 2 or input[0] != '&') return null;
    const tail = input[1..];
    if (tail[0] == '#') {
        const ref = numeric(tail) orelse return null;
        const len = std.unicode.utf8Encode(ref.scalar, scratch) catch unreachable;
        return .{ .consumed = 1 + ref.len, .utf8_len = @intCast(len) };
    }
    const ref = named(tail, mode) orelse return null;
    @memcpy(scratch[0..ref.value.len], ref.value);
    return .{ .consumed = 1 + ref.name.len, .utf8_len = @intCast(ref.value.len) };
}

/// Identify the original byte prefix that emits only ASCII-whitespace
/// character tokens in data state. A newline reference is not input CRLF,
/// and a nonspace reference must be reprocessed with its original bytes.
pub fn dataWhitespacePrefix(input: []const u8) usize {
    var at: usize = 0;
    while (at < input.len) {
        switch (input[at]) {
            ' ', '\t', '\r', '\n', 0x0c => at += 1,
            '&' => {
                var value: [8]u8 = undefined;
                const ref = consumeReference(input[at..], .data, &value) orelse break;
                if (ref.utf8_len != 1) break;
                switch (value[0]) {
                    ' ', '\t', '\r', '\n', 0x0c => at += ref.consumed,
                    else => break,
                }
            },
            else => break,
        }
    }
    return at;
}

test "data whitespace prefix consumes full refs but never joins or decodes twice" {
    const prefix = " \r\n&#32;&Tab;&#xA;&#13;";
    for ([_][]const u8{ "tail", "&amp;#10;", "&#xA0;", "&#x0;", "&#xD800;", "&Tab", "\x00", "&#38;Tab;" }) |tail| {
        const input = try std.mem.concat(std.testing.allocator, u8, &.{ prefix, tail });
        defer std.testing.allocator.free(input);
        try std.testing.expectEqual(prefix.len, dataWhitespacePrefix(input));
    }
    try std.testing.expectEqual(prefix.len, dataWhitespacePrefix(prefix));
}
/// Owns the returned bytes. Applies HTML newline normalization. Character
/// references are interpreted in data, RCDATA, and attribute text, never raw text.
pub fn decode(allocator: std.mem.Allocator, input: []const u8, mode: Mode) std.mem.Allocator.Error![]u8 {
    return decodeImpl(allocator, input, mode, .replace);
}

/// Tree construction may ignore literal NUL character tokens in data.
/// Do not remove bytes before scanning: that could join a split character
/// reference and change its interpretation (e.g. &am<NUL>p;).
pub fn decodeDataIgnoringNulls(allocator: std.mem.Allocator, input: []const u8) std.mem.Allocator.Error![]u8 {
    return decodeImpl(allocator, input, .data, .ignore);
}

const NullPolicy = enum { replace, ignore, chromium_text };

/// Caller has selected HTML data or the initial RCDATA fragment state.
/// Inspect original bytes, never reference-expanded output. Each backwards
/// walk examines only the immediately preceding ASCII letters, so disjoint
/// NULs have disjoint letter runs and total scanning is linear.
pub fn decodeChromiumText(allocator: std.mem.Allocator, input: []const u8, mode: Mode) std.mem.Allocator.Error![]u8 {
    std.debug.assert(mode == .data or mode == .rcdata);
    return decodeImpl(allocator, input, mode, .chromium_text);
}

fn tagOpenReconsume(before: []const u8, mode: Mode) bool {
    if (std.mem.endsWith(u8, before, "<")) return true;
    if (mode != .rcdata) return false;
    var end = before.len;
    while (end != 0 and std.ascii.isAlphabetic(before[end - 1])) end -= 1;
    return std.mem.endsWith(u8, before[0..end], "</");
}

fn decodeImpl(allocator: std.mem.Allocator, input: []const u8, mode: Mode, null_policy: NullPolicy) std.mem.Allocator.Error![]u8 {
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(allocator);
    var i: usize = 0;
    while (i < input.len) {
        switch (input[i]) {
            '\r' => {
                try output.append(allocator, '\n');
                i += 1;
                if (i < input.len and input[i] == '\n') i += 1;
            },
            0 => {
                if (null_policy == .replace or (null_policy == .chromium_text and tagOpenReconsume(input[0..i], mode)))
                    try output.appendSlice(allocator, replacement);
                i += 1;
            },
            '&' => {
                var utf8: [8]u8 = undefined;
                if (consumeReference(input[i..], mode, &utf8)) |ref| {
                    try output.appendSlice(allocator, utf8[0..ref.utf8_len]);
                    i += ref.consumed;
                    continue;
                }
                try output.append(allocator, '&');
                i += 1;
            },
            else => {
                // Copy plain runs in one allocation operation rather than
                // visiting a growing buffer separately for each byte.
                const start = i;
                i += 1;
                while (i < input.len and input[i] != 0 and input[i] != '\r' and input[i] != '&') : (i += 1) {}
                try output.appendSlice(allocator, input[start..i]);
            },
        }
    }
    return output.toOwnedSlice(allocator);
}

const Numeric = struct { len: usize, scalar: u21 };

fn numeric(s: []const u8) ?Numeric {
    var i: usize = 1;
    const hex = i < s.len and (s[i] == 'x' or s[i] == 'X');
    if (hex) i += 1;
    const digits = i;
    const radix: u32 = if (hex) 16 else 10;
    var n: u32 = 0;
    while (i < s.len) : (i += 1) {
        const d: u32 = switch (s[i]) {
            '0'...'9' => s[i] - '0',
            'a'...'f' => if (hex) s[i] - 'a' + 10 else break,
            'A'...'F' => if (hex) s[i] - 'A' + 10 else break,
            else => break,
        };
        // Preserve the consumed length even if the scalar is invalid.
        if (n <= 0x10ffff) n = n * radix + d;
    }
    if (i == digits) return null;
    if (i < s.len and s[i] == ';') i += 1;
    return .{ .len = i, .scalar = htmlScalar(n) };
}

fn htmlScalar(n: u32) u21 {
    if (n == 0 or n > 0x10ffff or (n >= 0xd800 and n <= 0xdfff)) return 0xfffd;
    // The numeric-reference end state applies the Windows-1252 replacement table.
    const c1 = [_]u21{
        0x20ac, 0x0081, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
        0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008d, 0x017d, 0x008f,
        0x0090, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
        0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x009d, 0x017e, 0x0178,
    };
    return if (n >= 0x80 and n <= 0x9f) c1[n - 0x80] else @intCast(n);
}

fn findName(key: []const u8) ?names.Entry {
    var lo: usize = 0;
    var hi: usize = names.entries.len;
    while (lo < hi) {
        const m = lo + (hi - lo) / 2;
        const row = names.entries[m];
        switch (std.mem.order(u8, key, row.name)) {
            .eq => return row,
            .lt => hi = m,
            .gt => lo = m + 1,
        }
    }
    return null;
}

fn named(input: []const u8, mode: Mode) ?names.Entry {
    // The longest key in the versioned WHATWG table is 32 bytes without '&'.
    var n: usize = 0;
    while (n < 32 and n < input.len and std.ascii.isAlphanumeric(input[n])) : (n += 1) {}
    if (n < 32 and n != 0 and n < input.len and input[n] == ';') n += 1;
    while (n != 0) : (n -= 1) {
        if (findName(input[0..n])) |row| {
            if (mode == .attribute and input[n - 1] != ';' and n < input.len and
                (std.ascii.isAlphanumeric(input[n]) or input[n] == '=')) return null;
            return row;
        }
    }
    return null;
}

fn expect(mode: Mode, input: []const u8, wanted: []const u8) !void {
    const alloc = std.testing.allocator;
    const result = try decode(alloc, input, mode);
    defer alloc.free(result);
    try std.testing.expectEqualStrings(wanted, result);
}

test "exact table completeness order and strategy" {
    try std.testing.expectEqual(@as(usize, 2231), names.entries.len);
    var max: usize = 0;
    for (names.entries, 0..) |row, i| {
        max = @max(max, row.name.len);
        try std.testing.expect(row.value.len <= 8);
        if (i != 0) try std.testing.expectEqual(.lt, std.mem.order(u8, names.entries[i - 1].name, row.name));
    }
    try std.testing.expectEqual(@as(usize, 32), max);
    try expect(.data, "&NotEqualTilde; &CounterClockwiseContourIntegral; &notit; &Acirc; &bogus;", "≂̸ ∳ ¬it; Â &bogus;");
    try expect(.attribute, "&notit; &amp= &amp;= &amp!", "&notit; &amp= &= &!");
}

test "numeric character references preserve scalar and consume all digits" {
    try expect(.data, "&#65 &#X1F331; &#0; &#xD800; &#1114112; &#128; &#x81; &#99999999999999999; &#x; &#;", "A 🌱 � � � € \xc2\x81 � &#x; &#;");
    try expect(.rcdata, "&#x0d;\r\n&#10;", "\r\n\n");
}

test "literal newline normalization and RCDATA differs from raw text" {
    try expect(.raw_text, "&lt;\r\nx\ry\x00", "&lt;\nx\ny�");
    try expect(.rcdata, "a &amp; b <c>", "a & b <c>");
    try expect(.data, "&amp;lt;", "&lt;");
}

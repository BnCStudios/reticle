//! Bounded HTML5 character reference (entity) decoder.
//!
//! Handles decimal (`&#123;`), hexadecimal (`&#x1f600;`), Windows-1252 C1
//! compatibility replacements, surrogate / out-of-range replacement with
//! U+FFFD (each surrogate replaced individually), legacy semicolon-less
//! references, and the full WHATWG table of named character references.

const std = @import("std");
const entity_tables = @import("entity_tables.zig");

const legacy_no_semicolon = entity_tables.legacy_no_semicolon;
pub const NamedEntity = entity_tables.NamedEntity;
pub const MultiCodepointEntity = entity_tables.MultiCodepointEntity;
pub const named_entities = entity_tables.named_entities;
pub const multi_codepoint_entities = entity_tables.multi_codepoint_entities;

pub const Error = error{
    OutOfMemory,
    OutputTooLarge,
};

pub const DecodedRef = struct {
    /// UTF-8 encoded replacement bytes (valid for `utf8[0..utf8_len]`, up to 2 codepoints).
    utf8: [8]u8,
    utf8_len: u4,
    /// Number of input bytes consumed including leading '&' and optional ';'.
    consumed: usize,
};

const replacement_char: u21 = 0xFFFD;

/// Windows-1252 C1 control code compatibility replacements (0x80..0x9F).
const win1252_c1 = [32]u21{
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
    0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
};

fn lookupBinary(table: []const NamedEntity, name: []const u8) ?u21 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const ord = std.mem.order(u8, table[mid].name, name);
        switch (ord) {
            .eq => return table[mid].codepoint,
            .lt => lo = mid + 1,
            .gt => hi = mid,
        }
    }
    return null;
}

fn lookupMultiBinary(table: []const MultiCodepointEntity, name: []const u8) ?[2]u21 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const ord = std.mem.order(u8, table[mid].name, name);
        switch (ord) {
            .eq => return .{ table[mid].cp1, table[mid].cp2 },
            .lt => lo = mid + 1,
            .gt => hi = mid,
        }
    }
    return null;
}

pub fn lookupNamed(name: []const u8) ?u21 {
    return lookupBinary(&named_entities, name);
}

pub fn lookupNamedMulti(name: []const u8) ?[2]u21 {
    return lookupMultiBinary(&multi_codepoint_entities, name);
}

fn lookupLegacy(name: []const u8) ?u21 {
    return lookupBinary(&legacy_no_semicolon, name);
}

/// Normalize a raw numeric character reference codepoint per WHATWG HTML5 rules.
/// Surrogates (0xD800..0xDFFF), 0x00, and values > 0x10FFFF map to U+FFFD;
/// Windows-1252 C1 bytes (0x80..0x9F) map to their compatibility codepoints.
pub fn normalizeCodepoint(raw: u32) u21 {
    if (raw == 0) return replacement_char;
    if (raw >= 0x80 and raw <= 0x9F) return win1252_c1[raw - 0x80];
    if (raw >= 0xD800 and raw <= 0xDFFF) return replacement_char;
    if (raw > 0x10FFFF) return replacement_char;
    return @intCast(raw);
}

fn encodeUtf8One(cp: u21, out: *[8]u8) u4 {
    var buf: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(cp, &buf) catch blk: {
        break :blk std.unicode.utf8Encode(replacement_char, &buf) catch unreachable;
    };
    @memcpy(out[0..len], buf[0..len]);
    return @intCast(len);
}

fn encodeUtf8Pair(cp1: u21, cp2: u21, out: *[8]u8) u4 {
    var b1: [4]u8 = undefined;
    var b2: [4]u8 = undefined;
    const l1 = std.unicode.utf8Encode(cp1, &b1) catch blk: {
        break :blk std.unicode.utf8Encode(replacement_char, &b1) catch unreachable;
    };
    const l2 = std.unicode.utf8Encode(cp2, &b2) catch blk: {
        break :blk std.unicode.utf8Encode(replacement_char, &b2) catch unreachable;
    };
    @memcpy(out[0..l1], b1[0..l1]);
    @memcpy(out[l1 .. l1 + l2], b2[0..l2]);
    return @intCast(l1 + l2);
}

fn isAsciiAlnum(c: u8) bool {
    return (c >= '0' and c <= '9') or
        (c >= 'a' and c <= 'z') or
        (c >= 'A' and c <= 'Z');
}

/// Attempt to decode an HTML5 character reference starting at `input[start]` (must be '&').
/// If `in_attribute` is true, legacy semicolon-less references followed by `=` or ASCII alnum
/// are left literal per WHATWG HTML5 section 13.2.5.72.
pub fn decodeRef(input: []const u8, start: usize, in_attribute: bool) ?DecodedRef {
    if (start >= input.len or input[start] != '&') return null;
    const rest = input[start + 1 ..];
    if (rest.len == 0) return null;

    if (rest[0] == '#') {
        if (rest.len < 2) return null;
        var is_hex = false;
        var idx: usize = 1;
        if (rest[1] == 'x' or rest[1] == 'X') {
            is_hex = true;
            idx = 2;
        }
        const digits_start = idx;
        var val: u32 = 0;
        var overflow = false;
        while (idx < rest.len) : (idx += 1) {
            const c = rest[idx];
            const d: u32 = if (is_hex) blk: {
                if (c >= '0' and c <= '9') break :blk c - '0';
                if (c >= 'a' and c <= 'f') break :blk 10 + (c - 'a');
                if (c >= 'A' and c <= 'F') break :blk 10 + (c - 'A');
                break;
            } else blk: {
                if (c >= '0' and c <= '9') break :blk c - '0';
                break;
            };
            const base: u32 = if (is_hex) 16 else 10;
            if (!overflow) {
                if (val > 0x10FFFF / base + 1) {
                    overflow = true;
                } else {
                    val = val * base + d;
                }
            }
        }
        if (idx == digits_start) return null;
        var consumed = 1 + idx;
        if (idx < rest.len and rest[idx] == ';') {
            consumed += 1;
        }
        const cp = if (overflow) replacement_char else normalizeCodepoint(val);
        var utf8: [8]u8 = undefined;
        const len = encodeUtf8One(cp, &utf8);
        return .{ .utf8 = utf8, .utf8_len = len, .consumed = consumed };
    }

    var max_len = rest.len;
    if (max_len > 32) max_len = 32;
    var name_end: usize = 0;
    while (name_end < max_len and isAsciiAlnum(rest[name_end])) : (name_end += 1) {}
    if (name_end == 0) return null;

    if (name_end < rest.len and rest[name_end] == ';') {
        const name = rest[0..name_end];
        if (lookupNamed(name)) |cp| {
            var utf8: [8]u8 = undefined;
            const len = encodeUtf8One(cp, &utf8);
            return .{ .utf8 = utf8, .utf8_len = len, .consumed = 1 + name_end + 1 };
        }
        if (lookupNamedMulti(name)) |pair| {
            var utf8: [8]u8 = undefined;
            const len = encodeUtf8Pair(pair[0], pair[1], &utf8);
            return .{ .utf8 = utf8, .utf8_len = len, .consumed = 1 + name_end + 1 };
        }
    }

    var try_len = name_end;
    while (try_len >= 2) : (try_len -= 1) {
        const name = rest[0..try_len];
        if (lookupLegacy(name)) |cp| {
            const after = 1 + try_len;
            if (in_attribute and start + after < input.len) {
                const next = input[start + after];
                if (next == '=' or isAsciiAlnum(next)) return null;
            }
            var utf8: [8]u8 = undefined;
            const len = encodeUtf8One(cp, &utf8);
            return .{ .utf8 = utf8, .utf8_len = len, .consumed = after };
        }
    }

    return null;
}

/// Decode all HTML5 character references in `input` into a freshly allocated slice.
/// Enforces `max_output_bytes` to bound expansion.
pub fn decodeAlloc(
    allocator: std.mem.Allocator,
    input: []const u8,
    in_attribute: bool,
    max_output_bytes: usize,
) Error![]u8 {
    if (std.mem.indexOfScalar(u8, input, '&') == null) {
        if (input.len > max_output_bytes) return error.OutputTooLarge;
        return try allocator.dupe(u8, input);
    }

    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, @min(input.len, max_output_bytes));

    var i: usize = 0;
    while (i < input.len) {
        if (input[i] == '&') {
            if (decodeRef(input, i, in_attribute)) |decoded| {
                if (out.items.len + decoded.utf8_len > max_output_bytes) {
                    return error.OutputTooLarge;
                }
                try out.appendSlice(allocator, decoded.utf8[0..decoded.utf8_len]);
                i += decoded.consumed;
                continue;
            }
        }
        if (out.items.len + 1 > max_output_bytes) return error.OutputTooLarge;
        try out.append(allocator, input[i]);
        i += 1;
    }

    return try out.toOwnedSlice(allocator);
}

test "named entity tables have the WHATWG counts and are strictly sorted" {
    try std.testing.expectEqual(2032, named_entities.len);
    try std.testing.expectEqual(93, multi_codepoint_entities.len);
    try std.testing.expectEqual(106, legacy_no_semicolon.len);
    for (1..named_entities.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, named_entities[i - 1].name, named_entities[i].name) == .lt,
        );
    }
    for (1..multi_codepoint_entities.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, multi_codepoint_entities[i - 1].name, multi_codepoint_entities[i].name) == .lt,
        );
    }
    for (1..legacy_no_semicolon.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, legacy_no_semicolon[i - 1].name, legacy_no_semicolon[i].name) == .lt,
        );
    }
    for (legacy_no_semicolon) |entry| {
        try std.testing.expectEqual(entry.codepoint, lookupNamed(entry.name).?);
    }
}

test "named references preserve case and decode long names, astral symbols and pairs" {
    const allocator = std.testing.allocator;
    const text = try decodeAlloc(
        allocator,
        "&CounterClockwiseContourIntegral;&lscr;&nparsl;&Implies;&implies;",
        false,
        128,
    );
    defer allocator.free(text);
    try std.testing.expectEqualStrings("\u{2233}\u{1D4C1}\u{2AFD}\u{20E5}\u{21D2}&implies;", text);
}

test "longest named match takes precedence over a legacy prefix in attributes" {
    const allocator = std.testing.allocator;
    const input = "&notinE; &notinE &not=";
    const attr = try decodeAlloc(allocator, input, true, 64);
    defer allocator.free(attr);
    try std.testing.expectEqualStrings("\u{22F9}\u{0338} &notinE &not=", attr);
    const text = try decodeAlloc(allocator, input, false, 64);
    defer allocator.free(text);
    try std.testing.expectEqualStrings("\u{22F9}\u{0338} \u{AC}inE \u{AC}=", text);
}

//! JavaScript strings. A string is a sequence of UTF-16 units, kept as WTF-8: UTF-8
//! in which a surrogate without its other half is written like any other character.
//! A pair is always one character of four bytes, so equal strings have equal bytes,
//! and the bytes serve as property keys. Strings with only ASCII, nearly all of them,
//! have one byte per unit. The others get their units spelled out when an index into
//! them is first used.

const std = @import("std");
const heap_mod = @import("../heap.zig");

const Heap = heap_mod.Heap;
const HeapError = heap_mod.HeapError;
const unicode = std.unicode;

/// Text of at least this many bytes gets room to grow. Below it a copy costs less than
/// keeping books.
pub const long = 1024;

pub const JsString = struct {
    /// WTF-8 as described above; `Heap.newString` puts any other bytes right.
    bytes: []const u8,
    /// The length in UTF-16 units, which is that of the bytes only for ASCII.
    len: usize,
    wide: ?[*]const u16 = null,

    pub fn ascii(comptime text: []const u8) JsString {
        comptime std.debug.assert(asciiLen(text) == text.len);
        return .{ .bytes = text, .len = text.len };
    }

    pub fn isAscii(self: *const JsString) bool {
        return self.len == self.bytes.len;
    }

    /// The units, for reading at any index. Takes time the first time only; `Vm.unitsOf`
    /// charges for that.
    pub fn units(self: *JsString, heap: *Heap) HeapError!Units {
        if (self.isAscii()) return .{ .ascii = self.bytes };
        if (self.wide == null) {
            const wide = try heap.alloc().alloc(u16, self.len);
            const written = unicode.wtf8ToWtf16Le(wide, self.bytes) catch unreachable;
            std.debug.assert(written == wide.len);
            self.wide = wide.ptr;
        }
        return .{ .wide = self.wide.?[0..self.len] };
    }
};

/// The units of a string or of a part of one. ASCII is one byte per unit.
pub const Units = union(enum) {
    ascii: []const u8,
    wide: []const u16,

    pub fn len(self: Units) usize {
        return switch (self) {
            inline else => |s| s.len,
        };
    }

    pub fn at(self: Units, i: usize) u16 {
        return switch (self) {
            inline else => |s| s[i],
        };
    }

    pub fn slice(self: Units, start: usize, end: usize) Units {
        return switch (self) {
            .ascii => |s| .{ .ascii = s[start..end] },
            .wide => |s| .{ .wide = s[start..end] },
        };
    }

    /// The character at `i`: a pair, or a single unit that can be half of one.
    pub fn codePointAt(self: Units, i: usize) u21 {
        const first = self.at(i);
        if (isHigh(first) and i + 1 < self.len()) {
            const second = self.at(i + 1);
            if (isLow(second)) return joined(first, second);
        }
        return first;
    }

    /// Whether `other` is at `i`, all of which must be within the text.
    pub fn matchesAt(self: Units, i: usize, other: Units) bool {
        switch (self) {
            inline else => |s| switch (other) {
                inline else => |o| {
                    if (@TypeOf(s) == @TypeOf(o)) return std.mem.eql(std.meta.Elem(@TypeOf(s)), s[i..][0..o.len], o);
                    for (s[i..][0..o.len], o) |a, b| if (a != b) return false;
                    return true;
                },
            },
        }
    }
};

pub fn isHigh(unit: u21) bool {
    return unit >= 0xD800 and unit <= 0xDBFF;
}

pub fn isLow(unit: u21) bool {
    return unit >= 0xDC00 and unit <= 0xDFFF;
}

pub fn joined(high: u21, low: u21) u21 {
    return 0x10000 + ((high - 0xD800) << 10 | (low - 0xDC00));
}

/// Append a character, or half of one, to WTF-8. The halves of a pair become one
/// character.
pub fn appendCodePoint(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), cp: u21) std.mem.Allocator.Error!void {
    var char = cp;
    if (isLow(cp)) if (lastHigh(out.items)) |high| {
        out.items.len -= 3;
        char = joined(high, cp);
    };
    var buf: [4]u8 = undefined;
    const n = unicode.wtf8Encode(char, &buf) catch unreachable;
    try out.appendSlice(allocator, buf[0..n]);
}

fn lastHigh(bytes: []const u8) ?u21 {
    if (bytes.len < 3) return null;
    const end = bytes[bytes.len - 3 ..][0..3];
    if (end[0] != 0xED or end[1] < 0xA0 or end[1] > 0xAF) return null;
    return 0xD000 | @as(u21, end[1] & 0x3F) << 6 | (end[2] & 0x3F);
}

/// How many bytes at the start are ASCII.
pub fn asciiLen(bytes: []const u8) usize {
    const width = 16;
    const Chunk = @Vector(width, u8);
    var i: usize = 0;
    if (!@inComptime()) {
        while (i + width <= bytes.len) : (i += width) {
            const chunk: Chunk = bytes[i..][0..width].*;
            if (@reduce(.Or, chunk) >= 0x80) break;
        }
        // Short results of join and case conversion often fit in two loads.
        // Read little-endian so each low bit belongs to the earlier byte.
        if (i + 8 <= bytes.len) {
            const high = std.mem.readInt(u64, bytes[i..][0..8], .little) & 0x8080808080808080;
            if (high != 0) return i + @ctz(high) / 8;
            i += 8;
        }
        if (i + 4 <= bytes.len) {
            const high = std.mem.readInt(u32, bytes[i..][0..4], .little) & 0x80808080;
            if (high != 0) return i + @ctz(high) / 8;
            i += 4;
        }
    }
    while (i < bytes.len and bytes[i] < 0x80) i += 1;
    return i;
}

/// What a string made of some bytes will be.
pub const Shape = struct {
    /// Its length in units and in bytes.
    units: usize,
    len: usize,
    /// Whether the bytes are not what a string holds: two halves that are now next to
    /// each other, or something that is not text.
    changed: bool,
};

pub fn shapeOf(bytes: []const u8) Shape {
    const start = asciiLen(bytes);
    if (start == bytes.len) return .{ .units = start, .len = start, .changed = false };
    return normalize(bytes, start, null);
}

/// Write to `out` what a string holds for `bytes`; `out` is as long as `shapeOf` said.
pub fn writeText(out: []u8, bytes: []const u8) void {
    const shape = normalize(bytes, 0, out);
    std.debug.assert(shape.len == out.len);
}

fn normalize(bytes: []const u8, start: usize, out: ?[]u8) Shape {
    var shape: Shape = .{ .units = start, .len = start, .changed = false };
    var high: ?u21 = null;
    var i = start;
    while (i < bytes.len) {
        if (bytes[i] < 0x80) {
            const n = asciiLen(bytes[i..]);
            if (out) |o| @memcpy(o[shape.len..][0..n], bytes[i..][0..n]);
            shape.units += n;
            shape.len += n;
            i += n;
            high = null;
            continue;
        }
        const step = decode(bytes[i..]);
        i += step.len;
        var cp = step.cp orelse unicode.replacement_character;
        if (step.cp == null) shape.changed = true;
        if (isLow(cp)) if (high) |h| {
            cp = joined(h, cp);
            shape.changed = true;
            shape.len -= 3;
            shape.units -= 1;
        };
        high = if (isHigh(cp)) cp else null;
        shape.len += if (out) |o| encode(o[shape.len..], cp) else encodedLen(cp);
        shape.units += if (cp > 0xFFFF) 2 else 1;
    }
    return shape;
}

fn encodedLen(cp: u21) usize {
    return if (cp < 0x80) 1 else if (cp < 0x800) 2 else if (cp < 0x10000) 3 else 4;
}

inline fn encode(out: []u8, cp: u21) usize {
    const len = encodedLen(cp);
    const tail = struct {
        inline fn at(char: u21, shift: u5) u8 {
            return 0x80 | @as(u8, @intCast(char >> shift & 0x3F));
        }
    };
    switch (len) {
        1 => out[0] = @intCast(cp),
        2 => out[0..2].* = .{ 0xC0 | @as(u8, @intCast(cp >> 6)), tail.at(cp, 0) },
        3 => out[0..3].* = .{ 0xE0 | @as(u8, @intCast(cp >> 12)), tail.at(cp, 6), tail.at(cp, 0) },
        else => out[0..4].* = .{ 0xF0 | @as(u8, @intCast(cp >> 18)), tail.at(cp, 12), tail.at(cp, 6), tail.at(cp, 0) },
    }
    return len;
}

const Step = struct { len: usize, cp: ?u21 };

/// The character that WTF-8 text starts with. What is not a character is taken in the
/// pieces that the Encoding standard replaces one by one.
pub fn decode(bytes: []const u8) Step {
    const first = bytes[0];
    // Most characters outside of ASCII, without a look at the exceptions.
    if (first >= 0xC2 and first < 0xE0 and bytes.len > 1 and bytes[1] & 0xC0 == 0x80) {
        return .{ .len = 2, .cp = @as(u21, first & 0x1F) << 6 | (bytes[1] & 0x3F) };
    }
    if (first > 0xE0 and first < 0xF0 and bytes.len > 2 and bytes[1] & 0xC0 == 0x80 and bytes[2] & 0xC0 == 0x80) {
        return .{ .len = 3, .cp = @as(u21, first & 0x0F) << 12 | @as(u21, bytes[1] & 0x3F) << 6 | (bytes[2] & 0x3F) };
    }
    const count: usize = switch (first) {
        0...0x7F => return .{ .len = 1, .cp = first },
        0xC2...0xDF => 1,
        0xE0...0xEF => 2,
        0xF0...0xF4 => 3,
        else => return .{ .len = 1, .cp = null },
    };
    var cp: u21 = first & (@as(u8, 0x3F) >> @intCast(count));
    for (1..count + 1) |i| {
        const byte = if (i < bytes.len) bytes[i] else 0;
        const lowest: u8 = if (i == 1 and first == 0xE0) 0xA0 else if (i == 1 and first == 0xF0) 0x90 else 0x80;
        const highest: u8 = if (i == 1 and first == 0xF4) 0x8F else 0xBF;
        if (byte < lowest or byte > highest) return .{ .len = i, .cp = null };
        cp = cp << 6 | (byte & 0x3F);
    }
    return .{ .len = count + 1, .cp = cp };
}

/// How many bytes the character at the start of a string's bytes takes.
pub fn charLen(bytes: []const u8) usize {
    return unicode.utf8ByteSequenceLength(bytes[0]) catch 1;
}

/// How many units the bytes of a string, or some whole characters of them, are.
pub fn unitCount(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| {
        // All but continuation bytes begin a character.
        count += @intFromBool(byte & 0xC0 != 0x80);
        count += @intFromBool(byte >= 0xF0);
    }
    return count;
}

/// Compare the bytes of two strings unit by unit. That is the order of the bytes, but
/// for characters above U+FFFF, whose halves come before U+E000.
pub fn order(a: []const u8, b: []const u8) std.math.Order {
    const same = std.mem.indexOfDiff(u8, a, b) orelse return .eq;
    if (same == a.len) return .lt;
    if (same == b.len) return .gt;
    if (a[same] < 0x80 and b[same] < 0x80) return std.math.order(a[same], b[same]);
    var start = same;
    while (start > 0 and a[start] & 0xC0 == 0x80) start -= 1;
    var left = decode(a[start..]).cp orelse unicode.replacement_character;
    var right = decode(b[start..]).cp orelse unicode.replacement_character;
    if (left > 0xFFFF and right > 0xFFFF) return std.math.order(left, right);
    // Half a pair can equal the first half of the other string's character, which
    // then goes on longer or with a unit that no single half is followed by.
    if (left > 0xFFFF) {
        if (highOf(left) == right) return orderAfterHalf(b[start + 3 ..], lowOf(left)).invert();
        left = highOf(left);
    } else if (right > 0xFFFF) {
        if (highOf(right) == left) return orderAfterHalf(a[start + 3 ..], lowOf(right));
        right = highOf(right);
    }
    return std.math.order(left, right);
}

/// The order of the rest of a string and `low`.
fn orderAfterHalf(rest: []const u8, low: u21) std.math.Order {
    if (rest.len == 0) return .lt;
    const next = decode(rest).cp orelse unicode.replacement_character;
    return std.math.order(if (next > 0xFFFF) highOf(next) else next, low);
}

pub fn highOf(cp: u21) u21 {
    return 0xD800 + ((cp - 0x10000) >> 10);
}

pub fn lowOf(cp: u21) u21 {
    return 0xDC00 + ((cp - 0x10000) & 0x3FF);
}

/// Replace every half of a pair by U+FFFD, which takes as many bytes.
pub fn replaceHalves(bytes: []u8) void {
    var i: usize = 0;
    while (nextHalf(bytes, i)) |at| : (i = at + 3) bytes[at..][0..3].* = unicode.replacement_character_utf8;
}

/// Where the next half of a pair is.
pub fn nextHalf(bytes: []const u8, start: usize) ?usize {
    var i = start;
    while (std.mem.indexOfScalarPos(u8, bytes, i, 0xED)) |at| : (i = at + 1) {
        if (at + 2 < bytes.len and bytes[at + 1] >= 0xA0) return at;
    }
    return null;
}

/// Small substrings often repeat, especially the tokens of a split or global
/// match. Use the heap's bounded name cache, which is cleared on collection.
pub fn asciiPart(heap: *Heap, bytes: []const u8) HeapError!*JsString {
    return if (bytes.len <= 16) try heap.newName(bytes) else try heap.newAscii(bytes);
}

/// A string of these units.
pub fn fromUnits(heap: *Heap, part: Units) HeapError!*JsString {
    switch (part) {
        .ascii => |bytes| return try asciiPart(heap, bytes),
        .wide => |wide| {
            if (wide.len == 0 or (wide.len == 1 and wide[0] < 0x80)) {
                const byte = [1]u8{if (wide.len == 0) 0 else @intCast(wide[0])};
                return try heap.newString(byte[0..wide.len]);
            }
            const units: Units = .{ .wide = wide };
            // A pair takes four bytes, two less than its halves do.
            var len = wide.len;
            var largest: u16 = 0;
            for (wide, 0..) |unit, i| {
                largest = @max(largest, unit);
                len += @as(usize, @intFromBool(unit >= 0x80)) + @intFromBool(unit >= 0x800);
                if (isLow(unit) and i > 0 and isHigh(wide[i - 1])) len -= 2;
            }
            const bytes = try heap.newText(len);
            var i: usize = 0;
            var at: usize = 0;
            if (largest <= 0xff) {
                for (wide) |unit| {
                    if (unit < 0x80) {
                        bytes[at] = @intCast(unit);
                        at += 1;
                    } else {
                        bytes[at] = @intCast(0xc0 | (unit >> 6));
                        bytes[at + 1] = @intCast(0x80 | (unit & 63));
                        at += 2;
                    }
                }
                i = wide.len;
            }
            while (i < wide.len) {
                if (wide[i] < 0x80) {
                    bytes[at] = @intCast(wide[i]);
                    at += 1;
                    i += 1;
                    continue;
                }
                const cp = units.codePointAt(i);
                at += encode(bytes[at..], cp);
                i += if (cp > 0xFFFF) 2 else 1;
            }
            std.debug.assert(at == len);
            const s = try heap.alloc().create(JsString);
            s.* = .{ .bytes = bytes, .len = wide.len };
            return s;
        },
    }
}

/// The units from `start` to `end` of `s`.
pub fn substring(heap: *Heap, s: *JsString, start: usize, end: usize) HeapError!*JsString {
    if (start == 0 and end == s.len) return s;
    return try fromUnits(heap, (try s.units(heap)).slice(start, end));
}

pub fn fromUnit(heap: *Heap, unit: u16) HeapError!*JsString {
    if (unit < heap.chars.len) if (heap.chars[unit]) |shared| return shared;
    const s = try fromUnits(heap, .{ .wide = &.{unit} });
    if (unit < heap.chars.len) heap.chars[unit] = s;
    return s;
}

/// Both strings after each other.
///
/// Script makes long strings by adding to them again and again, so a long text gets room
/// to grow the second time that something is added to it. After that what is added goes
/// behind it, and both strings start in the same memory. Neither sees more than its own
/// length. Only the longest can be continued so; adding to another copies it.
pub fn concat(heap: *Heap, a: *JsString, b: *JsString) HeapError!*JsString {
    if (a.bytes.len == 0) return b;
    if (b.bytes.len == 0) return a;
    const high = if (b.bytes[0] == 0xED) lastHigh(a.bytes) else null;
    const second = if (high != null) decode(b.bytes).cp.? else 0;
    if (!isLow(second)) return try join(heap, &.{ a.bytes, b.bytes }, a.bytes.len + b.bytes.len, a.len + b.len);
    const bytes = try heap.newText(a.bytes.len + b.bytes.len - 2);
    const head = a.bytes.len - 3;
    @memcpy(bytes[0..head], a.bytes[0..head]);
    const n = unicode.wtf8Encode(joined(high.?, second), bytes[head..]) catch unreachable;
    @memcpy(bytes[head + n ..], b.bytes[3..]);
    const s = try heap.alloc().create(JsString);
    s.* = .{ .bytes = bytes, .len = a.len + b.len };
    return s;
}

/// The texts of some strings after each other, which are `len` bytes and `units` units. No half of a
/// pair may be next to its other half. The first can be continued as `concat` says.
pub fn join(heap: *Heap, parts: []const []const u8, len: usize, units: usize) HeapError!*JsString {
    if (len <= 16 and units == len) {
        var small: [16]u8 = undefined;
        copyParts(small[0..len], parts);
        return try asciiPart(heap, small[0..len]);
    }
    if (parts[0].len >= long) return try grown(heap, parts, len, units);
    const bytes = try heap.newText(len);
    copyParts(bytes, parts);
    const s = try heap.alloc().create(JsString);
    s.* = .{ .bytes = bytes, .len = units };
    return s;
}

fn copyParts(to: []u8, parts: []const []const u8) void {
    var at: usize = 0;
    for (parts) |part| {
        @memcpy(to[at..][0..part.len], part);
        at += part.len;
    }
}

/// Text with room behind it.
pub const Growing = struct {
    text: []u8 = "",
    used: usize = 0,
};

fn grown(heap: *Heap, parts: []const []const u8, len: usize, units: usize) HeapError!*JsString {
    const first = parts[0];
    const known = for (&heap.growing) |*growing| {
        if (growing.text.ptr == first.ptr and growing.used == first.len) break growing;
    } else null;
    if (known) |growing| if (growing.text.len >= len) {
        try heap.countObj();
        const s = try heap.alloc().create(JsString);
        copyParts(growing.text[first.len..len], parts[1..]);
        growing.used = len;
        s.* = .{ .bytes = growing.text[0..len], .len = units };
        return s;
    };
    try heap.checkText(len);
    try heap.countObj();
    // The room counts as text, so it leaves half of what the limit does.
    const left = heap.limits.max_string_bytes -| heap.string_bytes -| len;
    const text = try heap.takeText(if (known == null) len else len + @min(len, left / 2));
    const s = try heap.alloc().create(JsString);
    copyParts(text[0..len], parts);
    const entry = known orelse next: {
        defer heap.next_growing +%= 1;
        break :next &heap.growing[heap.next_growing];
    };
    entry.* = .{ .text = text, .used = len };
    s.* = .{ .bytes = text[0..len], .len = units };
    return s;
}

/// Where `needle` first is at or after `start`. `steps` counts the units looked at, in
/// each of which 16 fit the price of an element.
pub fn indexOf(text: Units, start: usize, needle: Units, steps: *usize) ?usize {
    if (needle.len() > text.len() or start > text.len() - needle.len()) return null;
    if (needle.len() == 0) return start;
    if (text == .ascii and needle == .wide) return null;
    const first = needle.at(0);
    switch (text) {
        inline else => |s| {
            const Unit = std.meta.Elem(@TypeOf(s));
            const places = s[0 .. s.len - needle.len() + 1];
            const wanted = std.math.cast(Unit, first) orelse return null;
            var i = start;
            while (std.mem.indexOfScalarPos(Unit, places, i, wanted)) |at| : (i = at + 1) {
                steps.* += at - i + 16;
                const same = if (text == .ascii and needle == .ascii)
                    std.mem.indexOfDiff(u8, text.ascii[at..][0..needle.ascii.len], needle.ascii) orelse needle.ascii.len
                else
                    commonLen(text.slice(at, at + needle.len()), needle);
                steps.* += same;
                if (same == needle.len()) return at;
            }
            steps.* += places.len - @min(i, places.len);
            return null;
        },
    }
}

/// Where `needle` last is at or before `start`.
pub fn lastIndexOf(text: Units, start: usize, needle: Units, steps: *usize) ?usize {
    if (needle.len() > text.len()) return null;
    var i = @min(start, text.len() - needle.len()) + 1;
    while (i > 0) {
        i -= 1;
        const same = commonLen(text.slice(i, i + needle.len()), needle);
        steps.* += 4 + same;
        if (same == needle.len()) return i;
    }
    return null;
}

fn commonLen(a: Units, b: Units) usize {
    switch (a) {
        inline else => |x| switch (b) {
            inline else => |y| {
                for (x, y, 0..) |p, q, i| if (p != q) return i;
                return x.len;
            },
        },
    }
}

const testing = std.testing;

fn expectText(expected: []const u8, units: usize, bytes: []const u8) !void {
    const shape = shapeOf(bytes);
    try testing.expectEqual(units, shape.units);
    try testing.expectEqual(expected.len, shape.len);
    try testing.expectEqual(!std.mem.eql(u8, expected, bytes), shape.changed);
    var buf: [128]u8 = undefined;
    writeText(buf[0..shape.len], bytes);
    try testing.expectEqualStrings(expected, buf[0..shape.len]);
    try testing.expectEqual(units, unitCount(expected));
}

test "bytes become text" {
    try expectText("plain text that is longer than one chunk", 40, "plain text that is longer than one chunk");
    try expectText("sixteen bytes on\u{e9}\u{20ac}\u{1F600}z", 21, "sixteen bytes on\u{e9}\u{20ac}\u{1F600}z");
    // Halves stay, and become one character next to each other.
    try expectText("\xED\xA0\xBDa\xED\xB8\x80", 3, "\xED\xA0\xBDa\xED\xB8\x80");
    try expectText("a\u{1F600}b", 4, "a\xED\xA0\xBD\xED\xB8\x80b");
    try expectText("\xED\xA0\xBD\u{1F600}\xED\xB8\x80", 4, "\xED\xA0\xBD\xED\xA0\xBD\xED\xB8\x80\xED\xB8\x80");
    // Everything else is replaced, piece by piece.
    const r = "\u{FFFD}";
    try expectText(r ++ "a", 2, "\xFFa");
    try expectText(r ++ r, 2, "\xC0\x80");
    try expectText(r, 1, "\xE2\x82");
    try expectText(r ++ "(" ++ r, 3, "\xE2\x28\xA1");
    try expectText(r ++ "x", 2, "\xF0\x9F\x98x");
    try expectText(r ++ r ++ r ++ r, 4, "\xF4\x90\x80\x80");
}

test "strings are ordered by units" {
    const half = "\xED\xA0\xBD"; // the first of U+1F600
    const Case = struct { []const u8, []const u8 };
    for ([_]Case{
        .{ "", "a" },
        .{ "a", "b" },
        .{ "a", "ab" },
        .{ "z", "\u{e9}" },
        .{ "\u{1F600}", "\u{E000}" },
        .{ "\u{1F600}", "\u{FFFF}" },
        .{ "\u{D7FF}", "\u{1F600}" },
        .{ "x\u{1F600}", "x\u{1F601}" },
        .{ half, "\u{1F600}" },
        .{ half ++ "a", "\u{1F600}" },
        .{ half ++ half, "\u{1F600}" },
        .{ "\u{1F600}", half ++ "\u{E000}" },
        .{ "\u{1F600}", "\xED\xB8\x80" },
        .{ "\u{e9}", "\u{ea}" },
    }) |case| {
        try testing.expectEqual(.lt, order(case[0], case[1]));
        try testing.expectEqual(.gt, order(case[1], case[0]));
        try testing.expectEqual(.eq, order(case[1], case[1]));
    }
}

test "units, parts and searches" {
    var heap = try Heap.init(testing.allocator, .{});
    defer heap.deinit();
    const s = try heap.newString("a\u{1F600}\u{e9}b");
    try testing.expectEqual(5, s.len);
    const units = try s.units(&heap);
    try testing.expectEqual(units.wide.ptr, (try s.units(&heap)).wide.ptr);
    try testing.expectEqualSlices(u16, &.{ 'a', 0xD83D, 0xDE00, 0xE9, 'b' }, units.wide);
    try testing.expectEqual(0x1F600, units.codePointAt(1));
    try testing.expectEqual(0xDE00, units.codePointAt(2));

    const head = try substring(&heap, s, 0, 2);
    const tail = try substring(&heap, s, 2, 5);
    try testing.expectEqualStrings("a\xED\xA0\xBD", head.bytes);
    try testing.expectEqualStrings("\xED\xB8\x80\u{e9}b", tail.bytes);
    try testing.expectEqualStrings(s.bytes, (try concat(&heap, head, tail)).bytes);
    try testing.expectEqual(5, (try concat(&heap, head, tail)).len);
    try testing.expectEqual(4, (try concat(&heap, head, head)).len);
    try testing.expectEqual(try heap.newString("b"), try substring(&heap, s, 4, 5));

    var steps: usize = 0;
    try testing.expectEqual(2, indexOf(units, 0, try tail.units(&heap), &steps));
    try testing.expectEqual(0, indexOf(units, 0, try head.units(&heap), &steps));
    try testing.expectEqual(4, indexOf(units, 1, .{ .ascii = "b" }, &steps));
    try testing.expectEqual(null, indexOf(.{ .ascii = "ab" }, 0, .{ .wide = &.{0xE9} }, &steps));
    try testing.expectEqual(null, indexOf(units, 5, .{ .ascii = "b" }, &steps));
    try testing.expectEqual(5, indexOf(units, 5, .{ .ascii = "" }, &steps));
    try testing.expectEqual(3, lastIndexOf(.{ .ascii = "ababab" }, 4, .{ .ascii = "b" }, &steps));
    try testing.expectEqual(null, lastIndexOf(.{ .ascii = "ab" }, 0, .{ .ascii = "b" }, &steps));

    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(testing.allocator);
    for ([_]u21{ 0xD83D, 0xDE00, 0xDE00, 'x' }) |cp| try appendCodePoint(testing.allocator, &out, cp);
    try testing.expectEqualStrings("\u{1F600}\xED\xB8\x80x", out.items);
    replaceHalves(out.items);
    try testing.expectEqualStrings("\u{1F600}\u{FFFD}x", out.items);
}

test "a search pays for what it compares in vain" {
    var steps: usize = 0;
    const text: Units = .{ .ascii = &@as([64]u8, @splat('a')) };
    try testing.expectEqual(null, indexOf(text, 0, .{ .ascii = &(@as([32]u8, @splat('a')) ++ "b".*) }, &steps));
    try testing.expect(steps >= 32 * 32 + 32 * 16);
}

test "a string that is added to again and again is not copied each time" {
    var heap = try Heap.init(testing.allocator, .{ .max_string_bytes = 2 << 20, .max_heap_objects = 1 << 20 });
    defer heap.deinit();
    var s = try heap.newString(&@as([1024]u8, @splat('-')));
    const start = s;
    for (0..100_000) |i| s = try concat(&heap, s, try heap.newString(&.{'a' + @as(u8, @intCast(i % 26))}));
    try testing.expectEqual(101_024, s.bytes.len);
    for (s.bytes[1024..], 0..) |c, i| try testing.expectEqual('a' + i % 26, c);
    try testing.expectEqual(1024, start.bytes.len);

    // Two strings that go on from the same one, one of them with itself.
    const x = try concat(&heap, s, try heap.newString("x"));
    const y = try concat(&heap, s, try heap.newString("y\u{e9}"));
    const twice = try concat(&heap, x, x);
    const z = try concat(&heap, x, try heap.newString("z"));
    try testing.expectEqualStrings("x", x.bytes[s.bytes.len..]);
    try testing.expectEqualStrings("y\u{e9}", y.bytes[s.bytes.len..]);
    try testing.expectEqualStrings(x.bytes, twice.bytes[x.bytes.len..]);
    try testing.expectEqualStrings("xz", z.bytes[s.bytes.len..]);
    try testing.expectEqual(s.len + 2, y.len);

    const half = try concat(&heap, z, try heap.newString("\xED\xA0\xBD"));
    const joint = try concat(&heap, half, try heap.newString("\xED\xB8\x80"));
    try testing.expectEqualStrings("xz\u{1F600}", joint.bytes[s.bytes.len..]);
    try testing.expectEqual(half.len + 1, joint.len);
}

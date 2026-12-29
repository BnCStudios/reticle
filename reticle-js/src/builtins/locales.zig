//! The `locales` argument of the methods that depend on a language.

const std = @import("std");
const arrays = @import("arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const ascii = std.ascii;
const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// Languages with letter case of their own: Turkish and Azeri, and Lithuanian.
pub const Language = enum { other, turkic, lithuanian };

const languages = std.StaticStringMapWithEql(Language, ascii.eqlIgnoreCase).initComptime(.{
    .{ "tr", Language.turkic },      .{ "tur", Language.turkic },
    .{ "az", Language.turkic },      .{ "aze", Language.turkic },
    .{ "azj", Language.turkic },     .{ "lt", Language.lithuanian },
    .{ "lit", Language.lithuanian },
});

/// Checks `list`, which is a tag or a list of tags, as ECMA-402 `CanonicalizeLocaleList`
/// does, and gives the language of the first tag.
pub fn requested(vm: *Vm, list: Value) Error!Language {
    if (list == .undefined) return .other;
    if (list == .string) return try checked(vm, list.string.bytes);
    const obj = try vm.toObject(list);
    var first: ?Language = null;
    const len = try arrays.lengthOf(vm, obj);
    for (0..len) |i| {
        const tag = try arrays.getIfPresent(vm, obj, i) orelse continue;
        if (tag != .string and !tag.isObjectLike()) return vm.throwJsError("TypeError", "Incorrect locale information provided");
        const language = try checked(vm, (try vm.valueToString(tag)).bytes);
        if (first == null) first = language;
    }
    return first orelse .other;
}

fn checked(vm: *Vm, tag: []const u8) Error!Language {
    try vm.chargeText(tag.len);
    if (!try isTag(vm.backing, tag)) return vm.throwJsError("RangeError", "Incorrect locale information provided");
    return languages.get(std.mem.sliceTo(tag, '-')) orelse .other;
}

const Variants = std.AutoHashMapUnmanaged([8]u8, void);

/// Whether `tag` is a `unicode_locale_id` of UTS 35 without repeated variants or extensions.
fn isTag(gpa: std.mem.Allocator, tag: []const u8) error{OutOfMemory}!bool {
    var parts: Parts = .{ .rest = std.mem.splitScalar(u8, tag, '-') };
    parts.advance();
    if (!try languageId(gpa, &parts)) return false;
    var seen: std.StaticBitSet(128) = .empty;
    while (parts.now) |single| {
        if (single.len != 1 or !ascii.isAlphanumeric(single[0])) return false;
        const kind = ascii.toLower(single[0]);
        if (seen.isSet(kind)) return false;
        seen.set(kind);
        parts.advance();
        var count: usize = 0;
        switch (kind) {
            'x' => {
                while (parts.now) |part| : (parts.advance()) {
                    if (!isWord(part, 1)) return false;
                    count += 1;
                }
            },
            'u' => {
                while (parts.within(2)) |part| : (parts.advance()) {
                    if (part.len == 2 and !ascii.isAlphabetic(part[1])) return false;
                    count += 1;
                }
            },
            't' => {
                if (parts.now) |part| {
                    if (isAlpha(part)) {
                        if (!try languageId(gpa, &parts)) return false;
                        count += 1;
                    }
                }
                while (parts.within(2)) |key| {
                    if (key.len != 2 or !ascii.isAlphabetic(key[0]) or !ascii.isDigit(key[1])) return false;
                    parts.advance();
                    if (parts.within(3) == null) return false;
                    while (parts.within(3)) |_| parts.advance();
                    count += 1;
                }
            },
            else => {
                while (parts.within(2)) |_| : (parts.advance()) count += 1;
            },
        }
        if (count == 0) return false;
    }
    return true;
}

/// Reads a language with its script, region and variants.
fn languageId(gpa: std.mem.Allocator, parts: *Parts) error{OutOfMemory}!bool {
    const language = parts.now orelse return false;
    if (!isAlpha(language) or language.len < 2 or language.len == 4 or language.len > 8) return false;
    parts.advance();
    if (parts.now) |part| if (part.len == 4 and isAlpha(part)) parts.advance();
    if (parts.now) |part| {
        if (part.len == 2 and isAlpha(part) or part.len == 3 and isDigits(part)) parts.advance();
    }
    var seen: Variants = .empty;
    defer seen.deinit(gpa);
    while (parts.within(4)) |part| : (parts.advance()) {
        if (part.len == 4 and !ascii.isDigit(part[0])) return false;
        var key: [8]u8 = @splat(0);
        _ = ascii.lowerString(&key, part);
        if ((try seen.getOrPut(gpa, key)).found_existing) return false;
    }
    return true;
}

const Parts = struct {
    rest: std.mem.SplitIterator(u8, .scalar),
    now: ?[]const u8 = null,

    fn advance(self: *Parts) void {
        self.now = self.rest.next();
    }

    /// The part at hand if it is a word of `least` to 8 letters and digits.
    fn within(self: *const Parts, least: usize) ?[]const u8 {
        const part = self.now orelse return null;
        return if (isWord(part, least)) part else null;
    }
};

fn isWord(part: []const u8, least: usize) bool {
    if (part.len < least or part.len > 8) return false;
    return for (part) |c| {
        if (!ascii.isAlphanumeric(c)) break false;
    } else true;
}

fn isAlpha(part: []const u8) bool {
    return for (part) |c| {
        if (!ascii.isAlphabetic(c)) break false;
    } else true;
}

fn isDigits(part: []const u8) bool {
    return for (part) |c| {
        if (!ascii.isDigit(c)) break false;
    } else true;
}

test "language tags" {
    const good = "de DE-latn-de sl-rozaj-biske en-1994 es-419 de-u-co-phonebk en-u-attr-kn-true-ca en-a-bb-x-u-a-1 en-t-de-latn-m0-true en-t-m0-abc-def-h1-xyz qaaaaaaa";
    var tags = std.mem.splitScalar(u8, good, ' ');
    while (tags.next()) |tag| {
        errdefer std.debug.print("{s}\n", .{tag});
        try std.testing.expect(try isTag(std.testing.allocator, tag));
    }
    const bad = " e i-klingon latn x-a zh-yue de_DE de- de--at en-gb-oed en-1994-1994 en-rozaj-ROZAJ en-u en-u-c1 en-u-ca-u-nu en-a-bb-a-cc en-t en-t-m0 en-t-de-emodeng-emodeng en-x en-419-de de-latn-latn en-a-b qaaaaaaaa d\u{e9} en-t-latn";
    tags = std.mem.splitScalar(u8, bad, ' ');
    while (tags.next()) |tag| {
        errdefer std.debug.print("{s}\n", .{tag});
        try std.testing.expect(!try isTag(std.testing.allocator, tag));
    }
}

//! What `\p{…}` stands for.

const std = @import("std");
const emoji = @import("../unicode/emoji.zig");
const identifiers = @import("../unicode/identifiers.zig");
const properties = @import("../unicode/properties.zig");
const sets = @import("sets.zig");
const unicode = @import("../unicode.zig");

const Builder = sets.Builder;
const Error = sets.Error;

/// Add the characters that `\p{name}` or `\p{name=wanted}` stands for to an empty set,
/// in order. False when there is no such property of characters. Names have to
/// be written exactly as Unicode does.
pub fn addCharacters(set: *Builder, name: []const u8, wanted: ?[]const u8) Error!bool {
    if (wanted) |text| {
        if (is(name, "General_Category", "gc")) return try addCategory(set, text);
        const extended = is(name, "Script_Extensions", "scx");
        if (!extended and !is(name, "Script", "sc")) return false;
        return try addScript(set, text, extended);
    }
    if (try addCategory(set, name)) return true;
    for (properties.binary) |p| {
        if (!is(name, p.name, p.short)) continue;
        try addText(set, p.set);
        return true;
    }
    if (std.mem.eql(u8, name, "Any")) {
        try set.add(0, sets.last_code);
    } else if (std.mem.eql(u8, name, "ASCII")) {
        try set.add(0, 0x7F);
    } else if (std.mem.eql(u8, name, "Assigned")) {
        _ = try addCategory(set, "Cn");
        try set.complement();
    } else if (is(name, "ID_Start", "IDS")) {
        try set.addAll(&.{ .{ .lo = 'A', .hi = 'Z' }, .{ .lo = 'a', .hi = 'z' } });
        try addPairs(set, &identifiers.start);
    } else if (is(name, "ID_Continue", "IDC")) {
        try set.addAll(&sets.word);
        try addPairs(set, &identifiers.start);
        try addPairs(set, &identifiers.only_continue);
        set.normalize();
    } else return false;
    return true;
}

fn is(name: []const u8, long: []const u8, short: []const u8) bool {
    return name.len > 0 and (std.mem.eql(u8, name, long) or std.mem.eql(u8, name, short));
}

fn addText(set: *Builder, text: []const u8) Error!void {
    if (set.stays_empty) return;
    var ranges: unicode.RangeReader = .{ .text = text };
    while (ranges.next()) |r| try set.add(r[0], r[1]);
}

fn addPairs(set: *Builder, pairs: []const [2]u21) Error!void {
    for (pairs) |r| try set.add(r[0], r[1]);
}

fn addCategory(set: *Builder, name: []const u8) Error!bool {
    for (properties.categories) |c| {
        if (!is(name, c.name, c.short) and !is(name, c.other, "")) continue;
        try addText(set, c.set);
        return true;
    }
    return false;
}

fn addScript(set: *Builder, name: []const u8, extended: bool) Error!bool {
    if (is(name, "Unknown", "Zzzz")) {
        for ([_][]const u8{ "Cn", "Co", "Cs" }) |category| _ = try addCategory(set, category);
        set.normalize();
        return true;
    }
    const script = for (properties.scripts) |s| {
        if (is(name, s.name, s.short) or is(name, s.other, "")) break s;
    } else return false;
    try addText(set, script.set);
    if (extended) {
        var less: Builder = .{ .allocator = set.allocator };
        defer less.ranges.deinit(set.allocator);
        try addText(&less, script.less);
        try set.subtract(less.ranges.items);
        try addText(set, script.more);
        set.normalize();
    }
    return true;
}

const SequenceKind = enum { Basic_Emoji, Emoji_Keycap_Sequence, RGI_Emoji_Modifier_Sequence, RGI_Emoji_Flag_Sequence, RGI_Emoji_Tag_Sequence, RGI_Emoji_ZWJ_Sequence };

/// Give the characters and strings of a property of strings to `out`, which has
/// `addChars([]const Range)` and `addString([]const u21)`. False when there is none
/// of this name.
pub fn addStrings(allocator: std.mem.Allocator, out: anytype, name: []const u8) !bool {
    if (std.mem.eql(u8, name, "RGI_Emoji")) {
        for (std.enums.values(SequenceKind)) |kind| try addSequences(allocator, out, kind);
        return true;
    }
    const kind = std.meta.stringToEnum(SequenceKind, name) orelse return false;
    try addSequences(allocator, out, kind);
    return true;
}

const selector = 0xFE0F;
const joiner = 0x200D;
const first_tone = 0x1F3FB;
const first_flag_letter = 0x1F1E6;

fn addSequences(allocator: std.mem.Allocator, out: anytype, kind: SequenceKind) !void {
    switch (kind) {
        .Basic_Emoji => {
            var set: Builder = .{ .allocator = allocator };
            defer set.ranges.deinit(allocator);
            _ = try addCharacters(&set, "Emoji_Presentation", null);
            try set.subtract(&.{.{ .lo = first_flag_letter, .hi = first_flag_letter + 25 }});
            try out.addChars(set.ranges.items);
            var ranges: unicode.RangeReader = .{ .text = emoji.with_selector };
            while (ranges.next()) |r| for (r[0]..r[1] + 1) |c| try out.addString(&.{ @intCast(c), selector });
        },
        .Emoji_Keycap_Sequence => for (emoji.keycaps) |c| try out.addString(&.{ c, selector, 0x20E3 }),
        .RGI_Emoji_Modifier_Sequence => {
            var set: Builder = .{ .allocator = allocator };
            defer set.ranges.deinit(allocator);
            _ = try addCharacters(&set, "Emoji_Modifier_Base", null);
            for (set.ranges.items) |r| for (r.lo..@as(u32, r.hi) + 1) |c| {
                if (c == 0x1F46A) continue;
                for (0..5) |tone| try out.addString(&.{ @intCast(c), @intCast(first_tone + tone) });
            };
        },
        .RGI_Emoji_Flag_Sequence => {
            var flags = std.mem.tokenizeAny(u8, emoji.flags, " \n");
            while (flags.next()) |f| try out.addString(&.{ first_flag_letter + @as(u21, f[0] - 'A'), first_flag_letter + @as(u21, f[1] - 'A') });
        },
        .RGI_Emoji_Tag_Sequence => {
            var tags = std.mem.tokenizeScalar(u8, emoji.tags, ' ');
            while (tags.next()) |tag| {
                var codes: [16]u21 = undefined;
                codes[0] = 0x1F3F4;
                for (tag, codes[1..][0..tag.len]) |c, *code| code.* = 0xE0000 + @as(u21, c);
                codes[tag.len + 1] = 0xE007F;
                try out.addString(codes[0 .. tag.len + 2]);
            }
        },
        .RGI_Emoji_ZWJ_Sequence => {
            var lines = std.mem.tokenizeScalar(u8, emoji.joined, '\n');
            while (lines.next()) |line| try addJoined(out, line);
        },
    }
}

fn addJoined(out: anytype, line: []const u8) !void {
    const has_tone = std.mem.indexOfScalar(u8, line, '*') != null;
    const second = std.mem.lastIndexOfAny(u8, line, "*~");
    const has_second = has_tone and second.? != std.mem.indexOfScalar(u8, line, '*').?;
    const differs = has_second and line[second.?] == '~';
    for (0..if (has_tone) 5 else 1) |tone| for (0..if (has_second) 5 else 1) |other| {
        if (differs and tone == other) continue;
        var codes: [16]u21 = undefined;
        var len: usize = 0;
        var is_first = true;
        var parts = std.mem.tokenizeScalar(u8, line, ' ');
        while (parts.next()) |part| : (len += 1) {
            codes[len] = switch (part[0]) {
                '+' => joiner,
                '*', '~' => @intCast(first_tone + if (is_first) tone else other),
                else => std.fmt.parseInt(u21, part, 16) catch unreachable,
            };
            if (part[0] == '*') is_first = false;
        }
        try out.addString(codes[0..len]);
    };
}

fn countOf(name: []const u8, wanted: ?[]const u8) !usize {
    var set: Builder = .{ .allocator = std.testing.allocator };
    defer set.ranges.deinit(std.testing.allocator);
    if (!try addCharacters(&set, name, wanted)) return error.NoProperty;
    var count: usize = 0;
    var next: u32 = 0;
    for (set.ranges.items) |r| {
        try std.testing.expect(r.lo >= next and r.hi >= r.lo);
        next = @as(u32, r.hi) + 1;
        count += next - r.lo;
    }
    return count;
}

test "every property has a sorted set" {
    for (properties.categories) |c| try std.testing.expect(try countOf("gc", c.name) == try countOf(c.short, null) and try countOf(c.short, null) > 0);
    var all: usize = try countOf("sc", "Zzzz");
    for (properties.scripts) |s| {
        all += try countOf("Script", s.name);
        _ = try countOf("scx", s.short);
    }
    try std.testing.expectEqual(0x110000, all);
    all = 0;
    for (properties.categories) |c| if (c.short.len == 2 and c.short[1] != 'C') {
        all += try countOf(c.short, null);
    };
    try std.testing.expectEqual(0x110000, all);
    for (properties.binary) |p| try std.testing.expect(try countOf(p.name, null) > 0);
    try std.testing.expectEqual(0x110000, try countOf("Assigned", null) + try countOf("Cn", null));
    try std.testing.expect(try countOf("ID_Continue", null) >= try countOf("XID_Continue", null));
    try std.testing.expectError(error.NoProperty, countOf("lu", null));
    try std.testing.expectError(error.NoProperty, countOf("", null));
    try std.testing.expectError(error.NoProperty, countOf("sc", ""));
    try std.testing.expectError(error.NoProperty, countOf("Script", null));
}

test "every sequence that is one emoji" {
    const Counter = struct {
        chars: usize = 0,
        strings: std.AutoHashMapUnmanaged([16]u21, void) = .empty,

        fn addChars(self: *@This(), ranges: []const sets.Range) !void {
            for (ranges) |r| self.chars += r.hi - r.lo + 1;
        }

        fn addString(self: *@This(), codes: []const u21) !void {
            var key: [16]u21 = @splat(0);
            @memcpy(key[0..codes.len], codes);
            // None comes twice.
            if ((try self.strings.getOrPut(std.testing.allocator, key)).found_existing) return error.TestUnexpectedResult;
        }
    };
    // The totals that the files name.
    for ([_]struct { []const u8, usize }{
        .{ "Basic_Emoji", 1400 },                           .{ "Emoji_Keycap_Sequence", 12 }, .{ "RGI_Emoji_Modifier_Sequence", 665 },
        .{ "RGI_Emoji_Flag_Sequence", 259 },                .{ "RGI_Emoji_Tag_Sequence", 3 }, .{ "RGI_Emoji_ZWJ_Sequence", 1614 },
        .{ "RGI_Emoji", 1400 + 12 + 665 + 259 + 3 + 1614 },
    }) |case| {
        var counter: Counter = .{};
        defer counter.strings.deinit(std.testing.allocator);
        try std.testing.expect(try addStrings(std.testing.allocator, &counter, case[0]));
        try std.testing.expectEqual(case[1], counter.chars + counter.strings.count());
    }
}

//! Reference tests: which pages have to look alike, and whether they do.

const std = @import("std");

pub const viewport = [2]u32{ 800, 600 };

pub const Range = struct { min: u32 = 0, max: u32 = 0 };

/// How far the pages may differ, from `<meta name=fuzzy>`.
pub const Fuzzy = struct {
    /// The largest difference of a colour channel.
    channel: Range = .{},
    /// The number of pixels that differ.
    pixels: Range = .{},
};

pub const Relation = enum { match, mismatch };

pub const Reference = struct {
    url: []const u8,
    relation: Relation,
    fuzzy: Fuzzy = .{},
    /// References of the reference, which it has to satisfy itself.
    references: []const Reference = &.{},
};

/// Reads the content after the URL: `maxDifference=0-2;totalPixels=0-100`, or
/// the two ranges alone in this order.
pub fn parseFuzzy(text: []const u8) error{MalformedFuzzy}!Fuzzy {
    var ranges: [2]?Range = @splat(null);
    var unnamed: [2]?Range = @splat(null);
    var parts = std.mem.splitScalar(u8, text, ';');
    var count: usize = 0;
    var unnamed_count: usize = 0;
    while (parts.next()) |part| : (count += 1) {
        if (count == 2) return error.MalformedFuzzy;
        if (std.mem.indexOfScalar(u8, part, '=')) |mark| {
            const name = std.mem.trim(u8, part[0..mark], " \t\r\n");
            const slot = if (std.mem.eql(u8, name, "maxDifference")) &ranges[0] else if (std.mem.eql(u8, name, "totalPixels")) &ranges[1] else return error.MalformedFuzzy;
            if (slot.* != null) return error.MalformedFuzzy;
            slot.* = try parseRange(part[mark + 1 ..]);
        } else {
            unnamed[unnamed_count] = try parseRange(part);
            unnamed_count += 1;
        }
    }
    if (count != 2) return error.MalformedFuzzy;
    var used: usize = 0;
    for (&ranges) |*range| if (range.* == null) {
        range.* = unnamed[used] orelse return error.MalformedFuzzy;
        used += 1;
    };
    return .{ .channel = ranges[0].?, .pixels = ranges[1].? };
}

fn parseRange(text: []const u8) error{MalformedFuzzy}!Range {
    const mark = std.mem.indexOfScalar(u8, text, '-');
    const min = try parseNumber(text[0 .. mark orelse text.len]);
    return .{ .min = min, .max = if (mark) |m| try parseNumber(text[m + 1 ..]) else min };
}

fn parseNumber(text: []const u8) error{MalformedFuzzy}!u32 {
    return std.fmt.parseInt(u32, std.mem.trim(u8, text, " \t\r\n"), 10) catch error.MalformedFuzzy;
}

pub const Difference = struct {
    channel: u32 = 0,
    pixels: u32 = 0,

    /// Upstream also accepts identical pages whenever a range starts at zero.
    pub fn within(self: Difference, fuzzy: Fuzzy) bool {
        if (self.pixels == 0 and (fuzzy.pixels.min == 0 or fuzzy.channel.min == 0)) return true;
        return self.channel >= fuzzy.channel.min and self.channel <= fuzzy.channel.max and
            self.pixels >= fuzzy.pixels.min and self.pixels <= fuzzy.pixels.max;
    }
};

/// Both pictures are RGBA of the same size. Alpha is not compared.
pub fn compare(a: []const u8, b: []const u8) error{SizeMismatch}!Difference {
    if (a.len != b.len or a.len % 4 != 0) return error.SizeMismatch;
    var out: Difference = .{};
    var i: usize = 0;
    while (i < a.len) : (i += 4) {
        var largest: u32 = 0;
        for (a[i..][0..3], b[i..][0..3]) |x, y| largest = @max(largest, if (x > y) x - y else y - x);
        out.pixels += @intFromBool(largest > 0);
        out.channel = @max(out.channel, largest);
    }
    return out;
}

/// Whether every pixel has the same colour, so that the page shows nothing.
pub fn isPlain(pixels: []const u8) bool {
    var i: usize = 4;
    while (i < pixels.len) : (i += 4) if (!std.mem.eql(u8, pixels[0..3], pixels[i..][0..3])) return false;
    return true;
}

pub const Judgement = struct { pass: bool, reason: []const u8 = "" };

/// Passes if at least one `match` reference looks like `page`, unless there is
/// none, and every `mismatch` reference looks different. `shots.take(url)`
/// returns the pixels of a page.
pub fn judge(arena: std.mem.Allocator, page: []const u8, references: []const Reference, shots: anytype) !Judgement {
    var wants_match = false;
    var matched = false;
    var reason: []const u8 = "";
    for (references) |reference| {
        const other = try shots.take(reference.url);
        const difference = try compare(page, other);
        const equal = difference.within(reference.fuzzy);
        var pass = equal == (reference.relation == .match);
        if (!pass) {
            reason = if (reference.relation == .mismatch)
                try std.fmt.allocPrint(arena, "looks like {s}", .{reference.url})
            else
                try std.fmt.allocPrint(arena, "differs from {s} in {d} pixels by up to {d}", .{ reference.url, difference.pixels, difference.channel });
        } else if (reference.references.len > 0) {
            const inner = try judge(arena, other, reference.references, shots);
            pass = inner.pass;
            if (!pass) reason = try std.fmt.allocPrint(arena, "{s}: {s}", .{ reference.url, inner.reason });
        }
        switch (reference.relation) {
            .match => {
                wants_match = true;
                matched = matched or pass;
            },
            .mismatch => if (!pass) return .{ .pass = false, .reason = reason },
        }
    }
    return if (wants_match and !matched) .{ .pass = false, .reason = reason } else .{ .pass = true };
}

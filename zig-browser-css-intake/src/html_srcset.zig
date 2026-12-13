//! HTML §4.8.4.3.10. A source set borrows an already-decoded attribute.
//! It confers no permission to resolve or request any URL. Recovery is for
//! ordinary selection only; a recorder can reject the entire unclean set.
const std = @import("std");

pub const max_bytes = 2048;
pub const max_candidates = 16;
const spaces = " \t\n\r\x0c";

pub const Candidate = struct {
    url: []const u8,
    width: ?u32 = null,
    height: ?u32 = null,
    density: ?f32 = null,
    // Strict capture profiles additionally bound the *authored* integers.
    width_digits: usize = 0,
    height_digits: usize = 0,

    fn add(self: *Candidate, token: []const u8) bool {
        if (token.len < 2) return false;
        const value = token[0 .. token.len - 1];
        switch (token[token.len - 1]) {
            'w' => {
                if (self.width != null or self.density != null) return false;
                self.width = dimension(value) orelse return false;
                self.width_digits = value.len;
            },
            'h' => {
                if (self.height != null or self.density != null) return false;
                self.height = dimension(value) orelse return false;
                self.height_digits = value.len;
            },
            'x' => {
                if (self.density != null or self.width != null or self.height != null) return false;
                self.density = nonNegativeNumber(value) orelse return false;
            },
            else => return false,
        }
        return true;
    }
};

fn dimension(input: []const u8) ?u32 {
    if (input.len == 0) return null;
    for (input) |c| if (!std.ascii.isDigit(c)) return null;
    const n = std.fmt.parseInt(u31, input, 10) catch return null;
    return if (n > 0) n else null;
}

fn digits(input: []const u8, offset: *usize) bool {
    const start = offset.*;
    while (offset.* < input.len and std.ascii.isDigit(input[offset.*])) offset.* += 1;
    return offset.* != start;
}

/// HTML's number grammar is narrower than parseFloat: no leading '+',
/// trailing decimal point, hex strings, separators, infinities or NaN.
pub fn nonNegativeNumber(s: []const u8) ?f32 {
    var at: usize = @intFromBool(s.len != 0 and s[0] == '-');
    const integer = digits(s, &at);
    if (at < s.len and s[at] == '.') {
        at += 1;
        if (!digits(s, &at)) return null;
    } else if (!integer) return null;
    if (at < s.len and (s[at] == 'e' or s[at] == 'E')) {
        at += 1;
        if (at < s.len and (s[at] == '-' or s[at] == '+')) at += 1;
        if (!digits(s, &at)) return null;
    }
    if (at != s.len) return null;
    const number = std.fmt.parseFloat(f32, s) catch return null;
    return if (std.math.isFinite(number) and number >= 0) number else null;
}

fn space(byte: u8) bool {
    return std.mem.indexOfScalar(u8, spaces, byte) != null;
}

pub const Set = struct {
    entries: [max_candidates]Candidate = undefined,
    count: usize = 0,
    discarded: usize = 0,
    extra_comma: bool = false,
    has_width: bool = false,

    pub fn items(self: *const Set) []const Candidate {
        return self.entries[0..self.count];
    }

    /// Initial selection with no cache, no intervening resize and no
    /// network preferences. First authored candidate wins equal densities.
    pub fn select(self: *const Set, src: ?[]const u8, source_px: f32, dpr: f32) ?Choice {
        std.debug.assert(source_px >= 0 and dpr > 0);
        var winner: ?Choice = null;
        for (self.items()) |item| {
            const scale = if (item.width) |width| (if (source_px == 0) std.math.inf(f32) else @as(f32, @floatFromInt(width)) / source_px) else item.density orelse 1;
            consider(&winner, .{ .url = item.url, .density = scale }, dpr);
        }
        if (!self.has_width) {
            // This implicit 1x is last, so it cannot override authored 1x.
            const fallback = std.mem.trim(u8, src orelse "", spaces);
            if (fallback.len != 0) consider(&winner, .{ .url = fallback, .density = 1 }, dpr);
        }
        return winner;
    }
};

pub const Choice = struct { url: []const u8, density: f32 };

fn consider(best: *?Choice, entry: Choice, dpr: f32) void {
    if (best.*) |old| {
        if (old.density >= dpr) {
            if (entry.density < dpr or entry.density >= old.density) return;
        } else if (entry.density <= old.density) return;
    }
    best.* = entry;
}

/// Consume up to a descriptor separator but never split commas in a URL
/// or parentheses. Descend into parentheses only once; the first ')' exits.
fn descriptor(input: []const u8, pos: *usize) []const u8 {
    const start = pos.*;
    var parens = false;
    while (pos.* < input.len) : (pos.* += 1) {
        const c = input[pos.*];
        if (parens) {
            if (c == ')') parens = false;
        } else if (c == '(') {
            parens = true;
        } else if (space(c) or c == ',') break;
    }
    return input[start..pos.*];
}

pub fn parse(input: []const u8) error{SourceSetLimit}!Set {
    if (input.len > max_bytes) return error.SourceSetLimit;
    var set: Set = .{};
    var i: usize = 0;
    while (i < input.len) {
        while (i < input.len and (space(input[i]) or input[i] == ',')) : (i += 1) {
            if (input[i] == ',') set.extra_comma = true;
        }
        if (i == input.len) break;
        if (set.count + set.discarded == max_candidates) return error.SourceSetLimit;
        const start = i;
        while (i < input.len and !space(input[i])) i += 1;
        const raw = input[start..i];
        var candidate: Candidate = .{ .url = std.mem.trimEnd(u8, raw, ",") };
        var valid = true;
        if (candidate.url.len != raw.len) {
            if (raw.len - candidate.url.len > 1) set.extra_comma = true;
        } else {
            while (i < input.len) {
                if (space(input[i])) {
                    i += 1;
                    continue;
                }
                if (input[i] == ',') {
                    i += 1;
                    if (std.mem.trimStart(u8, input[i..], spaces).len == 0) set.extra_comma = true;
                    break;
                }
                const part = descriptor(input, &i);
                if (valid and !candidate.add(part)) valid = false;
            }
        }
        if (!valid or (candidate.height != null and candidate.width == null)) {
            set.discarded += 1;
            continue;
        }
        set.has_width = set.has_width or candidate.width != null;
        set.entries[set.count] = candidate;
        set.count += 1;
    }
    return set;
}

test "URL commas, descriptor states and candidate-local recovery" {
    const set = try parse(", data:,a ( (, data:,ignored 1x, ), data:,b 1h 2w, data:,c, data:,d 3h");
    try std.testing.expect(set.extra_comma and set.has_width);
    try std.testing.expectEqual(2, set.count);
    try std.testing.expectEqual(2, set.discarded);
    try std.testing.expectEqualStrings("data:,b", set.items()[0].url);
    try std.testing.expectEqualStrings("data:,c", set.items()[1].url);
    try std.testing.expectEqual(1, set.items()[0].height.?);
}

test "descriptor grammar refuses unfinished, mixed and duplicate units" {
    for ([_][]const u8{ "1w 0h", "0w", "2h", "1x 1x", "2w 1x", "1.x", "1e+x", "+1x", "-1x", "NaNx", "0x1w", "1\x0bx" }) |part| {
        var buf: [100]u8 = undefined;
        const set = try parse(try std.fmt.bufPrint(&buf, "a {s}, better 1x", .{part}));
        try std.testing.expectEqual(1, set.discarded);
        try std.testing.expectEqualStrings("better", set.select(null, 800, 1).?.url);
    }
    const zero = try parse("a -0x, b .5e1x, c 1E-2x");
    try std.testing.expectEqual(3, zero.count);
    try std.testing.expectEqual(0, zero.items()[0].density.?);
    try std.testing.expectEqual(5, zero.items()[1].density.?);
}

test "initial policy is stable on unsorted input, width and default source" {
    const set = try parse("double 2x, regular, alternate 1x, wide 1600w, tiny 200w");
    try std.testing.expectEqualStrings("regular", set.select("unused", 800, 1).?.url);
    try std.testing.expectEqualStrings("double", set.select("unused", 800, 1.5).?.url);
    try std.testing.expectEqualStrings("wide", set.select("unused", 400, 5).?.url);
    const narrow = try parse("a 10w");
    try std.testing.expectEqualStrings("a", narrow.select("unused", 500, 1).?.url);
    const density = try parse("large 2x");
    try std.testing.expectEqualStrings("regular", density.select(" regular ", 800, 1).?.url);
}

test "never select a silently truncated candidate list" {
    for ([_][]const u8{ "a 1x,", "a bad," }) |entry| {
        var buf: [128]u8 = undefined;
        var n: usize = 0;
        for (0..max_candidates + 1) |_| {
            @memcpy(buf[n..][0..entry.len], entry);
            n += entry.len;
        }
        try std.testing.expectError(error.SourceSetLimit, parse(buf[0..n]));
    }
    const large: [max_bytes + 1]u8 = @splat('a');
    try std.testing.expectError(error.SourceSetLimit, parse(&large));
}

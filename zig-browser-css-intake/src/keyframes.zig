//! Bounded CSS Animations Level 1 keyframe *definition* parser.
//! Values, property-specific cascade, easing and playback belong downstream.
const std = @import("std");

pub const Error = error{ InvalidKeyframes, UnsupportedKeyframes, KeyframesLimit };
pub const max_frames = 128;
pub const max_source_bytes = 256 * 1024;
const spaces = " \t\r\n\x0c";

pub const Frame = struct {
    /// Fraction in [0,1]; duplicates remain in original order.
    offset: f64,
    /// Raw declaration list. No claims about value support or `!important`.
    declarations: []const u8,
};

pub const Bracket = struct { lower: ?f64 = null, upper: ?f64 = null };

pub const Keyframes = struct {
    name: []const u8,
    storage: [max_frames]Frame = undefined,
    len: usize = 0,

    pub fn frames(self: *const Keyframes) []const Frame {
        return self.storage[0..self.len];
    }

    /// Find surrounding authored offsets only, not computed-property endpoints.
    /// Duplicates can be recovered in source order with frames().
    pub fn bracket(self: *const Keyframes, progress: f64) Error!Bracket {
        if (!std.math.isFinite(progress)) return error.InvalidKeyframes;
        const sample = std.math.clamp(progress, 0, 1);
        var result: Bracket = .{};
        for (self.frames()) |frame| {
            if (frame.offset <= sample and (result.lower == null or frame.offset > result.lower.?))
                result.lower = frame.offset;
            if (frame.offset >= sample and (result.upper == null or frame.offset < result.upper.?))
                result.upper = frame.offset;
        }
        return result;
    }
};

fn skipTrivia(source: []const u8, i: *usize) Error!void {
    while (i.* < source.len) {
        if (std.mem.indexOfScalar(u8, spaces, source[i.*]) != null) {
            i.* += 1;
        } else if (std.mem.startsWith(u8, source[i.*..], "/*")) {
            const n = std.mem.indexOf(u8, source[i.* + 2 ..], "*/") orelse return error.InvalidKeyframes;
            i.* += 2 + n + 2;
        } else return;
    }
}

fn readName(prelude: []const u8) Error![]const u8 {
    var i: usize = 0;
    try skipTrivia(prelude, &i);
    if (i == prelude.len) return error.InvalidKeyframes;
    const start = i;
    const quote = prelude[i];
    const name = if (quote == '\'' or quote == '"') blk: {
        i += 1;
        while (i < prelude.len and prelude[i] != quote) : (i += 1) {
            if (prelude[i] == '\\') return error.UnsupportedKeyframes;
            if (prelude[i] == '\n' or prelude[i] == '\r' or prelude[i] == '\x0c' or prelude[i] == 0)
                return error.InvalidKeyframes;
        }
        if (i == prelude.len) return error.InvalidKeyframes;
        const inner = prelude[start + 1 .. i];
        i += 1;
        break :blk inner;
    } else blk: {
        if (prelude[i] == '-') i += 1;
        if (i == prelude.len) return error.InvalidKeyframes;
        if (prelude[i] == '\\') return error.UnsupportedKeyframes;
        if (prelude[i] != '-' and !identStart(prelude[i])) return error.InvalidKeyframes;
        if (i == start and prelude[i] == '-') return error.InvalidKeyframes;
        i += 1;
        while (i < prelude.len and (identStart(prelude[i]) or std.ascii.isDigit(prelude[i]) or prelude[i] == '-')) : (i += 1) {}
        if (i < prelude.len and prelude[i] == '\\') return error.UnsupportedKeyframes;
        const ident = prelude[start..i];
        for ([_][]const u8{ "none", "initial", "inherit", "unset", "revert", "revert-layer", "default" }) |reserved| {
            if (std.ascii.eqlIgnoreCase(ident, reserved)) return error.InvalidKeyframes;
        }
        break :blk ident;
    };
    try skipTrivia(prelude, &i);
    if (i != prelude.len or !std.unicode.utf8ValidateSlice(name)) return error.InvalidKeyframes;
    return name;
}

fn identStart(ch: u8) bool {
    return std.ascii.isAlphabetic(ch) or ch == '_' or ch >= 0x80;
}

fn selectorOffset(raw: []const u8) Error!?f64 {
    var rest: usize = 0;
    try skipTrivia(raw, &rest);
    const start = rest;
    for ([_][]const u8{ "calc(", "min(", "max(", "clamp(" }) |math| {
        if (raw.len - start >= math.len and std.ascii.eqlIgnoreCase(raw[start..][0..math.len], math))
            return error.UnsupportedKeyframes;
    }
    while (rest < raw.len and std.mem.indexOfScalar(u8, spaces, raw[rest]) == null and !std.mem.startsWith(u8, raw[rest..], "/*")) : (rest += 1) {}
    const token = raw[start..rest];
    try skipTrivia(raw, &rest);
    if (rest < raw.len) {
        // Scroll Animations extends Level 1 with named timeline offsets.
        // Never misreport those as ordinary invalid CSS.
        for ([_][]const u8{ "cover", "contain", "entry", "exit", "entry-crossing", "exit-crossing" }) |range_name| {
            if (std.ascii.eqlIgnoreCase(token, range_name)) return error.UnsupportedKeyframes;
        }
        return null;
    }
    if (token.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(token, "from")) return 0;
    if (std.ascii.eqlIgnoreCase(token, "to")) return 1;
    if (std.mem.indexOfScalar(u8, token, '\\') != null) return error.UnsupportedKeyframes;
    if (token.len < 2 or token[token.len - 1] != '%') return null;
    const number = token[0 .. token.len - 1];
    var i: usize = 0;
    if (number[0] == '+' or number[0] == '-') i += 1;
    const whole = i;
    while (i < number.len and std.ascii.isDigit(number[i])) : (i += 1) {}
    const digits_before = i - whole;
    var digits_after: usize = 0;
    if (i + 1 < number.len and number[i] == '.' and std.ascii.isDigit(number[i + 1])) {
        i += 1;
        const fraction = i;
        while (i < number.len and std.ascii.isDigit(number[i])) : (i += 1) {}
        digits_after = i - fraction;
    }
    if (digits_before + digits_after == 0) return null;
    if (i < number.len and (number[i] == 'e' or number[i] == 'E')) {
        i += 1;
        if (i < number.len and (number[i] == '+' or number[i] == '-')) i += 1;
        const exponent = i;
        while (i < number.len and std.ascii.isDigit(number[i])) : (i += 1) {}
        if (exponent == i) return null;
    }
    if (i != number.len) return null;
    const value = std.fmt.parseFloat(f64, number) catch return null;
    return if (std.math.isFinite(value) and value >= 0 and value <= 100) @as(f64, if (value == 0) 0 else value / 100) else null;
}

/// Return the outer block closer. Inner grouping, strings and comments are
/// preserved unmodified, including braces in custom-property values.
fn blockEnd(source: []const u8, open: usize) Error!usize {
    var stack: [64]u8 = undefined;
    stack[0] = '}';
    var len: usize = 1;
    var i = open + 1;
    var quote: ?u8 = null;
    while (i < source.len) : (i += 1) {
        const ch = source[i];
        if (quote) |q| {
            if (ch == '\\') {
                i += 1;
                if (i + 1 < source.len and source[i] == '\r' and source[i + 1] == '\n') i += 1;
            } else if (ch == q) {
                quote = null;
            } else if (ch == '\n' or ch == '\r' or ch == '\x0c') return error.InvalidKeyframes;
            continue;
        }
        if (std.mem.startsWith(u8, source[i..], "/*")) {
            try skipTrivia(source, &i);
            i -= 1;
            continue;
        }
        switch (ch) {
            '\'', '"' => quote = ch,
            '\\' => i += 1,
            '{', '(', '[' => {
                if (len == stack.len) return error.KeyframesLimit;
                stack[len] = switch (ch) {
                    '{' => '}',
                    '(' => ')',
                    '[' => ']',
                    else => unreachable,
                };
                len += 1;
            },
            '}', ')', ']' => {
                if (stack[len - 1] != ch) return error.InvalidKeyframes;
                len -= 1;
                if (len == 0) return i;
            },
            else => {},
        }
    }
    return error.InvalidKeyframes;
}

/// prelude excludes @keyframes and its opening brace. body excludes both
/// outer braces. The parsed data borrows from both slices.
pub fn parse(prelude: []const u8, body: []const u8) Error!Keyframes {
    if (prelude.len > 1024 or body.len > max_source_bytes) return error.KeyframesLimit;
    var result: Keyframes = .{ .name = try readName(prelude) };
    var i: usize = 0;
    while (true) {
        try skipTrivia(body, &i);
        if (i == body.len) return result;
        const start = i;
        while (i < body.len and body[i] != '{') {
            if (body[i] == '}' or body[i] == '\'' or body[i] == '"') return error.InvalidKeyframes;
            if (std.mem.startsWith(u8, body[i..], "/*")) {
                try skipTrivia(body, &i);
            } else i += 1;
        }
        if (i == body.len) return error.InvalidKeyframes;
        const stop = try blockEnd(body, i);
        const declarations = body[i + 1 .. stop];
        const committed = result.len;
        var selector_start = start;
        var selector_end = start;
        var invalid = false;
        while (selector_end <= i) {
            if (selector_end == i or body[selector_end] == ',') {
                if (try selectorOffset(body[selector_start..selector_end])) |offset| {
                    if (result.len == result.storage.len) return error.KeyframesLimit;
                    result.storage[result.len] = .{ .offset = offset, .declarations = declarations };
                    result.len += 1;
                } else invalid = true;
                selector_start = selector_end + 1;
                selector_end += 1;
            } else if (std.mem.startsWith(u8, body[selector_end..i], "/*")) {
                const n = std.mem.indexOf(u8, body[selector_end + 2 .. i], "*/") orelse return error.InvalidKeyframes;
                selector_end += 2 + n + 2;
            } else selector_end += 1;
        }
        // One invalid selector invalidates the selector list, not its siblings.
        if (invalid) result.len = committed;
        i = stop + 1;
    }
}

test "selector list order, authored bracket, duplicates and implicit bounds" {
    const k = try parse("  /*before*/ Boot_One /*after*/", "TO,25%, /*,{}*/ from {x: a} 25% {x:b} .5e2%{--y: {v:'}'};}");
    try std.testing.expectEqualStrings("Boot_One", k.name);
    try std.testing.expectEqual(@as(usize, 5), k.frames().len);
    try std.testing.expectEqual(@as(f64, 0.25), k.frames()[1].offset);
    try std.testing.expectEqualStrings("x:b", k.frames()[3].declarations);
    try std.testing.expectEqualStrings("--y: {v:'}'};", k.frames()[4].declarations);
    try std.testing.expectEqual(Bracket{ .lower = 0.25, .upper = 0.5 }, try k.bracket(0.4));
    try std.testing.expectEqual(Bracket{ .lower = 0.25, .upper = 0.25 }, try k.bracket(0.25));
    try std.testing.expectEqual(Bracket{ .lower = 1, .upper = 1 }, try k.bracket(2));
    try std.testing.expectError(error.InvalidKeyframes, k.bracket(std.math.nan(f64)));
    const middle = try parse("'none'", "50%{opacity:.5}");
    try std.testing.expectEqual(Bracket{ .lower = null, .upper = 0.5 }, try middle.bracket(-1));
}

test "invalid selectors remove entire block; supported and malformed names" {
    const k = try parse("name", "0{a:b} -1%{a:b} 101%{a:b} from, 101%{a:b} 25.%{a:b} 2/*...*/%{a:b} 20%,{a:b} +100%{opacity:1}");
    try std.testing.expectEqual(@as(usize, 1), k.frames().len);
    try std.testing.expectEqualStrings("opacity:1", k.frames()[0].declarations);
    try std.testing.expectError(error.InvalidKeyframes, parse("Initial", ""));
    try std.testing.expectError(error.InvalidKeyframes, parse("name extra", ""));
    try std.testing.expectError(error.UnsupportedKeyframes, parse("n\\61me", ""));
    try std.testing.expectError(error.InvalidKeyframes, parse("name", "from {x: (}"));
    try std.testing.expectError(error.UnsupportedKeyframes, parse("name", "calc(10%){opacity:0}"));
    try std.testing.expectError(error.UnsupportedKeyframes, parse("name", "entry 10% {opacity:0}"));
}

test "five unchanged Bootstrap definition bodies stay intact" {
    const cases = [_]struct { name: []const u8, raw: []const u8, count: usize }{
        .{ .name = "progress-bar-stripes", .raw = "0%{background-position-x:var(--bs-progress-height)}", .count = 1 },
        .{ .name = "spinner-border", .raw = "to{transform:rotate(360deg)}", .count = 1 },
        .{ .name = "spinner-grow", .raw = "0%{transform:scale(0)}50%{opacity:1;transform:none}", .count = 2 },
        .{ .name = "placeholder-glow", .raw = "50%{opacity:.2}", .count = 1 },
        .{ .name = "placeholder-wave", .raw = "100%{-webkit-mask-position:-200% 0%;mask-position:-200% 0%}", .count = 1 },
    };
    for (cases) |case| {
        const k = try parse(case.name, case.raw);
        try std.testing.expectEqual(case.count, k.frames().len);
        try std.testing.expectEqualStrings(case.name, k.name);
    }
}

test "bounded number of expanded authored offsets" {
    const frame = "from{x:y}";
    const source = comptime blk: {
        var buf: [frame.len * max_frames]u8 = undefined;
        for (0..max_frames) |idx| @memcpy(buf[idx * frame.len ..][0..frame.len], frame);
        break :blk buf;
    };
    const exact = try parse("cap", &source);
    try std.testing.expectEqual(@as(usize, max_frames), exact.frames().len);
    try std.testing.expectError(error.KeyframesLimit, parse("cap", source ++ "to{x:z}"));
}

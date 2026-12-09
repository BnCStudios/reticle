//! Bounded CSS Animations Level 1 single-animation shorthand parser.
//! This module has no cascade, animation timeline, or rendering side effects.
const std = @import("std");

pub const Error = error{ InvalidAnimation, UnsupportedAnimation, AnimationLimit };
pub const max_source_bytes = 2048;
const max_terms = 16;
const css_spaces = " \t\r\n\x0c";

pub const Timing = enum { ease, linear, ease_in, ease_out, ease_in_out, step_start, step_end };
pub const Iterations = union(enum) { count: f64, infinite };
pub const Direction = enum { normal, reverse, alternate, alternate_reverse };
pub const Fill = enum { none, forwards, backwards, both };
pub const PlayState = enum { running, paused };

pub const Animation = struct {
    /// Borrows from the declaration. null denotes the keyword 'none'.
    name: ?[]const u8 = null,
    duration_seconds: f64 = 0,
    delay_seconds: f64 = 0,
    timing: Timing = .ease,
    iterations: Iterations = .{ .count = 1 },
    direction: Direction = .normal,
    fill: Fill = .none,
    play_state: PlayState = .running,
};

const Token = struct {
    text: []const u8,
    quoted: bool = false,
};

/// Match an enclosing property value without its colon, semicolon, or
/// importance marker. Resolve CSS variables before passing the value here.
/// Lists, functional easing, CSS-wide keywords, and timeline syntax are
/// intentionally outside the supported profile.
pub fn parse(raw: []const u8) Error!Animation {
    if (raw.len > max_source_bytes) return error.AnimationLimit;
    if (!std.unicode.utf8ValidateSlice(raw) or std.mem.indexOfScalar(u8, raw, 0) != null) return error.InvalidAnimation;

    var cursor: usize = 0;
    var result: Animation = .{};
    var time_count: usize = 0;
    var terms: usize = 0;
    const Slot = enum { timing, iterations, direction, fill, play_state, name };
    var claimed: std.EnumSet(Slot) = .{};

    while (try next(raw, &cursor)) |token| {
        if (terms == max_terms) return error.AnimationLimit;
        terms += 1;
        if (token.quoted) {
            if (claimed.contains(.name)) return error.InvalidAnimation;
            claimed.insert(.name);
            result.name = token.text;
            continue;
        }
        const word = token.text;
        if (isCssWide(word)) {
            if (terms == 1 and try next(raw, &cursor) == null) return error.UnsupportedAnimation;
            return error.InvalidAnimation;
        }
        if (eq(word, "auto") or std.mem.startsWith(u8, word, "--")) return error.UnsupportedAnimation;
        if (try time(word)) |seconds| {
            if (time_count == 0) {
                if (seconds < 0) return error.InvalidAnimation;
                result.duration_seconds = seconds;
            } else if (time_count == 1) {
                result.delay_seconds = seconds;
            } else return error.InvalidAnimation;
            time_count += 1;
            continue;
        }
        if (try number(word)) |n| {
            if (claimed.contains(.iterations) or n < 0) return error.InvalidAnimation;
            claimed.insert(.iterations);
            result.iterations = .{ .count = n };
            continue;
        }

        // Consume the non-name component first when the token can fill it.
        // Once that component is taken, the same keyword may be a name.
        if (keyword(Timing, word)) |v| {
            if (!claimed.contains(.timing)) {
                claimed.insert(.timing);
                result.timing = v;
                continue;
            }
        }
        if (eq(word, "infinite") and !claimed.contains(.iterations)) {
            claimed.insert(.iterations);
            result.iterations = .infinite;
            continue;
        }
        if (keyword(Direction, word)) |v| {
            if (!claimed.contains(.direction)) {
                claimed.insert(.direction);
                result.direction = v;
                continue;
            }
        }
        if (keyword(Fill, word)) |v| {
            if (!claimed.contains(.fill)) {
                claimed.insert(.fill);
                result.fill = v;
                continue;
            }
        }
        if (keyword(PlayState, word)) |v| {
            if (!claimed.contains(.play_state)) {
                claimed.insert(.play_state);
                result.play_state = v;
                continue;
            }
        }
        if (claimed.contains(.name) or !isIdent(word) or eq(word, "default")) return error.InvalidAnimation;
        claimed.insert(.name);
        result.name = if (eq(word, "none")) null else word;
    }
    if (terms == 0) return error.InvalidAnimation;
    return result;
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn keyword(comptime T: type, word: []const u8) ?T {
    const info = @typeInfo(T).@"enum";
    inline for (info.field_names, info.field_values) |field_name, value| {
        // Zig's field spelling substitutes underscores for CSS hyphens.
        const literal = comptime blk: {
            var css: [field_name.len]u8 = undefined;
            for (field_name, 0..) |c, i| css[i] = if (c == '_') '-' else c;
            const stable = css;
            break :blk &stable;
        };
        if (eq(word, literal)) return @fromBackingInt(@intCast(value));
    }
    return null;
}

fn isCssWide(word: []const u8) bool {
    for ([_][]const u8{ "initial", "inherit", "unset", "revert", "revert-layer" }) |reserved| {
        if (eq(word, reserved)) return true;
    }
    return false;
}

fn identStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c >= 0x80;
}
fn isIdent(word: []const u8) bool {
    if (word.len == 0) return false;
    const start: usize = if (word[0] == '-') 1 else 0;
    if (start == word.len or !identStart(word[start])) return false;
    for (word[start + 1 ..]) |c| {
        if (!identStart(c) and !std.ascii.isDigit(c) and c != '-') return false;
    }
    return true;
}

fn number(word: []const u8) Error!?f64 {
    if (word.len == 0) return null;
    var i: usize = if (word[0] == '+' or word[0] == '-') 1 else 0;
    const start = i;
    while (i < word.len and std.ascii.isDigit(word[i])) i += 1;
    var digits = i - start;
    if (i + 1 < word.len and word[i] == '.' and std.ascii.isDigit(word[i + 1])) {
        i += 1;
        const fraction = i;
        while (i < word.len and std.ascii.isDigit(word[i])) i += 1;
        digits += i - fraction;
    }
    if (digits == 0) return null;
    if (i < word.len and (word[i] == 'e' or word[i] == 'E')) {
        i += 1;
        if (i < word.len and (word[i] == '+' or word[i] == '-')) i += 1;
        const exponent = i;
        while (i < word.len and std.ascii.isDigit(word[i])) i += 1;
        if (exponent == i) return null;
    }
    if (i != word.len) return null;
    const n = std.fmt.parseFloat(f64, word) catch return error.InvalidAnimation;
    if (!std.math.isFinite(n)) return error.UnsupportedAnimation;
    return n;
}

fn time(word: []const u8) Error!?f64 {
    if (!std.ascii.endsWithIgnoreCase(word, "s")) return null;
    const milliseconds = std.ascii.endsWithIgnoreCase(word, "ms");
    const unit_bytes: usize = if (milliseconds) 2 else 1;
    const n = try number(word[0 .. word.len - unit_bytes]) orelse return null;
    return if (milliseconds) n / 1000 else n;
}

fn next(raw: []const u8, cursor: *usize) Error!?Token {
    while (cursor.* < raw.len) {
        if (std.mem.indexOfScalar(u8, css_spaces, raw[cursor.*]) != null) {
            cursor.* += 1;
        } else if (std.mem.startsWith(u8, raw[cursor.*..], "/*")) {
            const close = std.mem.indexOfPos(u8, raw, cursor.* + 2, "*/") orelse return error.InvalidAnimation;
            cursor.* = close + 2;
        } else break;
    }
    if (cursor.* == raw.len) return null;
    const start = cursor.*;
    const first = raw[start];
    if (first == '\'' or first == '"') {
        cursor.* += 1;
        while (cursor.* < raw.len) : (cursor.* += 1) {
            const ch = raw[cursor.*];
            if (ch == first) {
                const value = raw[start + 1 .. cursor.*];
                cursor.* += 1;
                return .{ .text = value, .quoted = true };
            }
            if (ch == '\\') return error.UnsupportedAnimation;
            if (ch == '\n' or ch == '\r' or ch == '\x0c') return error.InvalidAnimation;
        }
        return error.InvalidAnimation;
    }
    while (cursor.* < raw.len) : (cursor.* += 1) {
        const ch = raw[cursor.*];
        if (std.mem.indexOfScalar(u8, css_spaces, ch) != null or
            std.mem.startsWith(u8, raw[cursor.*..], "/*")) break;
        if (ch == ',' or ch == '(' or ch == ')' or ch == '\\') return error.UnsupportedAnimation;
        // A quote token can immediately follow an identifier or dimension.
        if (ch == '\'' or ch == '"') break;
    }
    if (cursor.* == start) return error.InvalidAnimation;
    return .{ .text = raw[start..cursor.*] };
}

test "literal Bootstrap shorthands and disabled animation" {
    const stripes = try parse("1s linear infinite progress-bar-stripes");
    try std.testing.expectEqualStrings("progress-bar-stripes", stripes.name.?);
    try std.testing.expectEqual(1, stripes.duration_seconds);
    try std.testing.expectEqual(0, stripes.delay_seconds);
    try std.testing.expectEqual(Timing.linear, stripes.timing);
    try std.testing.expect(stripes.iterations == .infinite);
    const glow = try parse("placeholder-glow 2s ease-in-out infinite");
    try std.testing.expectEqual(Timing.ease_in_out, glow.timing);
    try std.testing.expectEqual(2, glow.duration_seconds);
    try std.testing.expectEqualStrings("placeholder-wave", (try parse("placeholder-wave 2s linear infinite")).name.?);
    try std.testing.expectEqualDeep(Animation{}, try parse("none"));
    try std.testing.expectError(error.UnsupportedAnimation, parse("var(--bs-spinner-animation-speed) linear infinite var(--bs-spinner-animation-name)"));
}

test "unordered longhands and ordered duration and delay" {
    const a = try parse("PAUSED /* ok */ .25s -500MS 2.5 backwards alternate-reverse ease-out Slide");
    try std.testing.expectEqualStrings("Slide", a.name.?);
    try std.testing.expectEqual(0.25, a.duration_seconds);
    try std.testing.expectEqual(-0.5, a.delay_seconds);
    try std.testing.expectEqual(2.5, a.iterations.count);
    try std.testing.expectEqual(Direction.alternate_reverse, a.direction);
    try std.testing.expectEqual(PlayState.paused, a.play_state);
    try std.testing.expectEqual(Fill.backwards, a.fill);
    try std.testing.expectEqual(Timing.ease_out, a.timing);
    try std.testing.expectEqual(1, (try parse("1e3ms/**/spin")).duration_seconds);
}

test "scope distinguishes keyword-name disambiguation and authored strings" {
    const a = try parse("1s linear linear both reverse paused");
    try std.testing.expectEqualStrings("linear", a.name.?);
    try std.testing.expectEqual(Timing.linear, a.timing);
    try std.testing.expectEqualStrings("none", (try parse("0s\"none\"")).name.?);
    try std.testing.expectEqual(Fill.forwards, (try parse("forwards none")).fill);
    try std.testing.expectEqual(0, (try parse("0 linear")).iterations.count);
}

test "unsupported constructs fail explicitly and invalid times cannot disappear" {
    for ([_][]const u8{ "1s cubic-bezier(0,0,1,1) n", "2s a, 1s b", "inherit", "1s auto", "\\escaped" }) |raw|
        try std.testing.expectError(error.UnsupportedAnimation, parse(raw));
    for ([_][]const u8{ "", "/* broken", "-1s spin", "0s 1s 2s spin", "-1 spin", "spin 1.s", "spin 1e+s", "spin 1px", "1s spin unset", "1s a b" }) |raw|
        try std.testing.expectError(error.InvalidAnimation, parse(raw));
    const huge = @as([max_source_bytes + 1]u8, @splat(' '));
    try std.testing.expectError(error.AnimationLimit, parse(&huge));
}

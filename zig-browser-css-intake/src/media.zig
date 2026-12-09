const std = @import("std");
const keyframes = @import("keyframes.zig");

const Error = error{UnsupportedMedia};
pub const MotionPreference = enum { no_preference, reduce };
pub const ColorPreference = enum { light, dark };
const spaces = " \t\r\n\x0c";

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, spaces);
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn word(rest: *[]const u8) []const u8 {
    var end: usize = 0;
    while (end < rest.len and (std.ascii.isAlphabetic(rest.*[end]) or rest.*[end] == '-')) : (end += 1) {}
    const token = rest.*[0..end];
    rest.* = trim(rest.*[end..]);
    return token;
}

/// Media conditions use the profile's initial font settings, never the
/// document's author-provided root or element font size.
const initial_font_px: f64 = 16;

fn lengthPx(raw: []const u8) Error!f64 {
    if (raw.len == 0 or raw.len > 64) return error.UnsupportedMedia;
    const relative = std.ascii.endsWithIgnoreCase(raw, "em");
    const suffix: usize = if (std.ascii.endsWithIgnoreCase(raw, "rem")) 3 else if (relative or std.ascii.endsWithIgnoreCase(raw, "px")) 2 else 0;
    if (raw.len <= suffix) return error.UnsupportedMedia;
    const digits = raw[0 .. raw.len - suffix];
    var seen_point = false;
    for (digits, 0..) |c, i| {
        if ((c == '+' or c == '-') and i == 0) continue;
        if (c == '.' and !seen_point and i + 1 < digits.len) {
            seen_point = true;
            continue;
        }
        if (!std.ascii.isDigit(c)) return error.UnsupportedMedia;
    }
    const number = std.fmt.parseFloat(f64, digits) catch return error.UnsupportedMedia;
    if (suffix == 0 and number != 0) return error.UnsupportedMedia;
    const px = number * (if (relative) initial_font_px else 1);
    if (!std.math.isFinite(px) or @abs(px) > @as(f64, std.math.maxInt(u32))) return error.UnsupportedMedia;
    return px;
}

const Comparator = enum {
    lt,
    le,
    eq,
    ge,
    gt,

    fn holds(op: Comparator, a: f64, b: f64) bool {
        return switch (op) {
            .lt => a < b,
            .le => a <= b,
            .eq => a == b,
            .ge => a >= b,
            .gt => a > b,
        };
    }

    fn ascending(op: Comparator) bool {
        return op == .lt or op == .le;
    }
};

const Comparison = struct { left: []const u8, op: Comparator, right: []const u8 };

fn splitComparison(raw: []const u8) ?Comparison {
    const i = std.mem.indexOfAny(u8, raw, "<=>") orelse return null;
    const equal = i + 1 < raw.len and raw[i + 1] == '=' and raw[i] != '=';
    const op: Comparator = switch (raw[i]) {
        '<' => if (equal) .le else .lt,
        '>' => if (equal) .ge else .gt,
        '=' => .eq,
        else => unreachable,
    };
    return .{ .left = trim(raw[0..i]), .op = op, .right = trim(raw[i + 1 + @intFromBool(equal) ..]) };
}

fn viewportAxis(name: []const u8, width: u32, height: u32) ?f64 {
    if (eq(name, "width")) return @floatFromInt(width);
    if (eq(name, "height")) return @floatFromInt(height);
    return null;
}

fn range(raw: []const u8, width: u32, height: u32) Error!bool {
    const first = splitComparison(raw) orelse {
        const value = viewportAxis(trim(raw), width, height) orelse return error.UnsupportedMedia;
        return value != 0;
    };
    if (splitComparison(first.right)) |second| {
        if (first.op == .eq or second.op == .eq or first.op.ascending() != second.op.ascending())
            return error.UnsupportedMedia;
        const axis = viewportAxis(second.left, width, height) orelse return error.UnsupportedMedia;
        const lower = try lengthPx(first.left);
        const upper = try lengthPx(second.right);
        return first.op.holds(lower, axis) and second.op.holds(axis, upper);
    }
    if (viewportAxis(first.left, width, height)) |axis|
        return first.op.holds(axis, try lengthPx(first.right));
    if (viewportAxis(first.right, width, height)) |axis|
        return first.op.holds(try lengthPx(first.left), axis);
    return error.UnsupportedMedia;
}

fn feature(rest: *[]const u8, width: u32, height: u32, motion: MotionPreference, scheme: ColorPreference) Error!bool {
    if (rest.len == 0 or rest.*[0] != '(') return error.UnsupportedMedia;
    const close = std.mem.indexOfScalar(u8, rest.*, ')') orelse return error.UnsupportedMedia;
    const body = rest.*[1..close];
    rest.* = trim(rest.*[close + 1 ..]);
    const colon = std.mem.indexOfScalar(u8, body, ':') orelse {
        if (eq(trim(body), "prefers-reduced-motion")) return motion == .reduce;
        // Both currently defined schemes are nonzero in boolean context.
        if (eq(trim(body), "prefers-color-scheme")) return true;
        return range(body, width, height);
    };
    const key = trim(body[0..colon]);
    const value = trim(body[colon + 1 ..]);
    if (eq(key, "prefers-reduced-motion")) {
        if (eq(value, "reduce")) return motion == .reduce;
        if (eq(value, "no-preference")) return motion == .no_preference;
        return error.UnsupportedMedia;
    }
    if (eq(key, "prefers-color-scheme")) {
        if (eq(value, "light")) return scheme == .light;
        if (eq(value, "dark")) return scheme == .dark;
        return error.UnsupportedMedia;
    }
    if (eq(key, "orientation")) {
        if (eq(value, "portrait")) return height >= width;
        if (eq(value, "landscape")) return width > height;
        return error.UnsupportedMedia;
    }
    if (eq(key, "width")) return @as(f64, @floatFromInt(width)) == try lengthPx(value);
    if (eq(key, "height")) return @as(f64, @floatFromInt(height)) == try lengthPx(value);
    if (eq(key, "min-width")) return @as(f64, @floatFromInt(width)) >= try lengthPx(value);
    if (eq(key, "max-width")) return @as(f64, @floatFromInt(width)) <= try lengthPx(value);
    if (eq(key, "min-height")) return @as(f64, @floatFromInt(height)) >= try lengthPx(value);
    if (eq(key, "max-height")) return @as(f64, @floatFromInt(height)) <= try lengthPx(value);
    return error.UnsupportedMedia;
}

fn query(raw: []const u8, width: u32, height: u32, motion: MotionPreference, scheme: ColorPreference) Error!bool {
    var rest = trim(raw);
    if (rest.len == 0) return error.UnsupportedMedia;
    var active: bool = true;
    if (rest[0] == '(') {
        active = try feature(&rest, width, height, motion, scheme);
    } else {
        const kind = word(&rest);
        if (eq(kind, "print")) {
            active = false;
        } else if (!eq(kind, "all") and !eq(kind, "screen")) {
            return error.UnsupportedMedia;
        }
    }
    while (rest.len != 0) {
        if (!eq(word(&rest), "and")) return error.UnsupportedMedia;
        // Parse invalid terms even when an earlier feature already failed.
        const next = try feature(&rest, width, height, motion, scheme);
        active = active and next;
    }
    return active;
}

/// Screen projection for bounded media attributes. Unsupported grammar is explicit.
/// This does not parse @media rules inside CSS stylesheets.
pub fn matches(raw: []const u8, width: u32, height: u32) Error!bool {
    return matchesWithMotion(raw, width, height, .no_preference);
}

pub fn matchesWithMotion(raw: []const u8, width: u32, height: u32, motion: MotionPreference) Error!bool {
    return matchesWithPreferences(raw, width, height, motion, .light);
}

pub fn matchesWithPreferences(raw: []const u8, width: u32, height: u32, motion: MotionPreference, scheme: ColorPreference) Error!bool {
    if (trim(raw).len == 0) return true;
    var choices = std.mem.splitScalar(u8, raw, ',');
    var active: bool = false;
    while (choices.next()) |part| {
        const current = try query(part, width, height, motion, scheme);
        active = active or current;
    }
    return active;
}

test "attributes resolve screen, inclusive viewport bounds, and orientation" {
    try std.testing.expect(try matches(" sCrEeN AND (min-width: 640px) and (max-width:640PX)", 640, 480));
    try std.testing.expect(!try matches("(min-width:641px)", 640, 480));
    try std.testing.expect(try matches("(orientation:portrait)", 640, 640));
    try std.testing.expect(!try matches("(orientation:landscape)", 640, 640));
    try std.testing.expect(try matches("print, (width:640px) and (min-height:480px)", 640, 480));
    try std.testing.expect(!try matches("print and (max-height:480px)", 640, 480));
    try std.testing.expectError(error.UnsupportedMedia, matches("screen, (min-width:3ch)", 640, 480));
    try std.testing.expectError(error.UnsupportedMedia, matches("print and (orientation:unknown)", 640, 480));
    try std.testing.expectError(error.UnsupportedMedia, matches("screen and", 640, 480));
}

const GroupError = Error || keyframes.Error || error{ InvalidSyntax, UnsupportedAtRule, UnsupportedSupports, MediaDepth, SourceLimit };

fn mark(source: []const u8, begin: usize, needles: []const u8) GroupError!?usize {
    var i = begin;
    while (i < source.len) : (i += 1) {
        const c = source[i];
        if (c == '\'' or c == '"') {
            i += 1;
            while (i < source.len and source[i] != c) : (i += 1) {
                if (source[i] == '\\') {
                    if (i + 1 == source.len) return error.InvalidSyntax;
                    i += 1;
                }
            }
            if (i == source.len) return error.InvalidSyntax;
        } else if (c == '/' and i + 1 < source.len and source[i + 1] == '*') {
            const end = std.mem.indexOfPos(u8, source, i + 2, "*/") orelse return error.InvalidSyntax;
            i = end + 1;
        } else if (std.mem.indexOfScalar(u8, needles, c) != null) {
            return i;
        }
    }
    return null;
}

fn closing(source: []const u8, open: usize) GroupError!usize {
    var depth: usize = 1;
    var current = open + 1;
    while (try mark(source, current, "{}")) |next| {
        if (source[next] == '{') {
            depth += 1;
            if (depth > 9) return error.MediaDepth;
        } else {
            depth -= 1;
            if (depth == 0) return next;
        }
        current = next + 1;
    }
    return error.InvalidSyntax;
}

const DeclarationSupport = *const fn ([]const u8) bool;

fn takeWord(rest: *[]const u8, wanted: []const u8) bool {
    const s = rest.*;
    if (s.len <= wanted.len or !eq(s[0..wanted.len], wanted)) return false;
    if (std.mem.indexOfScalar(u8, spaces, s[wanted.len]) == null) return false;
    rest.* = trim(s[wanted.len..]);
    return true;
}

fn supportTerm(rest: *[]const u8, evaluate: DeclarationSupport, depth: usize) GroupError!bool {
    if (depth > 8) return error.MediaDepth;
    const source = rest.*;
    if (source.len == 0 or source[0] != '(') return error.UnsupportedSupports;
    var level: usize = 1;
    var current: usize = 1;
    const end = b: {
        while (try mark(source, current, "()")) |next| {
            if (source[next] == '(') {
                level += 1;
                if (level > 9) return error.MediaDepth;
            } else {
                level -= 1;
                if (level == 0) break :b next;
            }
            current = next + 1;
        }
        return error.InvalidSyntax;
    };
    const body = trim(source[1..end]);
    if (body.len == 0) return error.UnsupportedSupports;
    rest.* = trim(source[end + 1 ..]);

    var first = body;
    if (body[0] == '(' or takeWord(&first, "not"))
        return supportCondition(body, evaluate, depth + 1);

    // declaration: only a simple property identifier can precede the colon.
    // Do not classify selector(), font-tech(), or unsupported grammar as false.
    const colon = std.mem.indexOfScalar(u8, body, ':') orelse return error.UnsupportedSupports;
    const property = trim(body[0..colon]);
    if (property.len == 0) return error.UnsupportedSupports;
    for (property) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_'))
            return error.UnsupportedSupports;
    }
    return evaluate(body);
}

fn supportCondition(raw: []const u8, evaluate: DeclarationSupport, depth: usize) GroupError!bool {
    var rest = trim(raw);
    const negate = takeWord(&rest, "not");
    var answer = try supportTerm(&rest, evaluate, depth);
    if (negate) {
        if (rest.len != 0) return error.UnsupportedSupports;
        return !answer;
    }
    if (rest.len == 0) return answer;
    const conjunction = takeWord(&rest, "and");
    if (!conjunction and !takeWord(&rest, "or")) return error.UnsupportedSupports;
    while (true) {
        const next = try supportTerm(&rest, evaluate, depth);
        answer = if (conjunction) answer and next else answer or next;
        if (rest.len == 0) return answer;
        if (!takeWord(&rest, if (conjunction) "and" else "or")) return error.UnsupportedSupports;
    }
}

fn groupOpening(source: []const u8) GroupError!?usize {
    var level: usize = 0;
    var from: usize = 0;
    while (try mark(source, from, "([{;})]")) |i| {
        switch (source[i]) {
            '(', '[' => {
                level += 1;
                if (level > 16) return error.MediaDepth;
            },
            ')', ']' => {
                if (level == 0) return error.InvalidSyntax;
                level -= 1;
            },
            else => if (level == 0) return i,
        }
        from = i + 1;
    }
    if (level != 0) return error.InvalidSyntax;
    return null;
}

fn group(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    len: *usize,
    depth: usize,
    active: bool,
    evaluate: ?DeclarationSupport,
    motion: MotionPreference,
    scheme: ColorPreference,
) GroupError!void {
    if (depth > 8) return error.MediaDepth;
    var rest = trim(source);
    while (rest.len != 0) {
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.InvalidSyntax;
            rest = trim(rest[end + 2 ..]);
            continue;
        }
        // Stylesheets consume CDO/CDC at the top-level rule boundary only.
        // Inside a supports prelude or a nested group these are not trivia.
        if (depth == 0) {
            const marker: usize = if (std.mem.startsWith(u8, rest, "<!--")) 4 else if (std.mem.startsWith(u8, rest, "-->")) 3 else 0;
            if (marker != 0) {
                rest = trim(rest[marker..]);
                continue;
            }
        }
        const open = (try groupOpening(rest)) orelse return error.InvalidSyntax;
        if (rest[open] != '{') {
            if (rest[0] == '@') return error.UnsupportedAtRule;
            return error.InvalidSyntax;
        }
        const end = try closing(rest, open);
        if (rest[0] == '@') {
            var rule = rest[1..open];
            const kind = word(&rule);
            if (eq(kind, "keyframes")) {
                // Named definitions are not declarations in the ordinary
                // cascade. Validate their structure separately; animation
                // declarations still fail closed until playback is supported.
                _ = try keyframes.parse(rule, rest[open + 1 .. end]);
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            const selected = if (eq(kind, "media")) b: {
                if (rule.len == 0) return error.UnsupportedMedia;
                break :b try matchesWithPreferences(rule, width, height, motion, scheme);
            } else if (eq(kind, "supports")) try supportCondition(rule, evaluate orelse return error.UnsupportedAtRule, 0) else return error.UnsupportedAtRule;
            try group(rest[open + 1 .. end], width, height, out, len, depth + 1, active and selected, evaluate, motion, scheme);
        } else if (active) {
            if (end + 1 > out.len - len.*) return error.SourceLimit;
            @memcpy(out[len.*..][0 .. end + 1], rest[0 .. end + 1]);
            len.* += end + 1;
        }
        rest = trim(rest[end + 1 ..]);
    }
}

/// Extract only matching media rules; each stylesheet is independently scoped.
pub fn flatten(source: []const u8, width: u32, height: u32, out: []u8) GroupError!usize {
    var len: usize = 0;
    try group(source, width, height, out, &len, 0, true, null, .no_preference, .light);
    return len;
}

pub fn flattenWithSupports(source: []const u8, width: u32, height: u32, out: []u8, evaluate: DeclarationSupport) GroupError!usize {
    return flattenWithMotion(source, width, height, out, evaluate, .no_preference);
}

pub fn flattenWithMotion(source: []const u8, width: u32, height: u32, out: []u8, evaluate: DeclarationSupport, motion: MotionPreference) GroupError!usize {
    return flattenWithPreferences(source, width, height, out, evaluate, motion, .light);
}

pub fn flattenWithPreferences(source: []const u8, width: u32, height: u32, out: []u8, evaluate: DeclarationSupport, motion: MotionPreference, scheme: ColorPreference) GroupError!usize {
    var len: usize = 0;
    try group(source, width, height, out, &len, 0, true, evaluate, motion, scheme);
    return len;
}

test "conditional groups preserve ordinary rules and protect quoted delimiters" {
    const css = "p{display:none}@media screen and (min-width:640px){[data-label='{;}']{display:block}@media (orientation:portrait){p{display:none}}}button{color:#abcdef}";
    var out: [256]u8 = undefined;
    var n = try flatten(css, 640, 480, &out);
    try std.testing.expectEqualStrings("p{display:none}[data-label='{;}']{display:block}button{color:#abcdef}", out[0..n]);
    n = try flatten(css, 630, 480, &out);
    try std.testing.expectEqualStrings("p{display:none}button{color:#abcdef}", out[0..n]);
    try std.testing.expectError(error.InvalidSyntax, flatten("@media print{button{color:#abcdef}", 640, 480, &out));
    try std.testing.expectError(error.UnsupportedAtRule, flatten("@import 'other.css';", 640, 480, &out));
    try std.testing.expectError(error.UnsupportedMedia, flatten("@media {p{display:none}}", 640, 480, &out));
}

test "media relative lengths use the initial 16px profile at fractional boundaries" {
    try std.testing.expect(!try matches("(min-width:40em)", 639, 200));
    try std.testing.expect(try matches("(min-width:40em)", 640, 200));
    try std.testing.expect(try matches("(width:40REM)", 640, 200));
    try std.testing.expect(!try matches("(min-width:40.03125rem)", 640, 200));
    try std.testing.expect(try matches("(min-width:40.03125rem)", 641, 200));
    try std.testing.expect(try matches("(max-width:+40.03125em)", 640, 200));
    try std.testing.expect(!try matches("(width:640.5px)", 640, 200));
    for ([_][]const u8{ "(width:40 rem)", "(width:NaNem)", "(width:4.em)", "(width:1.2.3px)" }) |invalid|
        try std.testing.expectError(error.UnsupportedMedia, matches(invalid, 640, 200));
}

test "range syntax compares on either side or as two ordered bounds" {
    const e = std.testing.expect;
    try e(try matches("(40em <= width < 41rem)", 640, 240));
    try e(!try matches("(40em <= width < 41rem)", 656, 240));
    try e(try matches("(41rem > width >= 40em)", 640, 240));
    try e(!try matches("(640px < width)", 640, 240));
    try e(try matches("(height = 15rem)", 640, 240));
    try e(try matches("(width)", 640, 240));
    try e(try matches("(min-width:-100px) and (height > -1em)", 640, 240));
    try e(!try matches("(max-width:-100px)", 640, 240));
    try e(try matches("(width > 0)", 640, 240));
    for ([_][]const u8{ "(640px <= width > 1px)", "(1px = width < 640px)", "(width <= height)", "(width >> 1px)", "(width = 12)", "(orientation > 0)" }) |invalid|
        try std.testing.expectError(error.UnsupportedMedia, matches(invalid, 640, 240));
}

test "reduced motion discrete and boolean forms use profile preference" {
    const e = std.testing.expect;
    try e(try matchesWithMotion("(prefers-reduced-motion)", 600, 300, .reduce));
    try e(!try matchesWithMotion("(prefers-reduced-motion)", 600, 300, .no_preference));
    try e(try matchesWithMotion("screen and (max-width:600px) and (prefers-reduced-motion:REDUCE)", 600, 300, .reduce));
    try e(!try matchesWithMotion("screen and (max-width:599px) and (prefers-reduced-motion:reduce)", 600, 300, .reduce));
    try e(try matches("(prefers-reduced-motion:no-preference)", 600, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(min-prefers-reduced-motion:reduce)", 600, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(prefers-reduced-motion:unknown)", 600, 300));
}

test "light and dark are independent discrete preferences and both boolean true" {
    const expect = std.testing.expect;
    try expect(try matchesWithPreferences("(prefers-color-scheme)", 640, 300, .reduce, .light));
    try expect(try matchesWithPreferences("(prefers-color-scheme)", 640, 300, .no_preference, .dark));
    try expect(try matches("(prefers-color-scheme:light)", 640, 300));
    try expect(!try matchesWithMotion("(prefers-color-scheme:dark)", 640, 300, .reduce));
    try expect(try matchesWithPreferences("(prefers-color-scheme:DaRK) and (prefers-reduced-motion:reduce) and (width >= 640px)", 640, 300, .reduce, .dark));
    try expect(!try matchesWithPreferences("(prefers-color-scheme:dark) and (prefers-reduced-motion:reduce)", 640, 300, .no_preference, .dark));
    try expect(try matchesWithPreferences("print, (prefers-color-scheme:dark)", 640, 300, .no_preference, .dark));
    try std.testing.expectError(error.UnsupportedMedia, matches("(prefers-color-scheme:no-preference)", 640, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(prefers-color-scheme > dark)", 640, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(min-prefers-color-scheme:dark)", 640, 300));
}

test "color preference reaches nested media and preserves legacy default" {
    const source = "@media (prefers-color-scheme:light){p{color:black}} @media (prefers-color-scheme:dark){p{color:white}@media (prefers-reduced-motion){p{background:black}}}";
    const support = struct {
        fn yes(_: []const u8) bool {
            return true;
        }
    }.yes;
    var out: [128]u8 = undefined;
    const light_len = try flatten(source, 640, 300, &out);
    try std.testing.expectEqualStrings("p{color:black}", out[0..light_len]);
    const dark_len = try flattenWithPreferences(source, 640, 300, &out, support, .reduce, .dark);
    try std.testing.expectEqualStrings("p{color:white}p{background:black}", out[0..dark_len]);
}

//! Fail-closed projection of an already-certified root custom-property rule.
//! Caller supplies the complete relevant paint source universe. Do not use for
//! a general CSSOM/JS stylesheet: absence of a literal reference is not proof
//! that a property cannot be inspected through another mechanism.
const std = @import("std");
const vars = @import("variables.zig");

pub const Error = error{ InvalidCustomDeclarations, UnsupportedCustomProjection, CustomProjectionLimit };
const max_bytes = 1024 * 1024;
const max_declarations = 512;
const max_nesting = 64;
const spaces = " \t\r\n\x0c";

const Definition = struct { name: []const u8, raw: []const u8, value: []const u8 };
const Selection = struct {
    definitions: []const Definition,
    marked: [max_declarations]bool = @splat(false),

    fn add(self: *Selection, name: []const u8) void {
        for (self.definitions, 0..) |item, i| {
            if (std.mem.eql(u8, name, item.name)) self.marked[i] = true;
        }
    }
};

/// Preserve each original retained declaration, including duplicate names,
/// ordering and priority. Append a semicolon between entries (and after the
/// final entry). Output must not overlap any input. On errors out is untouched.
pub fn project(body: []const u8, reference_sources: []const []const u8, out: []u8) Error!usize {
    return (try projectWithStats(body, reference_sources, out)).written;
}

pub const Stats = struct { written: usize, original: usize, retained: usize };

pub fn projectWithStats(body: []const u8, reference_sources: []const []const u8, out: []u8) Error!Stats {
    if (body.len > max_bytes) return error.CustomProjectionLimit;
    var used_input = body.len;
    try validateText(body);
    var definitions: [max_declarations]Definition = undefined;
    var len: usize = 0;
    var cursor: usize = 0;
    while (cursor < body.len) {
        const start = cursor;
        const end = try scan(body[start..], .declaration, null);
        cursor = start + end + @as(usize, @intFromBool(start + end < body.len));
        const raw = vars.trim(body[start..][0..end]);
        var property_start: usize = 0;
        try skipTrivia(raw, &property_start);
        if (property_start == raw.len) continue;
        if (len == definitions.len) return error.CustomProjectionLimit;
        const normalized = raw[property_start..];
        const colon = std.mem.indexOfScalar(u8, normalized, ':') orelse return error.InvalidCustomDeclarations;
        const name = vars.trim(normalized[0..colon]);
        if (!vars.isName(name)) return error.UnsupportedCustomProjection;
        const value = normalized[colon + 1 ..];
        // Check priority of dropped declarations too, not only retained ones.
        _ = try scan(value, .value, null);
        definitions[len] = .{ .name = name, .raw = raw, .value = value };
        len += 1;
    }

    var selection: Selection = .{ .definitions = definitions[0..len] };
    for (reference_sources) |source| {
        if (source.len > max_bytes - used_input) return error.CustomProjectionLimit;
        used_input += source.len;
        try validateText(source);
        _ = try scan(source, .references, &selection);
    }
    // The dependency closure needs only definitions actually selected. This is
    // conservative for duplicates, fallback references, and cycles.
    var visited: [max_declarations]bool = @splat(false);
    while (true) {
        var progressed = false;
        for (definitions[0..len], 0..) |item, i| {
            if (!selection.marked[i] or visited[i]) continue;
            visited[i] = true;
            progressed = true;
            _ = try scan(item.value, .value, &selection);
        }
        if (!progressed) break;
    }

    var total: usize = 0;
    var kept: usize = 0;
    for (definitions[0..len], 0..) |item, i| {
        if (!selection.marked[i]) continue;
        if (item.raw.len >= out.len - total) return error.CustomProjectionLimit;
        total += item.raw.len + 1;
        kept += 1;
    }
    var written: usize = 0;
    for (definitions[0..len], 0..) |item, i| {
        if (!selection.marked[i]) continue;
        @memcpy(out[written..][0..item.raw.len], item.raw);
        written += item.raw.len;
        out[written] = ';';
        written += 1;
    }
    return .{ .written = written, .original = len, .retained = kept };
}

const Mode = enum { declaration, value, references };

fn validateText(raw: []const u8) Error!void {
    if (!std.unicode.utf8ValidateSlice(raw) or std.mem.indexOfScalar(u8, raw, 0) != null)
        return error.InvalidCustomDeclarations;
}

fn isSpace(ch: u8) bool {
    return std.mem.indexOfScalar(u8, spaces, ch) != null;
}

fn isWord(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-' or ch >= 0x80;
}

fn commentEnd(raw: []const u8, at: usize) Error!?usize {
    if (!std.mem.startsWith(u8, raw[at..], "/*")) return null;
    return (std.mem.indexOfPos(u8, raw, at + 2, "*/") orelse return error.InvalidCustomDeclarations) + 2;
}

fn skipTrivia(raw: []const u8, at: *usize) Error!void {
    while (at.* < raw.len) {
        if (isSpace(raw[at.*])) at.* += 1 else if (try commentEnd(raw, at.*)) |end| {
            at.* = end;
        } else return;
    }
}

fn quotedEnd(raw: []const u8, at: usize) Error!usize {
    for (raw[at + 1 ..], at + 1..) |c, i| {
        if (c == raw[at]) return i + 1;
        if (c == '\\') return error.UnsupportedCustomProjection;
        if (c == '\r' or c == '\n' or c == '\x0c') return error.InvalidCustomDeclarations;
    }
    return error.InvalidCustomDeclarations;
}

fn urlEnd(raw: []const u8, start: usize) Error!usize {
    var i = start;
    while (i < raw.len and isSpace(raw[i])) i += 1;
    if (i < raw.len and (raw[i] == '\'' or raw[i] == '"')) {
        i = try quotedEnd(raw, i);
    } else {
        while (i < raw.len and !isSpace(raw[i]) and raw[i] != ')') : (i += 1) {
            switch (raw[i]) {
                '\\', '(', '\'', '"' => return error.UnsupportedCustomProjection,
                0...8, 11, 14...31, 127 => return error.InvalidCustomDeclarations,
                else => {},
            }
        }
    }
    while (i < raw.len and isSpace(raw[i])) i += 1;
    if (i == raw.len or raw[i] != ')') return error.UnsupportedCustomProjection;
    return i + 1;
}

fn scan(raw: []const u8, mode: Mode, selection: ?*Selection) Error!usize {
    var stack: [max_nesting]u8 = undefined;
    var depth: usize = 0;
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (try commentEnd(raw, i)) |end| {
            i = end;
            continue;
        }
        if (c == '\\') return error.UnsupportedCustomProjection;
        if (c == '\'' or c == '"') {
            i = try quotedEnd(raw, i);
            continue;
        }
        if (c == ';' and depth == 0 and mode == .declaration) return i;
        if (c == '!' and depth == 0 and mode == .value) {
            i += 1;
            try skipTrivia(raw, &i);
            const keyword = "important";
            if (raw.len - i < keyword.len or !std.ascii.eqlIgnoreCase(keyword, raw[i..][0..keyword.len]))
                return error.UnsupportedCustomProjection;
            i += keyword.len;
            try skipTrivia(raw, &i);
            if (i != raw.len) return error.UnsupportedCustomProjection;
            return i;
        }
        if (isWord(c) or c == '#' or c == '@') {
            const start = i;
            i += 1;
            while (i < raw.len and isWord(raw[i])) i += 1;
            if (i < raw.len and raw[i] == '(') {
                const word = raw[start..i];
                if (std.ascii.eqlIgnoreCase(word, "url")) {
                    i = try urlEnd(raw, i + 1);
                    continue;
                }
                if (std.ascii.eqlIgnoreCase(word, "var")) {
                    var arg = i + 1;
                    try skipTrivia(raw, &arg);
                    const name_start = arg;
                    while (arg < raw.len and isWord(raw[arg])) arg += 1;
                    const name = raw[name_start..arg];
                    if (!vars.isName(name)) return error.UnsupportedCustomProjection;
                    try skipTrivia(raw, &arg);
                    if (arg == raw.len or (raw[arg] != ')' and raw[arg] != ',')) return error.UnsupportedCustomProjection;
                    if (selection) |found| found.add(name);
                }
            }
            continue;
        }
        switch (c) {
            '[', '(', '{' => {
                if (depth == stack.len) return error.CustomProjectionLimit;
                stack[depth] = switch (c) {
                    '[' => ']',
                    '(' => ')',
                    '{' => '}',
                    else => unreachable,
                };
                depth += 1;
            },
            ']', ')', '}' => {
                if (depth == 0 or stack[depth - 1] != c) return error.InvalidCustomDeclarations;
                depth -= 1;
            },
            else => {},
        }
        i += 1;
    }
    if (depth != 0) return error.InvalidCustomDeclarations;
    return i;
}

test "preserves duplicates and priority from case-sensitive observable names" {
    const body = "--live:#06a !important;--Live:red;--hidden:blue;--live:#123";
    var out: [128]u8 = undefined;
    const size = try project(body, &.{ "main{color:vAr(/* comment */ --live)}", "q{content:'var(--hidden)'}" }, &out);
    try std.testing.expectEqualStrings("--live:#06a !important;--live:#123;", out[0..size]);
}

test "reachable dependencies include indirect references, fallback terms, and cycles" {
    const body = "--a:var(--b, var(--c));--b:var(--a);--c:blue;--dead:var(--not-used);--not-used:red";
    var out: [128]u8 = undefined;
    const size = try project(body, &.{"p{color:var(--a)}"}, &out);
    try std.testing.expectEqualStrings("--a:var(--b, var(--c));--b:var(--a);--c:blue;", out[0..size]);
}

test "validate dropped declarations, refuse ambiguous references, leave failed output intact" {
    var out: [8]u8 = @splat('#');
    for ([_][]const u8{ "--a:red; width:4px", "--a:5px !bogus", "--a:var(--b nonsense)", "--a:'x" }) |body| {
        if (project(body, &.{}, &out)) |_| return error.TestUnexpectedResult else |_| {}
    }
    try std.testing.expectError(error.UnsupportedCustomProjection, project("--a:red", &.{"p{color:\\76 ar(--a)}"}, &out));
    try std.testing.expectError(error.CustomProjectionLimit, project("--a:royalblue", &.{"var(--a)"}, &out));
    try std.testing.expectEqualStrings("########", &out);
}

test "comments, quoted strings and opaque URL tokens are not references" {
    const body = "--unused:black;--keep:blue";
    var out: [64]u8 = undefined;
    const size = try project(body, &.{"p{/*var(--unused)*/content:'var(--unused)';background:url('var(--unused)');color:var(--keep)}"}, &out);
    try std.testing.expectEqualStrings("--keep:blue;", out[0..size]);
}

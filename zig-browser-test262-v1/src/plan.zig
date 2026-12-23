//! Which files to run, in which variants, with which harness files, and which
//! host facilities each target can really offer.

const std = @import("std");
const meta = @import("meta.zig");

const Meta = meta.Meta;

pub const Target = enum { v4, v2, chrome };

pub const Variant = enum {
    default,
    module,
    raw,
    strict,

    pub fn isStrict(self: Variant) bool {
        return self == .strict;
    }
};

pub const strict_prefix = "\"use strict\";\n";

pub const Variants = struct {
    items: [2]Variant,
    len: usize,

    pub fn slice(self: *const Variants) []const Variant {
        return self.items[0..self.len];
    }
};

/// INTERPRETING.md, "Strict Mode": twice unless a flag says otherwise.
pub fn variants(m: *const Meta) Variants {
    if (m.has(.module)) return .{ .items = .{ .module, undefined }, .len = 1 };
    if (m.has(.raw)) return .{ .items = .{ .raw, undefined }, .len = 1 };
    if (m.has(.onlyStrict)) return .{ .items = .{ .strict, undefined }, .len = 1 };
    if (m.has(.noStrict)) return .{ .items = .{ .default, undefined }, .len = 1 };
    return .{ .items = .{ .default, .strict }, .len = 2 };
}

/// Names under `harness/`, in evaluation order.
pub fn harnessFiles(arena: std.mem.Allocator, m: *const Meta) ![]const []const u8 {
    if (m.has(.raw)) return &.{};
    var names: std.ArrayList([]const u8) = .empty;
    try names.appendSlice(arena, &.{ "assert.js", "sta.js" });
    if (m.has(.async)) try names.append(arena, "doneprintHandle.js");
    try names.appendSlice(arena, m.includes);
    return names.items;
}

pub fn isTestFile(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".js") and std.mem.indexOf(u8, path, "_FIXTURE") == null;
}

pub const Slice = enum { bigint, all };

pub fn selected(slice: Slice, path: []const u8, m: *const Meta) bool {
    return switch (slice) {
        .bigint => isBigIntPath(path) or m.hasFeature("BigInt"),
        .all => std.mem.startsWith(u8, path, "test/language/") or std.mem.startsWith(u8, path, "test/built-ins/"),
    };
}

fn isBigIntPath(path: []const u8) bool {
    if (std.mem.startsWith(u8, path, "test/built-ins/BigInt/")) return true;
    if (std.mem.startsWith(u8, path, "test/language/literals/bigint/")) return true;
    return std.mem.startsWith(u8, path, "test/language/expressions/") and
        std.mem.startsWith(u8, std.fs.path.basenamePosix(path), "bigint");
}

/// Members of `$262` that a target implements with the specified behavior.
pub fn hostMembers(target: Target) []const []const u8 {
    return switch (target) {
        .v4 => &.{},
        .v2 => &.{"evalScript"},
        .chrome => &.{ "evalScript", "createRealm", "detachArrayBuffer", "global", "IsHTMLDDA" },
    };
}

pub const no_modules = "the engine has no entry point for module code";

/// Why a target cannot host a file at all, or null when it must be run. A
/// language or library feature that an engine lacks is never a reason here.
pub fn unsupported(arena: std.mem.Allocator, target: Target, path: []const u8, m: *const Meta, sources: []const []const u8) !?[]const u8 {
    if (target != .chrome) {
        if (m.has(.module)) return no_modules;
        if (m.has(.CanBlockIsFalse) or m.has(.CanBlockIsTrue)) return "the engine does not define [[CanBlock]]";
        if (std.mem.startsWith(u8, path, "test/intl402/")) return "the engine has no ECMA-402";
    } else if (m.has(.CanBlockIsTrue)) {
        return "[[CanBlock]] is false in a page";
    }
    for (sources) |source| {
        if (missingHostMember(target, source)) |name| return try std.fmt.allocPrint(arena, "the host cannot provide $262.{s}", .{name});
    }
    return null;
}

fn missingHostMember(target: Target, source: []const u8) ?[]const u8 {
    const code_start = if (std.mem.indexOf(u8, source, "---*/")) |at| at + 5 else 0;
    var lines = std.mem.splitAny(u8, source[code_start..], "\r\n");
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "//")) continue;
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, line, from, "$262.")) |at| {
            const start = at + "$262.".len;
            var end = start;
            while (end < line.len and (std.ascii.isAlphanumeric(line[end]) or line[end] == '_')) end += 1;
            from = end;
            for (hostMembers(target)) |name| {
                if (std.mem.eql(u8, name, line[start..end])) break;
            } else return line[start..end];
        }
    }
    return null;
}

/// True when the source starts with a directive prologue that contains a
/// `"use strict"` directive. A directive is a statement that consists of one
/// string literal, compared as written: escapes make it a different directive.
pub fn hasStrictDirective(source: []const u8) bool {
    var i: usize = 0;
    if (std.mem.startsWith(u8, source, "#!")) i = lineEnd(source, 0);
    i = skipTrivia(source, i, true).end;
    while (i < source.len and (source[i] == '"' or source[i] == '\'')) {
        const close = stringEnd(source, i) orelse return false;
        const text = source[i + 1 .. close];
        const gap = skipTrivia(source, close + 1, false);
        i = gap.end;
        if (i < source.len and source[i] == ';') {
            i = skipTrivia(source, i + 1, false).end;
        } else if (i < source.len and source[i] != '}') {
            if (!gap.newline or continuesExpression(source[i..])) return false;
        }
        if (std.mem.eql(u8, text, "use strict")) return true;
    }
    return false;
}

/// Index of the closing quote of the string literal that opens at `open`.
fn stringEnd(source: []const u8, open: usize) ?usize {
    var i = open + 1;
    while (i < source.len) : (i += 1) switch (source[i]) {
        '\\' => i += if (std.mem.startsWith(u8, source[i + 1 ..], "\r\n")) 2 else 1,
        '\r', '\n' => return null,
        else => |c| if (c == source[open]) return i,
    };
    return null;
}

/// Whether the token after a line break carries on the expression before it,
/// so that no semicolon is inserted there.
fn continuesExpression(rest: []const u8) bool {
    // `++` and `--` may not follow a line break, so they start a statement.
    if (std.mem.startsWith(u8, rest, "++") or std.mem.startsWith(u8, rest, "--")) return false;
    if (std.mem.startsWith(u8, rest, "!=")) return true;
    if (std.mem.indexOfScalar(u8, ".([`+-*/%,?:<>=&|^)]", rest[0]) != null) return true;
    for ([_][]const u8{ "in", "instanceof" }) |word| {
        if (!std.mem.startsWith(u8, rest, word)) continue;
        if (rest.len == word.len) return true;
        const next = rest[word.len];
        if (!std.ascii.isAlphanumeric(next) and next != '_' and next != '$' and next != '\\' and
            (next < 0x80 or trivia(rest[word.len..]) != null)) return true;
    }
    return false;
}

const Gap = struct { end: usize, newline: bool };

/// Skips white space and comments, the HTML-like ones of Annex B included.
fn skipTrivia(source: []const u8, from: usize, line_start: bool) Gap {
    var gap: Gap = .{ .end = from, .newline = line_start };
    while (gap.end < source.len) {
        const rest = source[gap.end..];
        if (trivia(rest)) |t| {
            gap.end += t.len;
            if (t.newline) gap.newline = true;
        } else if (std.mem.startsWith(u8, rest, "//") or std.mem.startsWith(u8, rest, "<!--") or
            (gap.newline and std.mem.startsWith(u8, rest, "-->")))
        {
            gap.end = lineEnd(source, gap.end);
        } else if (std.mem.startsWith(u8, rest, "/*")) {
            const close = std.mem.indexOfPos(u8, rest, 2, "*/") orelse rest.len;
            if (lineEnd(rest[0..close], 0) < close) gap.newline = true;
            gap.end += @min(close + 2, rest.len);
        } else break;
    }
    return gap;
}

fn lineEnd(source: []const u8, from: usize) usize {
    var i = from;
    while (i < source.len) : (i += 1) if (trivia(source[i..])) |t| if (t.newline) return i;
    return source.len;
}

const Trivia = struct { len: usize, newline: bool };

/// The white space or line terminator character at the start of `text`.
fn trivia(text: []const u8) ?Trivia {
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return null;
    if (len > text.len) return null;
    return switch (std.unicode.utf8Decode(text[0..len]) catch return null) {
        '\n', '\r', 0x2028, 0x2029 => .{ .len = len, .newline = true },
        '\t', 0x0b, 0x0c, ' ', 0xa0, 0x1680, 0x2000...0x200a, 0x202f, 0x205f, 0x3000, 0xfeff => .{ .len = len, .newline = false },
        else => null,
    };
}

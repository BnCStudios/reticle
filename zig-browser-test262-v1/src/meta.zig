//! Test262 frontmatter: the YAML subset that the suite's metadata uses.

const std = @import("std");

pub const Flag = enum {
    onlyStrict,
    noStrict,
    raw,
    module,
    async,
    generated,
    CanBlockIsFalse,
    CanBlockIsTrue,
    @"non-deterministic",
};

pub const Phase = enum { parse, resolution, runtime };

pub const Negative = struct {
    phase: Phase,
    type: []const u8,
};

pub const Meta = struct {
    flags: std.EnumSet(Flag) = .empty,
    includes: []const []const u8 = &.{},
    features: []const []const u8 = &.{},
    negative: ?Negative = null,
    /// Byte range of the frontmatter block, delimiters included.
    start: usize,
    end: usize,

    pub fn has(self: *const Meta, flag: Flag) bool {
        return self.flags.contains(flag);
    }

    pub fn hasFeature(self: *const Meta, name: []const u8) bool {
        for (self.features) |feature| if (std.mem.eql(u8, feature, name)) return true;
        return false;
    }
};

pub const Error = error{
    OutOfMemory,
    MissingFrontmatter,
    UnterminatedFrontmatter,
    MalformedList,
    UnknownFlag,
    UnknownPhase,
    IncompleteNegative,
};

const open = "/*---";
const close = "---*/";

/// Returned slices point into `source`; the lists live in `arena`.
pub fn parse(arena: std.mem.Allocator, source: []const u8) Error!Meta {
    const start = std.mem.indexOf(u8, source, open) orelse return error.MissingFrontmatter;
    const stop = std.mem.indexOfPos(u8, source, start + open.len, close) orelse return error.UnterminatedFrontmatter;

    var lines: std.ArrayList([]const u8) = .empty;
    // The suite holds files with LF, CRLF and lone CR line endings.
    var split = std.mem.splitAny(u8, source[start + open.len .. stop], "\r\n");
    while (split.next()) |line| if (std.mem.trim(u8, line, " \t").len > 0) try lines.append(arena, line);

    var meta: Meta = .{ .start = start, .end = stop + close.len };
    var i: usize = 0;
    while (i < lines.items.len) {
        const line = lines.items[i];
        i += 1;
        if (line[0] == ' ' or line[0] == '\t' or line[0] == '#') continue;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const first = i;
        while (i < lines.items.len and isNested(lines.items[i])) i += 1;
        const key = line[0..colon];
        const value = line[colon + 1 ..];
        const nested = lines.items[first..i];
        if (std.mem.eql(u8, key, "includes")) {
            meta.includes = try list(arena, value, nested);
        } else if (std.mem.eql(u8, key, "features")) {
            meta.features = try list(arena, value, nested);
        } else if (std.mem.eql(u8, key, "flags")) {
            for (try list(arena, value, nested)) |name| {
                meta.flags.insert(std.meta.stringToEnum(Flag, name) orelse return error.UnknownFlag);
            }
        } else if (std.mem.eql(u8, key, "negative")) {
            meta.negative = try negative(nested);
        }
    }
    return meta;
}

/// A list may continue at column zero with `- item` or a closing bracket.
fn isNested(line: []const u8) bool {
    return switch (line[0]) {
        ' ', '\t', '-', ']' => true,
        else => false,
    };
}

fn list(arena: std.mem.Allocator, value: []const u8, nested: []const []const u8) Error![]const []const u8 {
    var items: std.ArrayList([]const u8) = .empty;
    const inlined = clean(value);
    if (inlined.len == 0) {
        for (nested) |line| {
            const text = std.mem.trim(u8, line, " \t");
            if (text[0] == '#') continue;
            if (text[0] != '-') return error.MalformedList;
            const item = clean(text[1..]);
            if (item.len == 0) return error.MalformedList;
            try items.append(arena, item);
        }
        return items.items;
    }
    if (inlined[0] != '[') return error.MalformedList;
    var closed = try flow(arena, &items, inlined[1..]);
    for (nested) |line| {
        if (closed) return error.MalformedList;
        closed = try flow(arena, &items, clean(line));
    }
    if (!closed) return error.MalformedList;
    return items.items;
}

/// Adds the items of one line of a `[a, b]` list; true once it is closed.
fn flow(arena: std.mem.Allocator, items: *std.ArrayList([]const u8), text: []const u8) Error!bool {
    const end = std.mem.indexOfScalar(u8, text, ']');
    var parts = std.mem.splitScalar(u8, text[0 .. end orelse text.len], ',');
    while (parts.next()) |part| {
        const item = clean(part);
        if (item.len > 0) try items.append(arena, item);
    }
    return end != null;
}

fn negative(nested: []const []const u8) Error!Negative {
    var phase: ?Phase = null;
    var kind: ?[]const u8 = null;
    for (nested) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const key = std.mem.trim(u8, line[0..colon], " \t");
        const value = clean(line[colon + 1 ..]);
        if (std.mem.eql(u8, key, "phase")) {
            phase = std.meta.stringToEnum(Phase, value) orelse return error.UnknownPhase;
        } else if (std.mem.eql(u8, key, "type") and value.len > 0) {
            kind = value;
        }
    }
    return .{
        .phase = phase orelse return error.IncompleteNegative,
        .type = kind orelse return error.IncompleteNegative,
    };
}

/// Drops a trailing ` # comment`, surrounding blanks and matching quotes.
fn clean(text: []const u8) []const u8 {
    const comment = std.mem.indexOf(u8, text, " #") orelse text.len;
    const trimmed = std.mem.trim(u8, text[0..comment], " \t");
    if (trimmed.len >= 2 and (trimmed[0] == '"' or trimmed[0] == '\'') and trimmed[trimmed.len - 1] == trimmed[0]) {
        return trimmed[1 .. trimmed.len - 1];
    }
    return trimmed;
}

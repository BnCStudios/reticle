//! Values as authors specify them: whether a property accepts one, and how it is written.

const std = @import("std");
const component = @import("component.zig");
const grammar = @import("../properties/grammar.zig");
const grammars = @import("grammars.zig");
const property_table = @import("../property_table.zig");
const shorthands = @import("shorthands.zig");
const syntax = @import("syntax.zig");
const specified = @This();
const tokenizer = @import("../tokenizer.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;

pub const Part = shorthands.Part;

pub const Value = struct {
    /// What it sets, longhand by longhand.
    parts: []const Part,
    /// The whole value as authored, when what it stands for is only known for an element. The parts
    /// have no values then.
    pending: ?[]const u8 = null,
};

/// The value of a property or custom property, or null when it does not accept `raw`. The names of
/// the parts are static, except for that of a custom property.
pub fn parse(a: Allocator, name: []const u8, raw: []const u8) Error!?Value {
    if (std.mem.startsWith(u8, name, "--")) {
        const text = try customText(a, raw) orelse return null;
        return .{ .parts = try a.dupe(Part, &.{.{ .name = name, .value = text }}) };
    }
    const property = property_table.find(name) orelse return null;
    const items = try component.parse(a, raw) orelse return null;
    if (items.len == 0) return null;
    const shorthand = shorthands.find(property.name);
    const longhands: []const []const u8 = if (shorthand) |s| s.longhands else &.{property.name};
    if (shorthand == null and property.initial == null) return null;

    if (items.len == 1 and items[0].kind == .ident and grammar.isCssWideKeyword(items[0].text)) {
        return .{ .parts = try same(a, longhands, try std.ascii.allocLowerString(a, items[0].text)) };
    }
    const system_font = items.len == 1 and std.mem.eql(u8, property.name, "font") and
        items[0].isAny(&.{ "caption", "icon", "menu", "message-box", "small-caption", "status-bar" });
    if (system_font or hasSubstitution(items)) {
        if (!substitutionsAreValid(items)) return null;
        const last = items[items.len - 1].source;
        const text = raw[@intFromPtr(items[0].source.ptr) - @intFromPtr(raw.ptr) .. @intFromPtr(last.ptr) + last.len - @intFromPtr(raw.ptr)];
        const closed = try withClosers(a, text);
        if (shorthand == null) return .{ .parts = try same(a, longhands, closed) };
        return .{ .parts = try same(a, longhands, ""), .pending = closed };
    }
    if (shorthand) |s| return .{ .parts = try shorthands.expand(a, s, items) orelse return null };
    return .{ .parts = try same(a, longhands, try syntax.match(a, grammars.of(property.name), items) orelse return null) };
}

/// Whether a declaration counts. One of a property that is not known does: it has no grammar.
pub fn accepts(a: Allocator, name: []const u8, raw: []const u8) Error!bool {
    const property = property_table.find(name) orelse return true;
    if (property.initial == null and shorthands.find(property.name) == null) return true;
    // Most values are short, and only the answer is kept.
    var room: [16384]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&room);
    const value = parse(fixed.allocator(), name, raw) catch try parse(a, name, raw);
    return value != null;
}

/// What `accepts` says of the short values in a style sheet, which repeats many of them.
pub const Answers = struct {
    a: Allocator,
    known: std.HashMapUnmanaged(Key, bool, Context, std.hash_map.default_max_load_percentage) = .empty,

    /// Points into the text of the sheet.
    const Key = struct { property: *const property_table.Property, value: []const u8 };

    const Context = struct {
        pub fn hash(_: Context, key: Key) u64 {
            return std.hash.Wyhash.hash(@intFromPtr(key.property), key.value);
        }
        pub fn eql(_: Context, x: Key, y: Key) bool {
            return x.property == y.property and std.mem.eql(u8, x.value, y.value);
        }
    };

    pub fn deinit(self: *Answers) void {
        self.known.deinit(self.a);
    }

    pub fn accepts(self: *Answers, a: Allocator, property: *const property_table.Property, raw: []const u8) Error!bool {
        if (raw.len > 64) return specified.accepts(a, property.name, raw);
        const answer = try self.known.getOrPut(self.a, .{ .property = property, .value = raw });
        if (!answer.found_existing) {
            errdefer self.known.removeByPtr(answer.key_ptr);
            answer.value_ptr.* = try specified.accepts(a, property.name, raw);
        }
        return answer.value_ptr.*;
    }
};

fn same(a: Allocator, names: []const []const u8, value: []const u8) Error![]const Part {
    const out = try a.alloc(Part, names.len);
    for (out, names) |*part, name| part.* = .{ .name = name, .value = value };
    return out;
}

/// Functions that stand for text which is only known for an element.
fn isSubstitution(c: Component) bool {
    if (c.kind != .function) return false;
    for ([_][]const u8{ "var", "env", "attr" }) |name| if (std.mem.eql(u8, c.text, name)) return true;
    return false;
}

fn hasSubstitution(items: []const Component) bool {
    for (items) |item| if (isSubstitution(item) or hasSubstitution(item.children)) return true;
    return false;
}

fn substitutionsAreValid(items: []const Component) bool {
    for (items) |item| {
        if (!substitutionsAreValid(item.children)) return false;
        if (!isSubstitution(item)) continue;
        const args = item.children;
        if (args.len == 0 or args[0].kind != .ident) return false;
        const custom = std.mem.startsWith(u8, args[0].text, "--") and args[0].text.len > 2;
        if (std.mem.eql(u8, item.text, "var") and (!custom or (args.len > 1 and args[1].kind != .comma))) return false;
    }
    return true;
}

/// The value of a custom property as authored, without the spaces and comments around it.
pub fn customText(a: Allocator, raw: []const u8) Error!?[]const u8 {
    const items = try component.parse(a, raw) orelse return null;
    if (items.len == 0) return "";
    if (items.len == 1 and items[0].kind == .ident and grammar.isCssWideKeyword(items[0].text)) {
        return try std.ascii.allocLowerString(a, items[0].text);
    }
    if (!substitutionsAreValid(items)) return null;
    const last = items[items.len - 1].source;
    return try withClosers(a, raw[@intFromPtr(items[0].source.ptr) - @intFromPtr(raw.ptr) .. @intFromPtr(last.ptr) + last.len - @intFromPtr(raw.ptr)]);
}

/// `text` with the quotes and brackets that are open at its end.
pub fn withClosers(a: Allocator, text: []const u8) Error![]const u8 {
    var tokens = tokenizer.Tokenizer.init(text, .{}) catch return text;
    var open: std.ArrayList(u8) = .empty;
    while (true) {
        const token = tokens.next() catch return text;
        switch (token.kind) {
            .function, .lparen => try open.append(a, ')'),
            .lbracket => try open.append(a, ']'),
            .lbrace => try open.append(a, '}'),
            .rparen, .rbracket, .rbrace => _ = open.pop(),
            .string, .url => if (token.end == text.len) {
                const start = if (token.kind == .url) std.mem.findScalar(u8, token.text, '(').? + 1 else 0;
                if (openEnd(token.text[start..], token.kind == .url)) |closer| try open.appendSlice(a, closer);
            },
            .comment => if (!std.mem.endsWith(u8, token.text, "*/") or token.text.len < 4) return text[0..token.start],
            .eof => break,
            else => {},
        }
    }
    if (open.items.len == 0) return text;
    var out: std.ArrayList(u8) = .empty;
    // A backslash at the end would escape the first closer.
    try out.appendSlice(a, if (endsInEscape(text)) text[0 .. text.len - 1] else text);
    while (open.pop()) |c| try out.append(a, c);
    return out.items;
}

fn endsInEscape(text: []const u8) bool {
    return (text.len - std.mem.trimEnd(u8, text, "\\").len) % 2 == 1;
}

/// The closers that a string or the inside of a URL lacks, the last one first.
fn openEnd(text: []const u8, in_url: bool) ?[]const u8 {
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) switch (text[i]) {
        '\\' => i += 1,
        '"', '\'' => |c| quote = if (quote == 0) c else if (quote == c) 0 else quote,
        ')' => if (quote == 0 and in_url) return null,
        else => {},
    };
    return switch (quote) {
        '"' => if (in_url) ")\"" else "\"",
        '\'' => if (in_url) ")'" else "'",
        else => if (in_url) ")" else null,
    };
}

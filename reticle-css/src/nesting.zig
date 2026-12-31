const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const stylesheet = @import("stylesheet.zig");

const isWhitespace = tokenizer.isWhitespace;
const ParseError = stylesheet.ParseError;
const max_nested_bytes = 4 << 20;

/// Whether an escape at the end would take the next space or digit to itself.
fn endsInOpenEscape(s: []const u8) bool {
    var i = s.len;
    while (i > 0 and s.len - i < 6 and std.ascii.isHex(s[i - 1])) i -= 1;
    return i < s.len and i > 0 and s[i - 1] == '\\';
}

fn isSingleCompoundSelector(s: []const u8) bool {
    var pdepth: usize = 0;
    var bdepth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '\\' and i + 1 < s.len) {
            i += 1;
            continue;
        }
        if (quote != 0) {
            if (c == quote) quote = 0;
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '(') {
            pdepth += 1;
            continue;
        }
        if (c == ')' and pdepth > 0) {
            pdepth -= 1;
            continue;
        }
        if (c == '[') {
            bdepth += 1;
            continue;
        }
        if (c == ']' and bdepth > 0) {
            bdepth -= 1;
            continue;
        }
        if (pdepth == 0 and bdepth == 0) {
            if (isWhitespace(c) or c == '>' or c == '+' or c == '~' or c == ',') return false;
        }
    }
    return true;
}

/// What `&` stands for.
const Parent = struct {
    selectors: []const []const u8,
    /// Several or a complex one need `:is()` around them, and so does a type after something else.
    is_wrapped: bool,
    starts_with_tag: bool,

    fn init(selectors: []const []const u8) Parent {
        const is_wrapped = selectors.len != 1 or !isSingleCompoundSelector(selectors[0]);
        const first = if (is_wrapped) ":" else selectors[0];
        return .{
            .selectors = selectors,
            .is_wrapped = is_wrapped,
            .starts_with_tag = first.len > 0 and (first[0] == '*' or first[0] == '|' or tokenizer.isIdentStart(first, 0)),
        };
    }

    fn write(self: Parent, out: *Output, wrapped: bool) void {
        if (!wrapped) {
            out.add(self.selectors[0]);
            if (endsInOpenEscape(self.selectors[0])) out.add(" ");
            return;
        }
        out.add(":is(");
        for (self.selectors, 0..) |text, i| {
            if (i > 0) out.add(", ");
            out.add(text);
        }
        out.add(")");
    }
};

/// Counts the bytes, and keeps them when there is room for them.
const Output = struct {
    room: ?[]u8 = null,
    len: usize = 0,

    fn add(self: *Output, text: []const u8) void {
        if (self.room) |room| @memcpy(room[self.len..][0..text.len], text);
        self.len +|= text.len;
    }
};

/// What a selector without `&` is below the parent. One that begins with a combinator always is.
pub const Implied = enum { descendant, nothing };

/// The selectors with the parent in the place of `&`.
pub fn resolveNestedSelectors(
    aa: std.mem.Allocator,
    parent_selectors: []const []const u8,
    child_selectors: []const []const u8,
    implied: Implied,
    /// How long all that nesting made is together. Each level multiplies.
    bytes: *usize,
) ParseError![][]const u8 {
    const parent: Parent = .init(parent_selectors);
    const out = try aa.alloc([]const u8, child_selectors.len);
    for (out, child_selectors) |*text, child| {
        const has_parent = containsNestingAmpersand(child);
        const is_below = beginsWithCombinator(child) or (implied == .descendant and !has_parent);
        if (!is_below and !has_parent) {
            text.* = child;
            continue;
        }
        var counted: Output = .{};
        writeResolved(&counted, parent, child, is_below);
        if (counted.len > max_nested_bytes -| bytes.*) return error.RuleLimitExceeded;
        bytes.* += counted.len;
        const room = try aa.alloc(u8, counted.len);
        var written: Output = .{ .room = room };
        writeResolved(&written, parent, child, is_below);
        text.* = room;
    }
    return out;
}

pub fn beginsWithCombinator(s: []const u8) bool {
    return s.len > 0 and (s[0] == '>' or s[0] == '+' or s[0] == '~');
}

fn writeResolved(out: *Output, parent: Parent, child: []const u8, is_below: bool) void {
    if (is_below) {
        parent.write(out, parent.is_wrapped);
        out.add(" ");
    }
    var quote: u8 = 0;
    var i: usize = 0;
    // From where on nothing is written yet.
    var start: usize = 0;
    while (i < child.len) : (i += 1) {
        const c = child[i];
        if (c == '\\') {
            i += 1;
        } else if (quote != 0) {
            if (c == quote) quote = 0;
        } else if (c == '"' or c == '\'') {
            quote = c;
        } else if (c == '&') {
            // A type has to come first, so `&div` is wrong and must not name another class.
            if (tokenizer.isIdentStart(child, i + 1)) continue;
            out.add(child[start..i]);
            start = i + 1;
            const is_attached = i > 0 and !isWhitespace(child[i - 1]) and std.mem.findScalar(u8, ">+~(,", child[i - 1]) == null;
            parent.write(out, parent.is_wrapped or (is_attached and parent.starts_with_tag));
        }
    }
    out.add(child[start..]);
}

pub fn containsNestingAmpersand(s: []const u8) bool {
    if (std.mem.findScalar(u8, s, '&') == null) return false;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '\\' and i + 1 < s.len) {
            i += 1;
            continue;
        }
        if (quote != 0) {
            if (c == quote) quote = 0;
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '&') return true;
    }
    return false;
}

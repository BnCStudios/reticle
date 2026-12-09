//! Bounded parser and used-value selection for CSS Color Adjustment 1 §2.1:
//! https://www.w3.org/TR/css-color-adjust-1/#color-scheme-prop
//! This does not paint UI colors. The CSS cascade resolves CSS-wide keywords,
//! inheritance and page meta before supplying the relevant inputs.
const std = @import("std");

pub const Scheme = enum { light, dark };
pub const Item = union(enum) {
    known: Scheme,
    /// Borrowed, case-preserving custom identifier. Inert in negotiation.
    custom: []const u8,
};

pub const max_items = 32;
pub const max_source_bytes = 1024;

pub const Value = struct {
    normal: bool = false,
    only: bool = false,
    count: usize = 0,
    items: [max_items]Item = undefined,

    pub fn list(self: *const Value) []const Item {
        return self.items[0..self.count];
    }
};

pub const Error = error{ InvalidSyntax, UnsupportedEscape, ColorSchemeLimit };

pub const Supported = struct {
    light: bool = true,
    dark: bool = true,

    fn includes(self: Supported, scheme: Scheme) bool {
        return switch (scheme) {
            .light => self.light,
            .dark => self.dark,
        };
    }
};

pub const Options = struct {
    preferred: ?Scheme = null,
    overriding: bool = false,
    supported: Supported = .{},
    browser_default: Scheme = .light,
    /// Host-level ordered defaults consulted only for the `normal` keyword.
    page_supported: []const Scheme = &.{},
};

pub const Choice = struct {
    scheme: Scheme,
    /// An override can require transforming author colors. A renderer that
    /// does not implement that transform must not report this as painted.
    adjust_author_colors: bool = false,
};

fn space(ch: u8) bool {
    return switch (ch) {
        ' ', '\t', '\r', '\n', '\x0c' => true,
        else => false,
    };
}

fn nameStart(ch: u8) bool {
    return std.ascii.isAlphabetic(ch) or ch == '_' or ch >= 0x80;
}

fn nameContinue(ch: u8) bool {
    return nameStart(ch) or std.ascii.isDigit(ch) or ch == '-';
}

const Source = struct {
    raw: []const u8,
    offset: usize = 0,

    fn next(self: *Source) Error!?[]const u8 {
        while (self.offset < self.raw.len) {
            if (space(self.raw[self.offset])) {
                self.offset += 1;
                continue;
            }
            if (std.mem.startsWith(u8, self.raw[self.offset..], "/*")) {
                const body = self.offset + 2;
                const end = std.mem.indexOfPos(u8, self.raw, body, "*/") orelse return error.InvalidSyntax;
                self.offset = end + 2;
                continue;
            }
            break;
        }
        if (self.offset == self.raw.len) return null;

        const start = self.offset;
        if (self.raw[self.offset] == '-') {
            self.offset += 1;
            if (self.offset == self.raw.len) return error.InvalidSyntax;
            if (!nameStart(self.raw[self.offset]) and self.raw[self.offset] != '-') {
                return errFor(self.raw[self.offset]);
            }
        } else if (!nameStart(self.raw[self.offset])) {
            return errFor(self.raw[self.offset]);
        }
        self.offset += 1;
        while (self.offset < self.raw.len and nameContinue(self.raw[self.offset])) self.offset += 1;
        if (self.offset < self.raw.len and !space(self.raw[self.offset]) and
            !std.mem.startsWith(u8, self.raw[self.offset..], "/*"))
            return errFor(self.raw[self.offset]);
        return self.raw[start..self.offset];
    }
};

fn errFor(ch: u8) Error {
    return if (ch == '\\') error.UnsupportedEscape else error.InvalidSyntax;
}

fn keyword(raw: []const u8, word: []const u8) bool {
    return std.ascii.eqlIgnoreCase(raw, word);
}

fn reserved(raw: []const u8) bool {
    for ([_][]const u8{ "initial", "inherit", "unset", "revert", "revert-layer", "revert-rule", "default" }) |word| {
        if (keyword(raw, word)) return true;
    }
    return false;
}

/// Parse `normal | [ light | dark | <custom-ident> ]+ && only?`.
/// The caller keeps source bytes alive while using any custom identifier.
pub fn parse(raw: []const u8) Error!Value {
    if (raw.len > max_source_bytes) return error.ColorSchemeLimit;
    if (!std.unicode.utf8ValidateSlice(raw) or std.mem.indexOfScalar(u8, raw, 0) != null)
        return error.InvalidSyntax;
    var src: Source = .{ .raw = raw };
    var value: Value = .{};
    var only_after_list = false;
    while (try src.next()) |word| {
        if (keyword(word, "normal")) {
            if (value.count != 0 or value.only or (try src.next()) != null) return error.InvalidSyntax;
            return .{ .normal = true };
        }
        if (keyword(word, "only")) {
            if (value.only) return error.InvalidSyntax;
            value.only = true;
            only_after_list = value.count != 0;
            continue;
        }
        if (only_after_list or reserved(word)) return error.InvalidSyntax;
        if (value.count == value.items.len) return error.ColorSchemeLimit;
        value.items[value.count] = if (keyword(word, "light"))
            .{ .known = .light }
        else if (keyword(word, "dark"))
            .{ .known = .dark }
        else
            .{ .custom = word };
        value.count += 1;
    }
    if (value.count == 0) return error.InvalidSyntax;
    return value;
}

const Intersection = struct {
    first: ?Scheme = null,
    has_preferred: bool = false,

    fn include(self: *Intersection, scheme: Scheme, options: Options) void {
        if (!options.supported.includes(scheme)) return;
        if (options.preferred == scheme) self.has_preferred = true;
        if (self.first == null) self.first = scheme;
    }
};

pub fn choose(value: *const Value, options: Options) Choice {
    var match: Intersection = .{};
    if (value.normal) {
        for (options.page_supported) |scheme| match.include(scheme, options);
    } else {
        for (value.list()) |item| switch (item) {
            .known => |scheme| match.include(scheme, options),
            .custom => {},
        };
    }

    if (options.preferred) |preferred| {
        if (match.has_preferred) return .{ .scheme = preferred };
        if (options.overriding and !value.only and options.supported.includes(preferred)) {
            return .{ .scheme = preferred, .adjust_author_colors = true };
        }
    }
    return .{ .scheme = match.first orelse options.browser_default };
}

test "normal, ordered lists, inert future identifiers, and optional only" {
    var value = try parse("\tNoRmAl/*done*/");
    try std.testing.expect(value.normal);
    value = try parse(" /*lead*/ ONLY\r\n Purple/**/DARK light light –future --future");
    try std.testing.expect(value.only and !value.normal);
    try std.testing.expectEqual(@as(usize, 6), value.count);
    try std.testing.expectEqualStrings("Purple", value.items[0].custom);
    try std.testing.expectEqual(.dark, value.items[1].known);
    try std.testing.expectEqualStrings("–future", value.items[4].custom);
    value = try parse("none only");
    try std.testing.expectEqualStrings("none", value.items[0].custom);
}

test "invalid, ambiguous or escaped lexical forms fail explicitly" {
    for ([_][]const u8{
        "",                "/*empty*/",      "only",        "only only",       "only normal", "normal dark", "dark normal",
        "light only dark", "only dark only", "light, dark", "light inherit",   "initial",     "unset",       "revert",
        "revert-layer",    "revert-rule",    "DEFAULT",     "light/*unclosed", "'dark'",      "42",          "-5custom",
        "light+",          "light\x00dark",
    }) |invalid| try std.testing.expectError(error.InvalidSyntax, parse(invalid));
    try std.testing.expectError(error.UnsupportedEscape, parse("d\\61 rk"));
    var entries: [(max_items + 1) * 2]u8 = @splat(' ');
    for (0..max_items + 1) |i| entries[i * 2] = 'x';
    try std.testing.expectError(error.ColorSchemeLimit, parse(&entries));
    const long: [max_source_bytes + 1]u8 = @splat('x');
    try std.testing.expectError(error.ColorSchemeLimit, parse(&long));
}

test "preference intersection, support mask, and first supported fallback" {
    var value = try parse("purple dark light");
    try std.testing.expectEqual(Choice{ .scheme = .light }, choose(&value, .{ .preferred = .light }));
    try std.testing.expectEqual(Choice{ .scheme = .dark }, choose(&value, .{}));
    try std.testing.expectEqual(Choice{ .scheme = .light }, choose(&value, .{ .preferred = .dark, .supported = .{ .dark = false } }));
    value = try parse("purple");
    try std.testing.expectEqual(Choice{ .scheme = .dark }, choose(&value, .{ .browser_default = .dark }));
}

test "only prevents forced adjustment, not a declared preference" {
    var value = try parse("light only");
    try std.testing.expectEqual(Choice{ .scheme = .light }, choose(&value, .{ .preferred = .dark, .overriding = true }));
    value = try parse("light dark only");
    try std.testing.expectEqual(Choice{ .scheme = .dark }, choose(&value, .{ .preferred = .dark, .overriding = true }));
    value = try parse("light");
    try std.testing.expectEqual(Choice{ .scheme = .dark, .adjust_author_colors = true }, choose(&value, .{ .preferred = .dark, .overriding = true }));
    try std.testing.expectEqual(Choice{ .scheme = .light }, choose(&value, .{ .preferred = .dark }));
}

test "normal participates in host color schemes when declared" {
    const value = try parse("normal");
    try std.testing.expectEqual(Choice{ .scheme = .dark }, choose(&value, .{ .page_supported = &.{ .dark, .light } }));
    try std.testing.expectEqual(Choice{ .scheme = .light }, choose(&value, .{ .page_supported = &.{ .dark, .light }, .preferred = .light }));
    try std.testing.expectEqual(Choice{ .scheme = .dark, .adjust_author_colors = true }, choose(&value, .{ .preferred = .dark, .overriding = true }));
}

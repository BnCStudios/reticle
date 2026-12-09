//! Bounded CSS font-family lists per CSS Fonts 4:
//! https://www.w3.org/TR/css-fonts-4/#font-family-prop
//! This models family choice, not font loading, style/weight matching,
//! bidi, segmentation, shaping, platform fallback, or glyph rasterization.
const std = @import("std");

pub const max_families = 24;
pub const max_name_bytes = 384;
pub const max_source_bytes = 1024;

pub const Generic = enum {
    serif,
    sans_serif,
    monospace,
    cursive,
    fantasy,
    system_ui,
    ui_serif,
    ui_sans_serif,
    ui_monospace,
    ui_rounded,
    emoji,
    math,
    fangsong,
    webkit_body,
};
pub const Family = union(enum) { name: []const u8, generic: Generic };
pub const Directive = enum { inherit, initial, unset, revert, revert_layer };
pub const Error = error{ InvalidSyntax, UnsupportedSyntax, FontFamilyLimit };
const Entry = struct { start: u16 = 0, len: u16 = 0, generic: ?Generic = null };

/// Owned by value so inherited lists and Style copies do not keep scratch
/// or variable-expansion storage alive. Empty means explicit UA default.
pub const Computed = struct {
    count: u8 = 0,
    size: u16 = 0,
    entries: [max_families]Entry = @splat(.{}),
    bytes: [max_name_bytes]u8 = @splat(0),

    pub fn at(self: *const Computed, index: usize) ?Family {
        if (index >= self.count) return null;
        const entry = self.entries[index];
        if (entry.generic) |kind| return .{ .generic = kind };
        return .{ .name = self.bytes[entry.start..][0..entry.len] };
    }

    pub fn isDefault(self: *const Computed) bool {
        return self.count == 0;
    }

    fn append(self: *Computed, bytes: []const u8) Error!void {
        if (bytes.len > self.bytes.len - self.size) return error.FontFamilyLimit;
        @memcpy(self.bytes[self.size..][0..bytes.len], bytes);
        self.size += @intCast(bytes.len);
    }

    fn finish(self: *Computed, start: u16, kind: ?Generic) Error!void {
        if (self.count == self.entries.len) return error.FontFamilyLimit;
        self.entries[self.count] = .{ .start = start, .len = self.size - start, .generic = kind };
        self.count += 1;
    }
};

pub const Parsed = union(enum) { stack: Computed, directive: Directive };

pub const Face = u32;
pub const Registrar = struct {
    context: *const anyopaque,
    /// Host implements exact owned-face lookup, including any required Unicode
    /// case matching and coverage checks for this complete caller-chosen run.
    lookup: *const fn (*const anyopaque, Family, []const u21) ?Face,
    default: ?*const fn (*const anyopaque, []const u21) ?Face = null,
};

/// Return only a face explicitly provided by the caller. No ambient system
/// font probing, network font access, implicit generic map, or fake fallback.
pub fn resolve(stack: *const Computed, registrar: Registrar, scalars: []const u21) ?Face {
    if (stack.isDefault()) {
        if (registrar.default) |get_default| return get_default(registrar.context, scalars);
        return null;
    }
    for (0..stack.count) |index| {
        if (registrar.lookup(registrar.context, stack.at(index).?, scalars)) |face| return face;
    }
    return null;
}

fn generic(raw: []const u8) ?Generic {
    for ([_]struct { []const u8, Generic }{
        .{ "serif", .serif },           .{ "sans-serif", .sans_serif },       .{ "monospace", .monospace },
        .{ "cursive", .cursive },       .{ "fantasy", .fantasy },             .{ "system-ui", .system_ui },
        .{ "ui-serif", .ui_serif },     .{ "ui-sans-serif", .ui_sans_serif }, .{ "ui-monospace", .ui_monospace },
        .{ "ui-rounded", .ui_rounded }, .{ "emoji", .emoji },                 .{ "math", .math },
        .{ "fangsong", .fangsong },     .{ "-webkit-body", .webkit_body },
    }) |pair| {
        if (std.ascii.eqlIgnoreCase(raw, pair[0])) return pair[1];
    }
    return null;
}

fn directive(raw: []const u8) ?Directive {
    for ([_]struct { []const u8, Directive }{
        .{ "inherit", .inherit }, .{ "initial", .initial },           .{ "unset", .unset },
        .{ "revert", .revert },   .{ "revert-layer", .revert_layer },
    }) |pair| {
        if (std.ascii.eqlIgnoreCase(raw, pair[0])) return pair[1];
    }
    return null;
}

fn newline(ch: u8) bool {
    return ch == '\n' or ch == '\r' or ch == '\x0c';
}

fn whitespace(ch: u8) bool {
    return ch == ' ' or ch == '\t' or newline(ch);
}

fn nameStart(ch: u8) bool {
    return std.ascii.isAlphabetic(ch) or ch == '_' or ch == 0 or ch >= 0x80;
}

fn nameContinue(ch: u8) bool {
    return nameStart(ch) or std.ascii.isDigit(ch) or ch == '-';
}

fn hex(ch: u8) ?u21 {
    return switch (ch) {
        '0'...'9' => ch - '0',
        'a'...'f' => ch - 'a' + 10,
        'A'...'F' => ch - 'A' + 10,
        else => null,
    };
}

const Parser = struct {
    raw: []const u8,
    index: usize = 0,

    fn skip(p: *Parser) Error!void {
        while (p.index < p.raw.len) {
            if (whitespace(p.raw[p.index])) {
                p.index += 1;
            } else if (std.mem.startsWith(u8, p.raw[p.index..], "/*")) {
                const end = std.mem.indexOfPos(u8, p.raw, p.index + 2, "*/") orelse {
                    // CSS consumes an unclosed final comment to end of input.
                    p.index = p.raw.len;
                    return;
                };
                p.index = end + 2;
            } else return;
        }
    }

    fn consumeSpace(p: *Parser) void {
        if (p.raw[p.index] == '\r' and p.index + 1 < p.raw.len and p.raw[p.index + 1] == '\n') p.index += 1;
        p.index += 1;
    }

    fn plain(p: *Parser, out: *Computed) Error!void {
        const first = p.raw[p.index];
        if (first == 0) {
            p.index += 1;
            return out.append("\xef\xbf\xbd");
        }
        const sequence = std.unicode.utf8ByteSequenceLength(first) catch return error.UnsupportedSyntax;
        if (sequence > p.raw.len - p.index) return error.UnsupportedSyntax;
        try out.append(p.raw[p.index..][0..sequence]);
        p.index += sequence;
    }

    fn escape(p: *Parser, out: *Computed, in_string: bool) Error!void {
        p.index += 1; // backslash
        if (p.index == p.raw.len) return error.InvalidSyntax;
        if (newline(p.raw[p.index])) {
            if (!in_string) return error.InvalidSyntax;
            p.consumeSpace();
            return;
        }
        if (hex(p.raw[p.index]) == null) return p.plain(out);
        var scalar: u32 = 0;
        var digits: usize = 0;
        while (digits < 6 and p.index < p.raw.len) : (digits += 1) {
            const digit = hex(p.raw[p.index]) orelse break;
            scalar = scalar * 16 + digit;
            p.index += 1;
        }
        if (p.index < p.raw.len and whitespace(p.raw[p.index])) p.consumeSpace();
        if (scalar == 0 or scalar > 0x10ffff or (scalar >= 0xd800 and scalar <= 0xdfff)) scalar = 0xfffd;
        var encoded: [4]u8 = undefined;
        const size = std.unicode.utf8Encode(@intCast(scalar), &encoded) catch unreachable;
        try out.append(encoded[0..size]);
    }

    fn string(p: *Parser, out: *Computed) Error!void {
        const quote = p.raw[p.index];
        p.index += 1;
        while (p.index < p.raw.len) {
            const c = p.raw[p.index];
            if (c == quote) {
                p.index += 1;
                return;
            }
            if (newline(c)) return error.InvalidSyntax;
            if (c == '\\') try p.escape(out, true) else try p.plain(out);
        }
        // Bounded declarations require an explicit closing quote.
        return error.UnsupportedSyntax;
    }

    fn ident(p: *Parser, out: *Computed) Error!void {
        const first = p.raw[p.index];
        if (first == '-') {
            if (p.index + 1 == p.raw.len) return error.InvalidSyntax;
            const next = p.raw[p.index + 1];
            if (!nameStart(next) and next != '-' and next != '\\') return error.InvalidSyntax;
        } else if (!nameStart(first) and first != '\\') return error.InvalidSyntax;
        while (p.index < p.raw.len) {
            const c = p.raw[p.index];
            if (c == '\\') try p.escape(out, false) else if (nameContinue(c)) try p.plain(out) else break;
        }
        if (p.index < p.raw.len and p.raw[p.index] == '(') return error.UnsupportedSyntax;
    }

    fn atEnd(p: *const Parser) bool {
        return p.index == p.raw.len;
    }

    fn atBreak(p: *const Parser) bool {
        return p.atEnd() or p.raw[p.index] == ',';
    }
};

pub fn parse(raw: []const u8) Error!Parsed {
    if (raw.len > max_source_bytes) return error.FontFamilyLimit;
    if (!std.unicode.utf8ValidateSlice(raw)) return error.UnsupportedSyntax;
    var p: Parser = .{ .raw = raw };
    var list: Computed = .{};
    while (true) {
        try p.skip();
        if (p.atEnd()) return error.InvalidSyntax;
        const start = list.size;
        switch (p.raw[p.index]) {
            '\'', '"' => {
                try p.string(&list);
                try p.skip();
                if (!p.atBreak()) return error.InvalidSyntax;
                try list.finish(start, null);
            },
            else => {
                try p.ident(&list);
                const first = list.bytes[start..list.size];
                const keyword = directive(first);
                const reserved = std.ascii.eqlIgnoreCase(first, "default");
                const gen = generic(first);
                try p.skip();
                if (p.atBreak()) {
                    if (keyword) |wide| {
                        if (list.count == 0 and p.atEnd()) return .{ .directive = wide };
                        return error.InvalidSyntax;
                    }
                    if (reserved) return error.InvalidSyntax;
                    if (gen != null) {
                        @memset(list.bytes[start..list.size], 0);
                        list.size = start;
                    }
                    try list.finish(start, gen);
                } else {
                    if (gen != null) return error.InvalidSyntax;
                    while (!p.atBreak()) {
                        try list.append(" ");
                        try p.ident(&list);
                        try p.skip();
                    }
                    try list.finish(start, null);
                }
            },
        }
        if (p.atEnd()) return .{ .stack = list };
        p.index += 1;
    }
}

pub fn isImportant(raw: []const u8) bool {
    if (raw.len > max_source_bytes or !std.unicode.utf8ValidateSlice(raw)) return false;
    var p: Parser = .{ .raw = raw };
    p.skip() catch return false;
    if (p.atEnd()) return false;
    var token: Computed = .{};
    p.ident(&token) catch return false;
    p.skip() catch return false;
    return p.atEnd() and std.ascii.eqlIgnoreCase(token.bytes[0..token.size], "important");
}

/// Boundary-only scan for the surrounding declaration. Breaks only on a
/// top-level delimiter and never interprets the font value or a variable.
pub fn declarationDelimiter(raw: []const u8, needle: u8) Error!usize {
    var p: Parser = .{ .raw = raw };
    var delimiters: [32]u8 = undefined;
    var depth: usize = 0;
    var quoted: ?u8 = null;
    while (!p.atEnd()) {
        const ch = raw[p.index];
        if (ch == '\\') {
            p.index += 1;
            if (p.atEnd()) return error.InvalidSyntax;
            if (newline(raw[p.index])) {
                if (quoted == null) return error.InvalidSyntax;
                p.consumeSpace();
            } else p.index += 1;
            continue;
        }
        if (quoted) |quote| {
            if (ch == quote) quoted = null else if (newline(ch)) return error.InvalidSyntax;
            p.index += 1;
            continue;
        }
        if (std.mem.startsWith(u8, raw[p.index..], "/*")) {
            try p.skip();
            continue;
        }
        if (depth == 0 and ch == needle) return p.index;
        switch (ch) {
            '"', '\'' => quoted = ch,
            '(', '[', '{' => {
                if (depth == delimiters.len) return error.FontFamilyLimit;
                delimiters[depth] = switch (ch) {
                    '(' => ')',
                    '[' => ']',
                    else => '}',
                };
                depth += 1;
            },
            ')', ']', '}' => {
                if (depth == 0 or delimiters[depth - 1] != ch) return error.InvalidSyntax;
                depth -= 1;
            },
            else => {},
        }
        p.index += 1;
    }
    if (depth != 0 or quoted != null) return error.InvalidSyntax;
    return raw.len;
}

test "ordered font-family lists keep quoted generic names distinct and preserve string whitespace" {
    const list = (try parse("SYSTEM-UI, 'serif', Some/**/Multi  Name, serif, '  a,b  ', emoji")).stack;
    try std.testing.expectEqual(@as(u8, 6), list.count);
    try std.testing.expectEqual(Generic.system_ui, list.at(0).?.generic);
    try std.testing.expectEqualStrings("serif", list.at(1).?.name);
    try std.testing.expectEqualStrings("Some Multi Name", list.at(2).?.name);
    try std.testing.expectEqual(Generic.serif, list.at(3).?.generic);
    try std.testing.expectEqualStrings("  a,b  ", list.at(4).?.name);
    try std.testing.expectEqual(Generic.emoji, list.at(5).?.generic);
}

test "font-family CSS escapes decode before keyword interpretation" {
    const list = (try parse("s\\65 rif, \\31 23, 'Noto\\000020 Sans', foo\\,bar, 'line\\\r\ncontinue'")).stack;
    try std.testing.expectEqual(Generic.serif, list.at(0).?.generic);
    try std.testing.expectEqualStrings("123", list.at(1).?.name);
    try std.testing.expectEqualStrings("Noto Sans", list.at(2).?.name);
    try std.testing.expectEqualStrings("foo,bar", list.at(3).?.name);
    try std.testing.expectEqualStrings("linecontinue", list.at(4).?.name);
    try std.testing.expectEqual(Directive.inherit, (try parse("in\\68 erit/**/")).directive);
    try std.testing.expectEqualStrings("日本語", (try parse("日本語")).stack.at(0).?.name);
}

test "font-family rejects malformed lists and has exact bounded byte and list capacities" {
    for ([_][]const u8{ "", "serif,", ",serif", "A,,B", "inherit,serif", "serif display", "'x' y", "1A", "default", "A/B" }) |bad| {
        try std.testing.expectError(error.InvalidSyntax, parse(bad));
    }
    try std.testing.expectError(error.UnsupportedSyntax, parse("generic(fangsong)"));
    var names: [2 * max_families + 1]u8 = @splat('A');
    for (0..max_families) |i| names[2 * i + 1] = ',';
    try std.testing.expectEqual(max_families, (try parse(names[0 .. names.len - 2])).stack.count);
    try std.testing.expectError(error.FontFamilyLimit, parse(&names));
    const bytes: [max_name_bytes + 1]u8 = @splat('a');
    try std.testing.expectEqual(max_name_bytes, (try parse(bytes[0..max_name_bytes])).stack.size);
    try std.testing.expectError(error.FontFamilyLimit, parse(&bytes));
}

test "font registrar uses only provided ordered choices and leaves unregistered text unresolved" {
    const Fixture = struct {
        fn lookup(_: *const anyopaque, family: Family, scalars: []const u21) ?Face {
            if (scalars.len != 1 or scalars[0] != 'A') return null;
            return switch (family) {
                .name => |name| if (std.mem.eql(u8, name, "serif")) @as(Face, 7) else null,
                .generic => |kind| if (kind == .serif) @as(Face, 9) else null,
            };
        }
        fn fallback(_: *const anyopaque, _: []const u21) ?Face {
            return 11;
        }
    };
    const ctx: u8 = 0;
    const reg: Registrar = .{ .context = &ctx, .lookup = Fixture.lookup };
    const list = (try parse("Unavailable,'serif',serif")).stack;
    try std.testing.expectEqual(@as(?Face, 7), resolve(&list, reg, &.{'A'}));
    try std.testing.expectEqual(null, resolve(&list, reg, &.{0x6f22}));
    const second = (try parse("Unavailable,serif")).stack;
    try std.testing.expectEqual(@as(?Face, 9), resolve(&second, reg, &.{'A'}));
    const initial: Computed = .{};
    try std.testing.expectEqual(null, resolve(&initial, reg, &.{'A'}));
    var opt_in = reg;
    opt_in.default = Fixture.fallback;
    try std.testing.expectEqual(@as(?Face, 11), resolve(&initial, opt_in, &.{'A'}));
}

//! Certified font shorthand source parsing. Keep lexical limits and
//! rejection rules independent of cascade storage or declaration priorities.
const std = @import("std");
const font = @import("font_length.zig");
const FontFamily = @import("font_family.zig");
const TextStyle = @import("text_style.zig");
const LineHeight = @import("line_height.zig");

pub const Error = error{
    InvalidSyntax,
    UnsupportedValue,
    ComputedLengthLimit,
    ComputedLineHeightLimit,
    ComputedFontFamilyLimit,
};

pub fn fontBoundaryError(err: FontFamily.Error) Error {
    return switch (err) {
        error.FontFamilyLimit => error.ComputedFontFamilyLimit,
        error.InvalidSyntax => error.InvalidSyntax,
        error.UnsupportedSyntax => error.UnsupportedValue,
    };
}

// Only font subproperties that the certified renderer models are admitted.
// The parser validates every component before taking any cascade slot.
pub const FontShorthand = struct {
    size: []const u8,
    weight: []const u8 = "normal",
    leading: []const u8 = "normal",
    family: []const u8,
    wide: ?[]const u8 = null,

    const Cursor = struct {
        source: []const u8,
        cursor: usize = 0,

        fn trivia(self: *Cursor) Error!void {
            while (self.cursor < self.source.len) {
                if (std.mem.indexOfScalar(u8, " \t\r\n\x0c", self.source[self.cursor]) != null) {
                    self.cursor += 1;
                } else if (std.mem.startsWith(u8, self.source[self.cursor..], "/*")) {
                    self.cursor = (std.mem.indexOfPos(u8, self.source, self.cursor + 2, "*/") orelse return error.InvalidSyntax) + 2;
                } else return;
            }
        }

        fn next(self: *Cursor) Error!?[]const u8 {
            try self.trivia();
            if (self.cursor == self.source.len) return null;
            const start = self.cursor;
            if (self.source[self.cursor] == '/') {
                self.cursor += 1;
                return self.source[start..self.cursor];
            }
            var depth: usize = 0;
            while (self.cursor < self.source.len) : (self.cursor += 1) {
                const ch = self.source[self.cursor];
                if (depth == 0 and (std.mem.indexOfScalar(u8, " \t\r\n\x0c/", ch) != null)) break;
                if (std.mem.startsWith(u8, self.source[self.cursor..], "/*")) {
                    if (depth == 0) break;
                    self.cursor = (std.mem.indexOfPos(u8, self.source, self.cursor + 2, "*/") orelse return error.InvalidSyntax) + 1;
                    continue;
                }
                switch (ch) {
                    '(' => {
                        if (depth == 12) return error.ComputedLengthLimit;
                        depth += 1;
                    },
                    ')' => {
                        if (depth == 0) return error.InvalidSyntax;
                        depth -= 1;
                    },
                    '\\', '"', '\'' => return error.UnsupportedValue,
                    else => {},
                }
            }
            if (depth != 0 or self.cursor == start) return error.InvalidSyntax;
            return self.source[start..self.cursor];
        }
    };

    pub fn exactWord(token: []const u8, options: []const u8) bool {
        var it = std.mem.tokenizeScalar(u8, options, ' ');
        while (it.next()) |item| if (std.ascii.eqlIgnoreCase(item, token)) return true;
        return false;
    }

    pub fn parse(raw: []const u8) Error!FontShorthand {
        if (raw.len > FontFamily.max_source_bytes) return error.ComputedFontFamilyLimit;
        var parser: Cursor = .{ .source = raw };
        var tok = (try parser.next()) orelse return error.InvalidSyntax;
        if (exactWord(tok, "inherit initial unset revert revert-layer")) {
            try parser.trivia();
            if (parser.cursor != raw.len) return error.InvalidSyntax;
            return .{ .size = tok, .family = tok, .weight = tok, .leading = tok, .wide = tok };
        }
        var normal_count: usize = 0;
        var weight: ?[]const u8 = null;
        while (true) {
            if (exactWord(tok, "normal")) {
                normal_count += 1;
                if (normal_count > (if (weight != null) @as(usize, 3) else 4)) return error.InvalidSyntax;
            } else if (exactWord(tok, "italic oblique small-caps ultra-condensed extra-condensed condensed semi-condensed semi-expanded expanded extra-expanded ultra-expanded caption icon menu message-box small-caption status-bar")) {
                return error.UnsupportedValue;
            } else if (!exactWord(tok, "medium") and !std.mem.endsWith(u8, tok, "%")) {
                if (TextStyle.parseWeight(tok)) |parsed| {
                    if (parsed != .value or weight != null or normal_count > 3) return error.InvalidSyntax;
                    weight = tok;
                } else |_| break;
            } else break;
            tok = (try parser.next()) orelse return error.InvalidSyntax;
        }
        const size = tok;
        if (!exactWord(size, "medium")) _ = font.parseFontSizeWithLineUnits(size, .syntax) catch |err| switch (err) {
            error.InvalidSyntax => return error.InvalidSyntax,
            error.ExpressionLimit => return error.ComputedLengthLimit,
            else => return error.UnsupportedValue,
        };
        try parser.trivia();
        var leading: []const u8 = "normal";
        if (parser.cursor < raw.len and raw[parser.cursor] == '/') {
            parser.cursor += 1;
            leading = (try parser.next()) orelse return error.InvalidSyntax;
            _ = LineHeight.parse(leading) catch |err| switch (err) {
                error.InvalidSyntax => return error.InvalidSyntax,
                error.LineHeightLimit => return error.ComputedLineHeightLimit,
                else => return error.UnsupportedValue,
            };
        }
        try parser.trivia();
        const family = raw[parser.cursor..];
        const checked = FontFamily.parse(family) catch |err| return fontBoundaryError(err);
        if (checked != .stack) return error.InvalidSyntax;
        return .{ .size = size, .weight = weight orelse "normal", .leading = leading, .family = family };
    }
};
test "certified shorthand returns unchanged authored slices" {
    const p = try FontShorthand.parse(" normal/* weight */700 24px / 1.25 \"Noto Sans\", serif");
    try std.testing.expectEqualStrings("700", p.weight);
    try std.testing.expectEqualStrings("24px", p.size);
    try std.testing.expectEqualStrings("1.25", p.leading);
    try std.testing.expectEqualStrings("\"Noto Sans\", serif", p.family);
    try std.testing.expect(p.wide == null);
}

test "single CSS-wide value resets every certified shorthand component" {
    const p = try FontShorthand.parse(" /*escorted*/ REVERT-layer /*trailing*/ ");
    try std.testing.expectEqualStrings("REVERT-layer", p.wide.?);
    try std.testing.expectEqualStrings(p.wide.?, p.size);
    try std.testing.expectEqualStrings(p.wide.?, p.leading);
    try std.testing.expectEqualStrings(p.wide.?, p.weight);
    try std.testing.expectEqualStrings(p.wide.?, p.family);
    try std.testing.expectError(error.InvalidSyntax, FontShorthand.parse("inherit serif"));
}

test "invalid and unsupported are distinct, including precedence before font writes" {
    try std.testing.expectError(error.InvalidSyntax, FontShorthand.parse("700 600 24px serif"));
    try std.testing.expectError(error.InvalidSyntax, FontShorthand.parse("24px/"));
    try std.testing.expectError(error.InvalidSyntax, FontShorthand.parse("24px /* open comment"));
    try std.testing.expectError(error.UnsupportedValue, FontShorthand.parse("italic 24px serif"));
    try std.testing.expectError(error.UnsupportedValue, FontShorthand.parse("menu"));
    const oversized: [FontFamily.max_source_bytes + 1]u8 = @splat('x');
    try std.testing.expectError(error.ComputedFontFamilyLimit, FontShorthand.parse(&oversized));
}

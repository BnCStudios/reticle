//! CSS borders (CSS Backgrounds 3) and opacity (CSS Color 4) value boundaries.
//! https://www.w3.org/TR/css-backgrounds-3/#borders
//! https://www.w3.org/TR/css-color-4/#transparency
const std = @import("std");
const font = @import("font_length.zig");

pub const Side = enum { top, right, bottom, left };
pub const Style = enum { none, hidden, solid, double, groove, ridge, inset, outset, dashed, dotted };
pub const Group = enum { full, width, style, color };
pub const Logical = enum { inline_axis, block_axis, inline_start, inline_end, block_start, block_end };
pub const Property = struct {
    side: ?Side = null,
    logical: ?Logical = null,
    group: Group,

    pub fn forSide(self: Property, side: Side) bool {
        return self.logical == null and (self.side == null or self.side == side);
    }
};

pub fn property(name: []const u8) ?Property {
    if (std.ascii.eqlIgnoreCase(name, "border")) return .{ .group = .full };
    if (name.len <= 7 or !std.ascii.eqlIgnoreCase(name[0..7], "border-")) return null;
    const suffix = name[7..];
    inline for (std.enums.values(Side)) |side| {
        const word = @tagName(side);
        if (std.ascii.eqlIgnoreCase(suffix, word)) return .{ .side = side, .group = .full };
        if (suffix.len > word.len + 1 and suffix[word.len] == '-' and std.ascii.eqlIgnoreCase(suffix[0..word.len], word)) {
            return .{ .side = side, .group = group(suffix[word.len + 1 ..]) orelse return null };
        }
    }
    for ([_]struct { []const u8, Logical }{
        .{ "inline-start", .inline_start }, .{ "inline-end", .inline_end },
        .{ "block-start", .block_start },   .{ "block-end", .block_end },
        .{ "inline", .inline_axis },        .{ "block", .block_axis },
    }) |entry| {
        const word, const side = entry;
        if (std.ascii.eqlIgnoreCase(suffix, word)) return .{ .logical = side, .group = .full };
        if (suffix.len > word.len + 1 and suffix[word.len] == '-' and std.ascii.eqlIgnoreCase(suffix[0..word.len], word)) {
            if (group(suffix[word.len + 1 ..])) |part| return .{ .logical = side, .group = part };
        }
    }
    return .{ .group = group(suffix) orelse return null };
}

fn group(name: []const u8) ?Group {
    for ([_]Group{ .width, .style, .color }) |candidate| {
        if (std.ascii.eqlIgnoreCase(name, @tagName(candidate))) return candidate;
    }
    return null;
}

pub fn borderStyle(raw: []const u8) ?Style {
    for (std.enums.values(Style)) |style| {
        if (std.ascii.eqlIgnoreCase(raw, @tagName(style))) return style;
    }
    return null;
}

pub fn borderWidth(raw: []const u8) ?font.Length {
    for ([_]struct { []const u8, f64 }{ .{ "thin", 1 }, .{ "medium", 3 }, .{ "thick", 5 } }) |entry| {
        if (std.ascii.eqlIgnoreCase(raw, entry[0])) return .{ .unit = .px, .magnitude = entry[1] };
    }
    const length = font.parse(raw) orelse return null;
    return if (length.unit != .percent and length.magnitude >= 0) length else null;
}

pub const Tokens = struct {
    raw: []const u8,
    index: usize = 0,

    fn trivia(self: *Tokens) error{UnsupportedValue}!void {
        while (self.index < self.raw.len) {
            if (std.ascii.isWhitespace(self.raw[self.index])) {
                self.index += 1;
            } else if (std.mem.startsWith(u8, self.raw[self.index..], "/*")) {
                const end = std.mem.indexOfPos(u8, self.raw, self.index + 2, "*/") orelse return error.UnsupportedValue;
                self.index = end + 2;
            } else break;
        }
    }

    pub fn next(self: *Tokens) error{UnsupportedValue}!?[]const u8 {
        try self.trivia();
        if (self.index == self.raw.len) return null;
        const begin = self.index;
        var depth: usize = 0;
        while (self.index < self.raw.len) : (self.index += 1) {
            const ch = self.raw[self.index];
            if (depth == 0 and (std.ascii.isWhitespace(ch) or std.mem.startsWith(u8, self.raw[self.index..], "/*"))) break;
            if (ch == '(') {
                depth += 1;
                if (depth > 8) return error.UnsupportedValue;
            } else if (ch == ')') {
                if (depth == 0) return error.UnsupportedValue;
                depth -= 1;
            }
        }
        if (depth != 0) return error.UnsupportedValue;
        return self.raw[begin..self.index];
    }
};

pub fn opacity(raw: []const u8) error{ UnsupportedValue, InvalidSyntax }!f64 {
    const token = @import("line_height.zig").singleToken(raw) catch |err| switch (err) {
        error.InvalidSyntax => return error.InvalidSyntax,
        else => return error.UnsupportedValue,
    };
    if (token.len == 0) return error.InvalidSyntax;
    const percent = token[token.len - 1] == '%';
    const number = if (percent) token[0 .. token.len - 1] else token;
    // Validate the CSS numeric grammar on the unsigned portion. No dimensions,
    // Zig-only numeric forms, calc, or token rejoining are admitted.
    const magnitude = if (number.len != 0 and number[0] == '-') number[1..] else number;
    if (magnitude.len != 0 and (magnitude[0] == '-' or (number[0] == '-' and magnitude[0] == '+'))) return error.InvalidSyntax;
    const parsed = @import("line_height.zig").parse(magnitude) catch |err| switch (err) {
        error.InvalidSyntax, error.UnsupportedUnit => return error.InvalidSyntax,
        else => return error.UnsupportedValue,
    };
    if (parsed != .number) return error.InvalidSyntax;
    if (number[0] == '-') return 0;
    return @min(@as(f64, 1), if (percent) parsed.number / 100 else parsed.number);
}

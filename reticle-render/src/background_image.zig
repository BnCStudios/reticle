const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const value_tokens = @import("value_tokens.zig");
const image_fit = @import("image_fit.zig");

const splitWhitespaceOutsideParens = value_tokens.splitWhitespaceOutsideParens;
const Position2D = image_fit.Position2D;

pub const BackgroundRepeat = enum(u8) {
    repeat,
    repeat_x,
    repeat_y,
    no_repeat,
};

pub fn parseBackgroundRepeat(raw: []const u8) BackgroundRepeat {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "repeat-x")) return .repeat_x;
    if (std.ascii.eqlIgnoreCase(s, "repeat-y")) return .repeat_y;
    var words = std.mem.tokenizeAny(u8, s, " \t\r\n\x0c");
    const across = !std.ascii.eqlIgnoreCase(words.next() orelse return .repeat, "no-repeat");
    const down = if (words.next()) |word| !std.ascii.eqlIgnoreCase(word, "no-repeat") else across;
    if (across) return if (down) .repeat else .repeat_x;
    return if (down) .repeat_y else .no_repeat;
}

pub const BackgroundSize = union(enum) {
    auto,
    cover,
    contain,
    explicit: struct {
        w: layout_mod.Length = .auto,
        h: layout_mod.Length = .auto,
    },
};

pub fn parseBackgroundSize(raw: []const u8, len_ctx: css_mod.LengthContext) BackgroundSize {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(s, "cover")) return .cover;
    if (std.ascii.eqlIgnoreCase(s, "contain")) return .contain;

    var tokens: [2][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(s, &tokens);
    if (count == 0) return .auto;
    const w = parseBgSizeDim(tokens[0], len_ctx);
    const h = if (count == 2) parseBgSizeDim(tokens[1], len_ctx) else layout_mod.Length.auto;
    return .{ .explicit = .{ .w = w, .h = h } };
}

fn parseBgSizeDim(tok: []const u8, len_ctx: css_mod.LengthContext) layout_mod.Length {
    const s = css_mod.parser.trimCss(tok);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(s, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(s, "max-content")) return .max_content;
    if (std.ascii.eqlIgnoreCase(s, "fit-content")) return .{ .fit_content = 0.0 };
    if (s.len >= 13 and std.ascii.startsWithIgnoreCase(s, "fit-content(") and s[s.len - 1] == ')') {
        const inner = css_mod.parser.trimCss(s[12 .. s.len - 1]);
        if (css_mod.values.parseLength(inner)) |lim| {
            const px = lim.toPx(len_ctx);
            if (std.math.isFinite(px) and px > 0.0) return .{ .fit_content = px };
        }
        return .{ .fit_content = 0.0 };
    }
    const l = css_mod.values.parseLength(s) orelse return .auto;
    if (!std.math.isFinite(l.value) or l.value < 0.0) return .auto;
    return switch (l.unit) {
        .percent => .{ .pct = l.value },
        else => .{ .px = l.toPx(len_ctx) },
    };
}

pub const BackgroundImageSpec = struct {
    image_id: u32 = 0,
    repeat: BackgroundRepeat = .repeat,
    size: BackgroundSize = .auto,
    position: Position2D = Position2D.top_left,
    /// Placed in the viewport instead of the box.
    is_fixed: bool = false,
};

/// The address in the first `url()` of a value, without quotes and escapes.
pub fn urlOf(a: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]const u8 {
    var tokens = css_mod.Tokenizer.init(value, .{}) catch return null;
    while (true) {
        const token = tokens.next() catch return null;
        if (token.kind == .eof) return null;
        if (token.kind == .url) return try textOf(a, token.text);
    }
}

/// What a whole `url()` names.
pub fn textOf(a: std.mem.Allocator, url: []const u8) std.mem.Allocator.Error![]const u8 {
    const closed = std.mem.cutSuffix(u8, url["url(".len..], ")") orelse url["url(".len..];
    const inner = css_mod.parser.trimCss(closed);
    if (std.mem.findScalar(u8, inner, '\\') != null) return css_mod.parser.unescapeString(a, inner);
    const is_quoted = inner.len > 1 and (inner[0] == '"' or inner[0] == '\'') and inner[inner.len - 1] == inner[0];
    return if (is_quoted) inner[1 .. inner.len - 1] else inner;
}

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
};

/// Extracts the inner URL from a CSS `url(...)` expression, stripping optional quotes.
pub fn extractCssUrl(raw: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (i + 4 <= raw.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(raw[i .. i + 4], "url(")) {
            var pos = i + 4;
            while (pos < raw.len and std.ascii.isWhitespace(raw[pos])) : (pos += 1) {}
            if (pos >= raw.len) return null;
            if (raw[pos] == '"' or raw[pos] == '\'') {
                const quote = raw[pos];
                pos += 1;
                const start = pos;
                while (pos < raw.len and raw[pos] != quote) : (pos += 1) {}
                if (pos >= raw.len) return null;
                return raw[start..pos];
            } else {
                const start = pos;
                while (pos < raw.len and raw[pos] != ')') : (pos += 1) {}
                if (pos >= raw.len) return null;
                return css_mod.parser.trimCss(raw[start..pos]);
            }
        }
    }
    return null;
}

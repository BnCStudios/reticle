const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");
const value_tokens = @import("value_tokens.zig");
const filters = @import("filters.zig");

const splitWhitespaceOutsideParens = value_tokens.splitWhitespaceOutsideParens;
const max_filter_blur_px = filters.max_filter_blur_px;

pub const max_text_shadows_per_node: usize = 8;
pub const max_text_shadows_total: usize = 1024;

pub const TextDecoration = struct {
    underline: bool = false,
    line_through: bool = false,
    overline: bool = false,
    color: ?layout_mod.Color = null,
    thickness: f32 = 0.0, // 0 = auto (~max(1, font_size / 14))
    /// Set for the box that has it, and not for those inside, which pass it on.
    is_own: bool = false,

    pub fn any(self: TextDecoration) bool {
        return self.underline or self.line_through or self.overline;
    }
};

pub fn parseTextDecoration(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    base: TextDecoration,
) TextDecoration {
    return parseTextDecorationWithScheme(raw, current_color, len_ctx, base, .light);
}

pub fn parseTextDecorationWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    base: TextDecoration,
    scheme: css_mod.ColorScheme,
) TextDecoration {
    var out = base;
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return out;

    var tokens: [8][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(s, &tokens);
    var saw_line = false;
    var cleared = false;

    for (tokens[0..count]) |tok| {
        if (std.ascii.eqlIgnoreCase(tok, "none")) {
            out.underline = false;
            out.line_through = false;
            out.overline = false;
            cleared = true;
            saw_line = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "underline")) {
            if (!saw_line and !cleared) {
                out.underline = false;
                out.line_through = false;
                out.overline = false;
            }
            out.underline = true;
            saw_line = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "line-through")) {
            if (!saw_line and !cleared) {
                out.underline = false;
                out.line_through = false;
                out.overline = false;
            }
            out.line_through = true;
            saw_line = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "overline")) {
            if (!saw_line and !cleared) {
                out.underline = false;
                out.line_through = false;
                out.overline = false;
            }
            out.overline = true;
            saw_line = true;
        } else if (css_mod.values.parseLength(tok)) |l| {
            if (l.unit != .percent) {
                const px = l.toPx(len_ctx);
                if (std.math.isFinite(px) and px > 0.0) {
                    out.thickness = std.math.clamp(px, 0.5, 32.0);
                }
            }
        } else if (css_mod.values.parseColorWithScheme(tok, scheme)) |cv| {
            out.color = switch (cv) {
                .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                .transparent => layout_mod.Color.transparent,
                .current_color => current_color,
            };
        }
    }
    out.is_own = saw_line and out.any();
    return out;
}

pub const TextShadow = struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    color: layout_mod.Color = layout_mod.Color.black,
};

pub const TextShadowSlice = struct {
    start: u32 = 0,
    len: u16 = 0,
};

pub fn parseTextShadow(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    out: []TextShadow,
) usize {
    return parseTextShadowWithScheme(raw, current_color, len_ctx, out, .light);
}

pub fn parseTextShadowWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    out: []TextShadow,
    scheme: css_mod.ColorScheme,
) usize {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "none")) return 0;

    var count: usize = 0;
    var start: usize = 0;
    var depth: usize = 0;
    var i: usize = 0;
    while (i <= s.len) : (i += 1) {
        const at_end = (i == s.len);
        if (!at_end) {
            if (s[i] == '(') depth += 1 else if (s[i] == ')' and depth > 0) depth -= 1;
        }
        if (at_end or (s[i] == ',' and depth == 0)) {
            const seg = css_mod.parser.trimCss(s[start..i]);
            if (seg.len > 0 and count < out.len) {
                if (parseSingleTextShadow(seg, current_color, len_ctx, scheme)) |sh| {
                    out[count] = sh;
                    count += 1;
                } else {
                    return 0;
                }
            }
            start = i + 1;
        }
    }
    return count;
}

fn parseSingleTextShadow(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?TextShadow {
    var tokens: [6][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(raw, &tokens);
    if (count < 2) return null;

    var lengths: [3]f32 = .{ 0.0, 0.0, 0.0 };
    var len_count: usize = 0;
    var color: layout_mod.Color = current_color;
    var has_color = false;

    for (tokens[0..count]) |tok| {
        if (css_mod.values.parseLength(tok)) |l| {
            if (l.unit == .percent or len_count >= 3) return null;
            const px = l.toPx(len_ctx);
            if (!std.math.isFinite(px)) return null;
            lengths[len_count] = px;
            len_count += 1;
        } else if (css_mod.values.parseColorWithScheme(tok, scheme)) |cv| {
            if (has_color) return null;
            color = switch (cv) {
                .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                .transparent => layout_mod.Color.transparent,
                .current_color => current_color,
            };
            has_color = true;
        } else {
            return null;
        }
    }
    if (len_count < 2 or lengths[2] < 0.0) return null;
    return .{
        .offset_x = std.math.clamp(lengths[0], -256.0, 256.0),
        .offset_y = std.math.clamp(lengths[1], -256.0, 256.0),
        .blur_radius = std.math.clamp(lengths[2], 0.0, max_filter_blur_px),
        .color = color,
    };
}

pub const TextOverflow = enum(u8) {
    clip,
    ellipsis,
};

pub fn parseTextOverflow(raw: []const u8) TextOverflow {
    const s = css_mod.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "ellipsis")) return .ellipsis;
    return .clip;
}

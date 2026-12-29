const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");
const box_shadow = @import("box_shadow.zig");
const value_tokens = @import("value_tokens.zig");

const max_shadow_input_bytes = box_shadow.max_shadow_input_bytes;
const splitTopLevelWhitespace = value_tokens.splitTopLevelWhitespace;

pub const max_outline_width_px: f32 = 256.0;
pub const max_outline_offset_px: f32 = 256.0;

/// Supported CSS border line styles for rasterization.
pub const BorderLineStyle = enum(u8) {
    none,
    hidden,
    solid,
    dashed,
    dotted,

    pub fn isVisible(self: BorderLineStyle) bool {
        return self != .none and self != .hidden;
    }
};

/// Per-edge CSS `border-*-style` specification.
pub const BorderEdgeStyles = struct {
    top: BorderLineStyle = .solid,
    right: BorderLineStyle = .solid,
    bottom: BorderLineStyle = .solid,
    left: BorderLineStyle = .solid,

    pub fn isAllSolid(self: BorderEdgeStyles) bool {
        return self.top == .solid and self.right == .solid and
            self.bottom == .solid and self.left == .solid;
    }

    pub fn anyVisible(self: BorderEdgeStyles) bool {
        return self.top.isVisible() or self.right.isVisible() or
            self.bottom.isVisible() or self.left.isVisible();
    }
};

/// Per-edge CSS border widths (in pixels).
pub const BorderWidths = struct {
    top: f32 = 0.0,
    right: f32 = 0.0,
    bottom: f32 = 0.0,
    left: f32 = 0.0,

    pub fn isUniform(self: BorderWidths) bool {
        return @abs(self.top - self.right) <= 1e-4 and
            @abs(self.top - self.bottom) <= 1e-4 and
            @abs(self.top - self.left) <= 1e-4;
    }

    pub fn maxWidth(self: BorderWidths) f32 {
        return @max(@max(self.top, self.right), @max(self.bottom, self.left));
    }
};

/// Per-edge CSS border colors.
pub const BorderColors = struct {
    top: ?layout_mod.Color = null,
    right: ?layout_mod.Color = null,
    bottom: ?layout_mod.Color = null,
    left: ?layout_mod.Color = null,

    pub fn forEdge(self: BorderColors, comptime edge: enum { top, right, bottom, left }, fallback: layout_mod.Color) layout_mod.Color {
        return switch (edge) {
            .top => self.top orelse fallback,
            .right => self.right orelse fallback,
            .bottom => self.bottom orelse fallback,
            .left => self.left orelse fallback,
        };
    }
};

/// Parsed CSS `outline` + `outline-offset` specification.
/// Outlines paint outside the border box, do not affect layout, and do not
/// participate in pointer hit-testing.
pub const OutlineSpec = struct {
    width: f32 = 3.0,
    style: BorderLineStyle = .none,
    color: ?layout_mod.Color = null,
    offset: f32 = 0.0,

    pub fn isVisible(self: OutlineSpec) bool {
        return self.style.isVisible() and
            std.math.isFinite(self.width) and
            self.width > 0.0;
    }

    pub fn resolvedColor(self: OutlineSpec, fallback: layout_mod.Color) layout_mod.Color {
        return self.color orelse fallback;
    }

    pub fn outerExtent(self: OutlineSpec) f32 {
        if (!self.isVisible()) return 0.0;
        const off = if (std.math.isFinite(self.offset)) self.offset else 0.0;
        return @max(0.0, off + self.width);
    }
};

/// Parses CSS `outline` shorthand (`<outline-width> || <outline-style> || <outline-color>`).
pub fn parseOutlineShorthand(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
) ?OutlineSpec {
    return parseOutlineShorthandWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseOutlineShorthandWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?OutlineSpec {
    if (raw.len == 0 or raw.len > max_shadow_input_bytes) return null;
    const trimmed = css_mod.parser.trimCss(raw);
    if (trimmed.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(trimmed, "none")) {
        return .{ .width = 0.0, .style = .none, .color = null, .offset = 0.0 };
    }

    var tokens: [6][]const u8 = undefined;
    const tok_count = splitTopLevelWhitespace(trimmed, &tokens) orelse return null;
    if (tok_count == 0 or tok_count > 3) return null;

    var spec: OutlineSpec = .{};
    var has_width = false;
    var has_style = false;
    var has_color = false;

    for (tokens[0..tok_count]) |tok| {
        if (!has_style) {
            if (parseBorderLineStyle(tok)) |st| {
                spec.style = st;
                has_style = true;
                continue;
            }
            if (std.ascii.eqlIgnoreCase(tok, "auto")) {
                spec.style = .solid;
                has_style = true;
                continue;
            }
        }
        if (!has_width) {
            if (parseBorderWidthToken(tok, len_ctx)) |w| {
                spec.width = std.math.clamp(w, 0.0, max_outline_width_px);
                has_width = true;
                continue;
            }
        }
        if (!has_color) {
            if (std.ascii.eqlIgnoreCase(tok, "invert")) {
                spec.color = current_color;
                has_color = true;
                continue;
            }
            if (css_mod.values.parseColorWithScheme(tok, scheme)) |cv| {
                spec.color = switch (cv) {
                    .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                    .transparent => layout_mod.Color.transparent,
                    .current_color => current_color,
                };
                has_color = true;
                continue;
            }
        }
        return null;
    }

    if (!has_style and !has_width and !has_color) return null;
    return spec;
}

/// Parses CSS `outline-offset` (may be negative or positive, clamped to `[-max_outline_offset_px, max_outline_offset_px]`).
pub fn parseOutlineOffset(raw: []const u8, len_ctx: css_mod.LengthContext) ?f32 {
    const trimmed = css_mod.parser.trimCss(raw);
    if (trimmed.len == 0) return null;
    const v = css_mod.values.parseLength(trimmed) orelse return null;
    const px = v.toPx(len_ctx);
    if (!std.math.isFinite(px)) return null;
    return std.math.clamp(px, -max_outline_offset_px, max_outline_offset_px);
}

/// Parses a single CSS `border-*-style` keyword.
pub fn parseBorderLineStyle(raw: []const u8) ?BorderLineStyle {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "none")) return .none;
    if (std.ascii.eqlIgnoreCase(s, "hidden")) return .hidden;
    if (std.ascii.eqlIgnoreCase(s, "solid")) return .solid;
    if (std.ascii.eqlIgnoreCase(s, "dashed")) return .dashed;
    if (std.ascii.eqlIgnoreCase(s, "dotted")) return .dotted;
    if (std.ascii.eqlIgnoreCase(s, "double") or
        std.ascii.eqlIgnoreCase(s, "groove") or
        std.ascii.eqlIgnoreCase(s, "ridge") or
        std.ascii.eqlIgnoreCase(s, "inset") or
        std.ascii.eqlIgnoreCase(s, "outset"))
    {
        return .solid;
    }
    return null;
}

/// Parses CSS `border-style` shorthand (1..4 values: top, right, bottom, left).
pub fn parseBorderStyleShorthand(raw: []const u8) ?BorderEdgeStyles {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;
    var vals: [4]BorderLineStyle = undefined;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(u8, s, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (count >= 4) return null;
        vals[count] = parseBorderLineStyle(tok) orelse return null;
        count += 1;
    }
    return switch (count) {
        1 => .{ .top = vals[0], .right = vals[0], .bottom = vals[0], .left = vals[0] },
        2 => .{ .top = vals[0], .right = vals[1], .bottom = vals[0], .left = vals[1] },
        3 => .{ .top = vals[0], .right = vals[1], .bottom = vals[2], .left = vals[1] },
        4 => .{ .top = vals[0], .right = vals[1], .bottom = vals[2], .left = vals[3] },
        else => null,
    };
}

/// Parses a single CSS `border-*-width` token (keyword `thin`/`medium`/`thick` or non-negative length).
pub fn parseBorderWidthToken(raw: []const u8, len_ctx: css_mod.LengthContext) ?f32 {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "thin")) return 1.0;
    if (std.ascii.eqlIgnoreCase(s, "medium")) return 3.0;
    if (std.ascii.eqlIgnoreCase(s, "thick")) return 5.0;
    const len = css_mod.values.parseLength(s) orelse return null;
    if (!std.math.isFinite(len.value) or len.value < 0.0) return null;
    const px = len.toPx(len_ctx);
    return if (std.math.isFinite(px) and px >= 0.0) px else null;
}

/// Parses CSS `border-width` shorthand (1..4 values).
pub fn parseBorderWidthShorthand(raw: []const u8, len_ctx: css_mod.LengthContext) ?BorderWidths {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;
    var vals: [4]f32 = undefined;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(u8, s, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (count >= 4) return null;
        vals[count] = parseBorderWidthToken(tok, len_ctx) orelse return null;
        count += 1;
    }
    return switch (count) {
        1 => .{ .top = vals[0], .right = vals[0], .bottom = vals[0], .left = vals[0] },
        2 => .{ .top = vals[0], .right = vals[1], .bottom = vals[0], .left = vals[1] },
        3 => .{ .top = vals[0], .right = vals[1], .bottom = vals[2], .left = vals[1] },
        4 => .{ .top = vals[0], .right = vals[1], .bottom = vals[2], .left = vals[3] },
        else => null,
    };
}

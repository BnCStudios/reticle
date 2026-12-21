const std = @import("std");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");

pub const max_shadows_per_node: usize = 16;
pub const max_shadow_layers_total: usize = 512;
pub const max_shadow_input_bytes: usize = 16 * 1024;
pub const max_shadow_blur_px: f32 = 128.0;
pub const max_shadow_spread_px: f32 = 256.0;
pub const max_shadow_offset_px: f32 = 2048.0;
pub const max_outline_width_px: f32 = 256.0;
pub const max_outline_offset_px: f32 = 256.0;

/// A single parsed CSS `box-shadow` layer (outer or inset).
pub const BoxShadow = struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    spread_radius: f32 = 0.0,
    color: layout_v2.Color = layout_v2.Color.black,
    inset: bool = false,
};

/// Contiguous slice reference into `PageContext.shadows`.
pub const ShadowSlice = struct {
    start: u32 = 0,
    len: u8 = 0,

    pub fn isEmpty(self: ShadowSlice) bool {
        return self.len == 0;
    }
};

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
    top: ?layout_v2.Color = null,
    right: ?layout_v2.Color = null,
    bottom: ?layout_v2.Color = null,
    left: ?layout_v2.Color = null,

    pub fn forEdge(self: BorderColors, comptime edge: enum { top, right, bottom, left }, fallback: layout_v2.Color) layout_v2.Color {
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
    color: ?layout_v2.Color = null,
    offset: f32 = 0.0,

    pub fn isVisible(self: OutlineSpec) bool {
        return self.style.isVisible() and
            std.math.isFinite(self.width) and
            self.width > 0.0;
    }

    pub fn resolvedColor(self: OutlineSpec, fallback: layout_v2.Color) layout_v2.Color {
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
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
) ?OutlineSpec {
    return parseOutlineShorthandWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseOutlineShorthandWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?OutlineSpec {
    if (raw.len == 0 or raw.len > max_shadow_input_bytes) return null;
    const trimmed = css_v2.parser.trimCss(raw);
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
            if (css_v2.values.parseColorWithScheme(tok, scheme)) |cv| {
                spec.color = switch (cv) {
                    .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                    .transparent => layout_v2.Color.transparent,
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
pub fn parseOutlineOffset(raw: []const u8, len_ctx: css_v2.LengthContext) ?f32 {
    const trimmed = css_v2.parser.trimCss(raw);
    if (trimmed.len == 0) return null;
    const v = css_v2.values.parseLength(trimmed) orelse return null;
    const px = v.toPx(len_ctx);
    if (!std.math.isFinite(px)) return null;
    return std.math.clamp(px, -max_outline_offset_px, max_outline_offset_px);
}

/// Parses a CSS `box-shadow` value into `out` (returns layer count, 0 on `none` or invalid).
pub fn parseBoxShadow(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    out: *[max_shadows_per_node]BoxShadow,
) usize {
    return parseBoxShadowWithScheme(raw, current_color, len_ctx, out, .light);
}

pub fn parseBoxShadowWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    out: *[max_shadows_per_node]BoxShadow,
    scheme: css_v2.ColorScheme,
) usize {
    if (raw.len == 0 or raw.len > max_shadow_input_bytes) return 0;
    const trimmed = css_v2.parser.trimCss(raw);
    if (trimmed.len == 0 or std.ascii.eqlIgnoreCase(trimmed, "none")) return 0;

    var layers: [max_shadows_per_node][]const u8 = undefined;
    const layer_count = splitTopLevelCommas(trimmed, &layers) orelse return 0;
    if (layer_count == 0) return 0;

    var count: usize = 0;
    for (layers[0..layer_count]) |layer_str| {
        const parsed = parseSingleShadow(layer_str, current_color, len_ctx, scheme) orelse return 0;
        out[count] = parsed;
        count += 1;
    }
    return count;
}

fn parseSingleShadow(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?BoxShadow {
    var tokens: [8][]const u8 = undefined;
    const tok_count = splitTopLevelWhitespace(raw, &tokens) orelse return null;
    if (tok_count < 2) return null;

    var inset = false;
    var has_color = false;
    var color = current_color;
    var lengths: [4]f32 = .{ 0.0, 0.0, 0.0, 0.0 };
    var len_count: usize = 0;
    var in_lengths = false;
    var finished_lengths = false;

    for (tokens[0..tok_count]) |tok| {
        if (std.ascii.eqlIgnoreCase(tok, "inset")) {
            if (inset) return null;
            if (in_lengths) finished_lengths = true;
            inset = true;
            continue;
        }
        if (parseShadowLength(tok, len_ctx)) |px| {
            if (finished_lengths or len_count >= 4) return null;
            in_lengths = true;
            lengths[len_count] = px;
            len_count += 1;
            continue;
        }
        if (css_v2.values.parseColorWithScheme(tok, scheme)) |cv| {
            if (has_color) return null;
            if (in_lengths) finished_lengths = true;
            has_color = true;
            color = switch (cv) {
                .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                .transparent => layout_v2.Color.transparent,
                .current_color => current_color,
            };
            continue;
        }
        return null;
    }

    if (len_count < 2) return null;
    // CSS Backgrounds & Borders 3: negative blur-radius is invalid.
    if (len_count >= 3 and lengths[2] < 0.0) return null;

    return .{
        .offset_x = std.math.clamp(lengths[0], -max_shadow_offset_px, max_shadow_offset_px),
        .offset_y = std.math.clamp(lengths[1], -max_shadow_offset_px, max_shadow_offset_px),
        .blur_radius = if (len_count >= 3) std.math.clamp(lengths[2], 0.0, max_shadow_blur_px) else 0.0,
        .spread_radius = if (len_count >= 4) std.math.clamp(lengths[3], -max_shadow_spread_px, max_shadow_spread_px) else 0.0,
        .color = color,
        .inset = inset,
    };
}

fn parseShadowLength(tok: []const u8, len_ctx: css_v2.LengthContext) ?f32 {
    const len = css_v2.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value)) return null;
    if (len.unit == .percent) return null;
    const px = len.toPx(len_ctx);
    return if (std.math.isFinite(px)) px else null;
}

/// Parses a single CSS `border-*-style` keyword.
pub fn parseBorderLineStyle(raw: []const u8) ?BorderLineStyle {
    const s = css_v2.parser.trimCss(raw);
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
    const s = css_v2.parser.trimCss(raw);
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
pub fn parseBorderWidthToken(raw: []const u8, len_ctx: css_v2.LengthContext) ?f32 {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "thin")) return 1.0;
    if (std.ascii.eqlIgnoreCase(s, "medium")) return 3.0;
    if (std.ascii.eqlIgnoreCase(s, "thick")) return 5.0;
    const len = css_v2.values.parseLength(s) orelse return null;
    if (!std.math.isFinite(len.value) or len.value < 0.0) return null;
    const px = len.toPx(len_ctx);
    return if (std.math.isFinite(px) and px >= 0.0) px else null;
}

/// Parses CSS `border-width` shorthand (1..4 values).
pub fn parseBorderWidthShorthand(raw: []const u8, len_ctx: css_v2.LengthContext) ?BorderWidths {
    const s = css_v2.parser.trimCss(raw);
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

/// Computes the 3 box-blur half-radii that approximate a Gaussian blur with
/// `sigma = blur_radius * 0.5` (W3C / Kovesi 3-pass box approximation).
pub fn gaussianBoxRadii(blur_radius: f32) [3]u32 {
    if (!std.math.isFinite(blur_radius) or blur_radius <= 0.0) return .{ 0, 0, 0 };
    const clamped = std.math.clamp(blur_radius, 0.0, max_shadow_blur_px);
    const sigma = clamped * 0.5;
    if (sigma < 0.35) return .{ 0, 0, 0 };

    // Ideal box width w_ideal = sqrt((12 * sigma^2 / 3) + 1) = sqrt(4 * sigma^2 + 1).
    const w_ideal = @sqrt(4.0 * sigma * sigma + 1.0);
    var wl: i32 = @intFromFloat(@floor(w_ideal));
    if (@mod(wl, 2) == 0) wl -= 1;
    if (wl < 1) wl = 1;
    const wu: i32 = wl + 2;

    const wl_f: f32 = @floatFromInt(wl);
    const m_ideal = (12.0 * sigma * sigma - 3.0 * wl_f * wl_f - 12.0 * wl_f - 9.0) / (-4.0 * wl_f - 4.0);
    const m: i32 = @intFromFloat(@round(std.math.clamp(m_ideal, 0.0, 3.0)));

    var radii: [3]u32 = undefined;
    var i: i32 = 0;
    while (i < 3) : (i += 1) {
        const w = if (i < m) wl else wu;
        radii[@intCast(i)] = @intCast(@divTrunc(@max(1, w) - 1, 2));
    }
    return radii;
}

/// Runs a deterministic, bounded 3-pass separable box blur over a single-channel
/// alpha buffer `alpha` (`w * h` bytes), using `scratch` (`w * h` bytes).
/// Pixels outside the buffer clamp to `edge_fill` (0 for outer shadows, 255 for inset shadows).
pub fn blurAlphaSeparable(
    alpha: []u8,
    scratch: []u8,
    w: usize,
    h: usize,
    blur_radius: f32,
    edge_fill: u8,
) void {
    if (w == 0 or h == 0 or alpha.len < w * h or scratch.len < w * h) return;
    const radii = gaussianBoxRadii(blur_radius);
    for (radii) |rad| {
        if (rad == 0) continue;
        boxBlurHorizontal(alpha, scratch, w, h, rad, edge_fill);
        boxBlurVertical(scratch, alpha, w, h, rad, edge_fill);
    }
}

fn boxBlurHorizontal(src: []const u8, dst: []u8, w: usize, h: usize, radius: u32, edge_fill: u8) void {
    const r: isize = @intCast(radius);
    const win: u32 = radius * 2 + 1;
    const half_win: u32 = win / 2;
    const wi: isize = @intCast(w);

    var y: usize = 0;
    while (y < h) : (y += 1) {
        const row = y * w;
        var sum: u32 = 0;
        var k: isize = -r;
        while (k <= r) : (k += 1) {
            sum += if (k < 0 or k >= wi) edge_fill else src[row + @as(usize, @intCast(k))];
        }
        var x: isize = 0;
        while (x < wi) : (x += 1) {
            dst[row + @as(usize, @intCast(x))] = @intCast((sum + half_win) / win);
            const out_x = x - r;
            const in_x = x + r + 1;
            const out_v: u32 = if (out_x < 0 or out_x >= wi) edge_fill else src[row + @as(usize, @intCast(out_x))];
            const in_v: u32 = if (in_x < 0 or in_x >= wi) edge_fill else src[row + @as(usize, @intCast(in_x))];
            sum = sum + in_v - out_v;
        }
    }
}

fn boxBlurVertical(src: []const u8, dst: []u8, w: usize, h: usize, radius: u32, edge_fill: u8) void {
    const r: isize = @intCast(radius);
    const win: u32 = radius * 2 + 1;
    const half_win: u32 = win / 2;
    const hi: isize = @intCast(h);

    var x: usize = 0;
    while (x < w) : (x += 1) {
        var sum: u32 = 0;
        var k: isize = -r;
        while (k <= r) : (k += 1) {
            sum += if (k < 0 or k >= hi) edge_fill else src[@as(usize, @intCast(k)) * w + x];
        }
        var y: isize = 0;
        while (y < hi) : (y += 1) {
            dst[@as(usize, @intCast(y)) * w + x] = @intCast((sum + half_win) / win);
            const out_y = y - r;
            const in_y = y + r + 1;
            const out_v: u32 = if (out_y < 0 or out_y >= hi) edge_fill else src[@as(usize, @intCast(out_y)) * w + x];
            const in_v: u32 = if (in_y < 0 or in_y >= hi) edge_fill else src[@as(usize, @intCast(in_y)) * w + x];
            sum = sum + in_v - out_v;
        }
    }
}

fn splitTopLevelCommas(s: []const u8, out: [][]const u8) ?usize {
    var count: usize = 0;
    var depth: usize = 0;
    var start: usize = 0;

    for (s, 0..) |c, i| {
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            if (depth == 0) return null;
            depth -= 1;
        } else if (c == ',' and depth == 0) {
            if (count >= out.len) return null;
            const part = css_v2.parser.trimCss(s[start..i]);
            if (part.len == 0) return null;
            out[count] = part;
            count += 1;
            start = i + 1;
        }
    }
    if (depth != 0) return null;
    if (count >= out.len) return null;
    const tail = css_v2.parser.trimCss(s[start..]);
    if (tail.len == 0) return null;
    out[count] = tail;
    count += 1;
    return count;
}

fn splitTopLevelWhitespace(s: []const u8, out: [][]const u8) ?usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        while (i < s.len and isCssSpace(s[i])) : (i += 1) {}
        if (i >= s.len) break;
        if (count >= out.len) return null;
        const start = i;
        var depth: usize = 0;
        while (i < s.len) : (i += 1) {
            if (s[i] == '(') {
                depth += 1;
            } else if (s[i] == ')') {
                if (depth == 0) return null;
                depth -= 1;
            } else if (isCssSpace(s[i]) and depth == 0) {
                break;
            }
        }
        if (depth != 0) return null;
        out[count] = s[start..i];
        count += 1;
    }
    return count;
}

fn isCssSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}

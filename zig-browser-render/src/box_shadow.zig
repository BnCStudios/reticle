const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");
const value_tokens = @import("value_tokens.zig");

const splitTopLevelCommas = value_tokens.splitTopLevelCommas;
const splitTopLevelWhitespace = value_tokens.splitTopLevelWhitespace;

pub const max_shadows_per_node: usize = 16;
pub const max_shadow_layers_total: usize = 512;
pub const max_shadow_input_bytes: usize = 16 * 1024;
pub const max_shadow_blur_px: f32 = 128.0;
pub const max_shadow_spread_px: f32 = 256.0;
pub const max_shadow_offset_px: f32 = 2048.0;

/// A single parsed CSS `box-shadow` layer (outer or inset).
pub const BoxShadow = struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    spread_radius: f32 = 0.0,
    color: layout_mod.Color = layout_mod.Color.black,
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

/// Parses a CSS `box-shadow` value into `out` (returns layer count, 0 on `none` or invalid).
pub fn parseBoxShadow(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    out: *[max_shadows_per_node]BoxShadow,
) usize {
    return parseBoxShadowWithScheme(raw, current_color, len_ctx, out, .light);
}

pub fn parseBoxShadowWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    out: *[max_shadows_per_node]BoxShadow,
    scheme: css_mod.ColorScheme,
) usize {
    if (raw.len == 0 or raw.len > max_shadow_input_bytes) return 0;
    const trimmed = css_mod.parser.trimCss(raw);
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
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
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
        if (css_mod.values.parseColorWithScheme(tok, scheme)) |cv| {
            if (has_color) return null;
            if (in_lengths) finished_lengths = true;
            has_color = true;
            color = switch (cv) {
                .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                .transparent => layout_mod.Color.transparent,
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

fn parseShadowLength(tok: []const u8, len_ctx: css_mod.LengthContext) ?f32 {
    const len = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value)) return null;
    if (len.unit == .percent) return null;
    const px = len.toPx(len_ctx);
    return if (std.math.isFinite(px)) px else null;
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

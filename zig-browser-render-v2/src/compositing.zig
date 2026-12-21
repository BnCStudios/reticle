const std = @import("std");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");
const effects = @import("effects.zig");

pub const max_filter_ops: usize = 8;
pub const max_filter_blur_px: f32 = 64.0;
pub const max_filter_scratch_bytes: usize = 16 * 1024 * 1024;
pub const max_text_shadows_per_node: usize = 8;
pub const max_text_shadows_total: usize = 1024;

pub const MixBlendMode = enum(u8) {
    normal,
    multiply,
    screen,
    overlay,
    darken,
    lighten,
};

pub fn parseMixBlendMode(raw: []const u8) MixBlendMode {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "multiply")) return .multiply;
    if (std.ascii.eqlIgnoreCase(s, "screen")) return .screen;
    if (std.ascii.eqlIgnoreCase(s, "overlay")) return .overlay;
    if (std.ascii.eqlIgnoreCase(s, "darken")) return .darken;
    if (std.ascii.eqlIgnoreCase(s, "lighten")) return .lighten;
    return .normal;
}

/// W3C Compositing & Blending Level 1 separable blend function `B(Cb, Cs)`.
pub fn blendChannel(mode: MixBlendMode, cb: f32, cs: f32) f32 {
    return switch (mode) {
        .normal => cs,
        .multiply => cb * cs,
        .screen => cb + cs - cb * cs,
        .overlay => if (cb <= 0.5) 2.0 * cb * cs else 1.0 - 2.0 * (1.0 - cb) * (1.0 - cs),
        .darken => @min(cb, cs),
        .lighten => @max(cb, cs),
    };
}

/// Composites premultiplied source `(sr_p, sg_p, sb_p, sa)` over backdrop
/// `(dr_p, dg_p, db_p, da)` in `[0, 1]` using `MixBlendMode` per W3C Compositing 1 §9.
pub fn compositeBlendPremul(
    mode: MixBlendMode,
    sr_p: f32,
    sg_p: f32,
    sb_p: f32,
    sa: f32,
    dr_p: f32,
    dg_p: f32,
    db_p: f32,
    da: f32,
) struct { r_p: f32, g_p: f32, b_p: f32, a: f32 } {
    const out_a = sa + da * (1.0 - sa);
    if (mode == .normal or sa <= 1e-6 or da <= 1e-6) {
        const inv = 1.0 - sa;
        return .{
            .r_p = sr_p + dr_p * inv,
            .g_p = sg_p + dg_p * inv,
            .b_p = sb_p + db_p * inv,
            .a = out_a,
        };
    }

    const cs_r = std.math.clamp(sr_p / sa, 0.0, 1.0);
    const cs_g = std.math.clamp(sg_p / sa, 0.0, 1.0);
    const cs_b = std.math.clamp(sb_p / sa, 0.0, 1.0);
    const cb_r = std.math.clamp(dr_p / da, 0.0, 1.0);
    const cb_g = std.math.clamp(dg_p / da, 0.0, 1.0);
    const cb_b = std.math.clamp(db_p / da, 0.0, 1.0);

    const br = blendChannel(mode, cb_r, cs_r);
    const bg = blendChannel(mode, cb_g, cs_g);
    const bb = blendChannel(mode, cb_b, cs_b);

    const k_both = sa * da;
    const k_src = sa * (1.0 - da);
    const k_dst = da * (1.0 - sa);

    return .{
        .r_p = std.math.clamp(k_src * cs_r + k_dst * cb_r + k_both * br, 0.0, 1.0),
        .g_p = std.math.clamp(k_src * cs_g + k_dst * cb_g + k_both * bg, 0.0, 1.0),
        .b_p = std.math.clamp(k_src * cs_b + k_dst * cb_b + k_both * bb, 0.0, 1.0),
        .a = std.math.clamp(out_a, 0.0, 1.0),
    };
}

pub const DropShadowFilter = struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    color: layout_v2.Color = layout_v2.Color.black,
};

pub const FilterOp = union(enum) {
    blur: f32, // sigma / radius in px
    brightness: f32, // >= 0.0 (1.0 = identity)
    contrast: f32, // >= 0.0 (1.0 = identity)
    grayscale: f32, // 0.0 .. 1.0
    opacity: f32, // 0.0 .. 1.0
    drop_shadow: DropShadowFilter,
};

pub const FilterList = struct {
    ops: [max_filter_ops]FilterOp = undefined,
    len: u8 = 0,

    pub fn isEmpty(self: FilterList) bool {
        return self.len == 0;
    }

    pub fn extraPadPx(self: FilterList) i32 {
        var pad: f32 = 0.0;
        var i: usize = 0;
        while (i < self.len) : (i += 1) {
            switch (self.ops[i]) {
                .blur => |r| pad += @min(r, max_filter_blur_px) * 2.0 + 2.0,
                .drop_shadow => |ds| {
                    const ext = @max(@abs(ds.offset_x), @abs(ds.offset_y)) + @min(ds.blur_radius, max_filter_blur_px) * 2.0 + 2.0;
                    pad += ext;
                },
                else => {},
            }
        }
        return @intFromFloat(@ceil(std.math.clamp(pad, 0.0, 128.0)));
    }
};

pub fn parseFilter(raw: []const u8, current_color: layout_v2.Color, len_ctx: css_v2.LengthContext) FilterList {
    return parseFilterWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseFilterWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) FilterList {
    var list: FilterList = .{};
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "none")) return list;

    var pos: usize = 0;
    while (pos < s.len and list.len < max_filter_ops) {
        while (pos < s.len and std.ascii.isWhitespace(s[pos])) : (pos += 1) {}
        if (pos >= s.len) break;

        const name_start = pos;
        while (pos < s.len and s[pos] != '(' and !std.ascii.isWhitespace(s[pos])) : (pos += 1) {}
        const fn_name = s[name_start..pos];

        while (pos < s.len and std.ascii.isWhitespace(s[pos])) : (pos += 1) {}
        if (pos >= s.len or s[pos] != '(') return .{};
        pos += 1;

        const args_start = pos;
        var depth: usize = 1;
        while (pos < s.len and depth > 0) : (pos += 1) {
            if (s[pos] == '(') depth += 1 else if (s[pos] == ')') depth -= 1;
        }
        if (depth != 0) return .{};
        const args = css_v2.parser.trimCss(s[args_start .. pos - 1]);

        const op = parseFilterFunction(fn_name, args, current_color, len_ctx, scheme) orelse return .{};
        list.ops[list.len] = op;
        list.len += 1;
    }

    return list;
}

fn parseFilterFunction(
    name: []const u8,
    args: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?FilterOp {
    if (std.ascii.eqlIgnoreCase(name, "blur")) {
        if (args.len == 0) return .{ .blur = 0.0 };
        const l = css_v2.values.parseLength(args) orelse return null;
        if (l.unit == .percent) return null;
        const px = l.toPx(len_ctx);
        if (!std.math.isFinite(px) or px < 0.0) return null;
        return .{ .blur = std.math.clamp(px, 0.0, max_filter_blur_px) };
    }
    if (std.ascii.eqlIgnoreCase(name, "brightness")) {
        const v = if (args.len == 0) 1.0 else (parseNumberOrPercent(args) orelse return null);
        if (v < 0.0) return null;
        return .{ .brightness = std.math.clamp(v, 0.0, 10.0) };
    }
    if (std.ascii.eqlIgnoreCase(name, "contrast")) {
        const v = if (args.len == 0) 1.0 else (parseNumberOrPercent(args) orelse return null);
        if (v < 0.0) return null;
        return .{ .contrast = std.math.clamp(v, 0.0, 10.0) };
    }
    if (std.ascii.eqlIgnoreCase(name, "grayscale")) {
        const v = if (args.len == 0) 1.0 else (parseNumberOrPercent(args) orelse return null);
        if (v < 0.0) return null;
        return .{ .grayscale = std.math.clamp(v, 0.0, 1.0) };
    }
    if (std.ascii.eqlIgnoreCase(name, "opacity")) {
        const v = if (args.len == 0) 1.0 else (parseNumberOrPercent(args) orelse return null);
        if (v < 0.0) return null;
        return .{ .opacity = std.math.clamp(v, 0.0, 1.0) };
    }
    if (std.ascii.eqlIgnoreCase(name, "drop-shadow")) {
        const ds = parseDropShadow(args, current_color, len_ctx, scheme) orelse return null;
        return .{ .drop_shadow = ds };
    }
    return null;
}

fn parseNumberOrPercent(raw: []const u8) ?f32 {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0) return null;
    if (s[s.len - 1] == '%') {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 1]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return v * 0.01;
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    if (!std.math.isFinite(v)) return null;
    return v;
}

fn parseDropShadow(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?DropShadowFilter {
    var tokens: [6][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(raw, &tokens);
    if (count < 2) return null;

    var lengths: [3]f32 = .{ 0.0, 0.0, 0.0 };
    var len_count: usize = 0;
    var color: layout_v2.Color = current_color;
    var has_color = false;

    for (tokens[0..count]) |tok| {
        if (css_v2.values.parseLength(tok)) |l| {
            if (l.unit == .percent or len_count >= 3) return null;
            const px = l.toPx(len_ctx);
            if (!std.math.isFinite(px)) return null;
            lengths[len_count] = px;
            len_count += 1;
        } else if (css_v2.values.parseColorWithScheme(tok, scheme)) |cv| {
            if (has_color) return null;
            color = switch (cv) {
                .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                .transparent => layout_v2.Color.transparent,
                .current_color => current_color,
            };
            has_color = true;
        } else {
            return null;
        }
    }
    if (len_count < 2) return null;
    if (lengths[2] < 0.0) return null;

    return .{
        .offset_x = std.math.clamp(lengths[0], -256.0, 256.0),
        .offset_y = std.math.clamp(lengths[1], -256.0, 256.0),
        .blur_radius = std.math.clamp(lengths[2], 0.0, max_filter_blur_px),
        .color = color,
    };
}

/// Applies `filters` in-place to a premultiplied-RGBA8888 surface (`pixels`, `w x h`).
/// Bounded by `max_filter_scratch_bytes` so hostile inputs cannot exhaust memory.
pub fn applyFilterList(
    allocator: std.mem.Allocator,
    pixels: []u8,
    w: u32,
    h: u32,
    filters: FilterList,
) error{OutOfMemory}!void {
    if (filters.isEmpty() or w == 0 or h == 0) return;
    const total_bytes: u64 = @as(u64, w) * @as(u64, h) * 4;
    if (total_bytes == 0 or total_bytes > pixels.len) return;

    var i: usize = 0;
    while (i < filters.len) : (i += 1) {
        switch (filters.ops[i]) {
            .blur => |radius| {
                if (radius <= 0.0) continue;
                if (total_bytes > max_filter_scratch_bytes) continue;
                const scratch = try allocator.alloc(u8, @intCast(total_bytes));
                defer allocator.free(scratch);
                blurPremulRgbaSeparable(pixels[0..@intCast(total_bytes)], scratch, w, h, radius);
            },
            .brightness => |amount| {
                applyBrightnessPremul(pixels[0..@intCast(total_bytes)], amount);
            },
            .contrast => |amount| {
                applyContrastPremul(pixels[0..@intCast(total_bytes)], amount);
            },
            .grayscale => |amount| {
                applyGrayscalePremul(pixels[0..@intCast(total_bytes)], amount);
            },
            .opacity => |amount| {
                applyOpacityPremul(pixels[0..@intCast(total_bytes)], amount);
            },
            .drop_shadow => |ds| {
                const px_count: u64 = @as(u64, w) * @as(u64, h);
                if (px_count * 2 > max_filter_scratch_bytes) continue;
                try applyDropShadowPremul(allocator, pixels[0..@intCast(total_bytes)], w, h, ds);
            },
        }
    }
}

fn applyBrightnessPremul(pixels: []u8, amount: f32) void {
    var i: usize = 0;
    while (i + 3 < pixels.len) : (i += 4) {
        const a: f32 = @floatFromInt(pixels[i + 3]);
        if (a == 0.0) continue;
        pixels[i] = clampByte(@min(a, @as(f32, @floatFromInt(pixels[i])) * amount));
        pixels[i + 1] = clampByte(@min(a, @as(f32, @floatFromInt(pixels[i + 1])) * amount));
        pixels[i + 2] = clampByte(@min(a, @as(f32, @floatFromInt(pixels[i + 2])) * amount));
    }
}

fn applyContrastPremul(pixels: []u8, amount: f32) void {
    var i: usize = 0;
    while (i + 3 < pixels.len) : (i += 4) {
        const a_u8 = pixels[i + 3];
        if (a_u8 == 0) continue;
        const a: f32 = @as(f32, @floatFromInt(a_u8)) / 255.0;
        inline for (0..3) |ch| {
            const straight = (@as(f32, @floatFromInt(pixels[i + ch])) / 255.0) / a;
            const adj = std.math.clamp((straight - 0.5) * amount + 0.5, 0.0, 1.0);
            pixels[i + ch] = clampByte(adj * a * 255.0);
        }
    }
}

fn applyGrayscalePremul(pixels: []u8, amount: f32) void {
    if (amount <= 0.0) return;
    const t = std.math.clamp(amount, 0.0, 1.0);
    const inv = 1.0 - t;
    var i: usize = 0;
    while (i + 3 < pixels.len) : (i += 4) {
        if (pixels[i + 3] == 0) continue;
        const r: f32 = @floatFromInt(pixels[i]);
        const g: f32 = @floatFromInt(pixels[i + 1]);
        const b: f32 = @floatFromInt(pixels[i + 2]);
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        pixels[i] = clampByte(r * inv + lum * t);
        pixels[i + 1] = clampByte(g * inv + lum * t);
        pixels[i + 2] = clampByte(b * inv + lum * t);
    }
}

fn applyOpacityPremul(pixels: []u8, amount: f32) void {
    const t = std.math.clamp(amount, 0.0, 1.0);
    var i: usize = 0;
    while (i + 3 < pixels.len) : (i += 4) {
        if (pixels[i + 3] == 0) continue;
        pixels[i] = clampByte(@as(f32, @floatFromInt(pixels[i])) * t);
        pixels[i + 1] = clampByte(@as(f32, @floatFromInt(pixels[i + 1])) * t);
        pixels[i + 2] = clampByte(@as(f32, @floatFromInt(pixels[i + 2])) * t);
        pixels[i + 3] = clampByte(@as(f32, @floatFromInt(pixels[i + 3])) * t);
    }
}

fn applyDropShadowPremul(
    allocator: std.mem.Allocator,
    pixels: []u8,
    w: u32,
    h: u32,
    ds: DropShadowFilter,
) error{OutOfMemory}!void {
    const px_count: usize = @as(usize, w) * @as(usize, h);
    const alpha = try allocator.alloc(u8, px_count);
    defer allocator.free(alpha);
    const scratch = try allocator.alloc(u8, px_count);
    defer allocator.free(scratch);
    @memset(alpha, 0);

    const dx: i32 = @intFromFloat(@round(ds.offset_x));
    const dy: i32 = @intFromFloat(@round(ds.offset_y));
    const wi: i32 = @intCast(w);
    const hi: i32 = @intCast(h);

    var y: i32 = 0;
    while (y < hi) : (y += 1) {
        const sy = y - dy;
        if (sy < 0 or sy >= hi) continue;
        const dst_row: usize = @intCast(y * wi);
        const src_row: usize = @intCast(sy * wi);
        var x: i32 = 0;
        while (x < wi) : (x += 1) {
            const sx = x - dx;
            if (sx < 0 or sx >= wi) continue;
            alpha[dst_row + @as(usize, @intCast(x))] = pixels[(src_row + @as(usize, @intCast(sx))) * 4 + 3];
        }
    }

    if (ds.blur_radius > 0.0) {
        effects.blurAlphaSeparable(alpha, scratch, w, h, ds.blur_radius, 0);
    }

    const col_a = @as(f32, @floatFromInt(ds.color.a)) / 255.0;
    const col_r: f32 = @floatFromInt(ds.color.r);
    const col_g: f32 = @floatFromInt(ds.color.g);
    const col_b: f32 = @floatFromInt(ds.color.b);

    // Composite original premul pixel OVER blurred shadow (source-over).
    var idx: usize = 0;
    while (idx < px_count) : (idx += 1) {
        const sh_a_u8 = alpha[idx];
        if (sh_a_u8 == 0) continue;
        const sh_a = (@as(f32, @floatFromInt(sh_a_u8)) / 255.0) * col_a;
        const sh_r_p = col_r * sh_a;
        const sh_g_p = col_g * sh_a;
        const sh_b_p = col_b * sh_a;

        const off = idx * 4;
        const sr_p: f32 = @floatFromInt(pixels[off]);
        const sg_p: f32 = @floatFromInt(pixels[off + 1]);
        const sb_p: f32 = @floatFromInt(pixels[off + 2]);
        const sa: f32 = @as(f32, @floatFromInt(pixels[off + 3])) / 255.0;
        const inv = 1.0 - sa;

        pixels[off] = clampByte(sr_p + sh_r_p * inv);
        pixels[off + 1] = clampByte(sg_p + sh_g_p * inv);
        pixels[off + 2] = clampByte(sb_p + sh_b_p * inv);
        pixels[off + 3] = clampByte((sa + sh_a * inv) * 255.0);
    }
}

/// 3-pass separable box blur on premultiplied RGBA8888 (approximates Gaussian blur).
fn blurPremulRgbaSeparable(pixels: []u8, scratch: []u8, w: u32, h: u32, sigma: f32) void {
    const r: i32 = @intFromFloat(@round(std.math.clamp(sigma * 0.75, 1.0, max_filter_blur_px)));
    if (r <= 0) return;
    var pass: usize = 0;
    while (pass < 3) : (pass += 1) {
        boxBlurH(pixels, scratch, w, h, r);
        boxBlurV(scratch, pixels, w, h, r);
    }
}

fn boxBlurH(src: []const u8, dst: []u8, w: u32, h: u32, r: i32) void {
    const wi: i32 = @intCast(w);
    const denom: u32 = @intCast(2 * r + 1);
    const half: u32 = denom / 2;
    var y: u32 = 0;
    while (y < h) : (y += 1) {
        const row_off = @as(usize, y) * @as(usize, w) * 4;
        var sum: [4]u32 = .{ 0, 0, 0, 0 };
        var k: i32 = -r;
        while (k <= r) : (k += 1) {
            if (k >= 0 and k < wi) {
                const p = row_off + @as(usize, @intCast(k)) * 4;
                sum[0] += src[p];
                sum[1] += src[p + 1];
                sum[2] += src[p + 2];
                sum[3] += src[p + 3];
            }
        }
        var x: i32 = 0;
        while (x < wi) : (x += 1) {
            const out_p = row_off + @as(usize, @intCast(x)) * 4;
            dst[out_p] = @intCast(@min(255, (sum[0] + half) / denom));
            dst[out_p + 1] = @intCast(@min(255, (sum[1] + half) / denom));
            dst[out_p + 2] = @intCast(@min(255, (sum[2] + half) / denom));
            dst[out_p + 3] = @intCast(@min(255, (sum[3] + half) / denom));

            const rem_x = x - r;
            if (rem_x >= 0 and rem_x < wi) {
                const rp = row_off + @as(usize, @intCast(rem_x)) * 4;
                sum[0] -= src[rp];
                sum[1] -= src[rp + 1];
                sum[2] -= src[rp + 2];
                sum[3] -= src[rp + 3];
            }
            const add_x = x + r + 1;
            if (add_x >= 0 and add_x < wi) {
                const ap = row_off + @as(usize, @intCast(add_x)) * 4;
                sum[0] += src[ap];
                sum[1] += src[ap + 1];
                sum[2] += src[ap + 2];
                sum[3] += src[ap + 3];
            }
        }
    }
}

fn boxBlurV(src: []const u8, dst: []u8, w: u32, h: u32, r: i32) void {
    const hi: i32 = @intCast(h);
    const stride = @as(usize, w) * 4;
    const denom: u32 = @intCast(2 * r + 1);
    const half: u32 = denom / 2;
    var x: u32 = 0;
    while (x < w) : (x += 1) {
        const col_off = @as(usize, x) * 4;
        var sum: [4]u32 = .{ 0, 0, 0, 0 };
        var k: i32 = -r;
        while (k <= r) : (k += 1) {
            if (k >= 0 and k < hi) {
                const p = @as(usize, @intCast(k)) * stride + col_off;
                sum[0] += src[p];
                sum[1] += src[p + 1];
                sum[2] += src[p + 2];
                sum[3] += src[p + 3];
            }
        }
        var y: i32 = 0;
        while (y < hi) : (y += 1) {
            const out_p = @as(usize, @intCast(y)) * stride + col_off;
            dst[out_p] = @intCast(@min(255, (sum[0] + half) / denom));
            dst[out_p + 1] = @intCast(@min(255, (sum[1] + half) / denom));
            dst[out_p + 2] = @intCast(@min(255, (sum[2] + half) / denom));
            dst[out_p + 3] = @intCast(@min(255, (sum[3] + half) / denom));

            const rem_y = y - r;
            if (rem_y >= 0 and rem_y < hi) {
                const rp = @as(usize, @intCast(rem_y)) * stride + col_off;
                sum[0] -= src[rp];
                sum[1] -= src[rp + 1];
                sum[2] -= src[rp + 2];
                sum[3] -= src[rp + 3];
            }
            const add_y = y + r + 1;
            if (add_y >= 0 and add_y < hi) {
                const ap = @as(usize, @intCast(add_y)) * stride + col_off;
                sum[0] += src[ap];
                sum[1] += src[ap + 1];
                sum[2] += src[ap + 2];
                sum[3] += src[ap + 3];
            }
        }
    }
}

pub const ImageRendering = enum(u8) {
    auto,
    pixelated,
    crisp_edges,

    pub fn isNearest(self: ImageRendering) bool {
        return self == .pixelated or self == .crisp_edges;
    }
};

pub fn parseImageRendering(raw: []const u8) ImageRendering {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "pixelated")) return .pixelated;
    if (std.ascii.eqlIgnoreCase(s, "crisp-edges")) return .crisp_edges;
    return .auto;
}

pub const ObjectFit = enum(u8) {
    fill,
    contain,
    cover,
    none,
    scale_down,
};

pub fn parseObjectFit(raw: []const u8) ObjectFit {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "contain")) return .contain;
    if (std.ascii.eqlIgnoreCase(s, "cover")) return .cover;
    if (std.ascii.eqlIgnoreCase(s, "none")) return .none;
    if (std.ascii.eqlIgnoreCase(s, "scale-down")) return .scale_down;
    return .fill;
}

pub const Position2D = struct {
    x_pct: f32 = 0.0,
    x_px: f32 = 0.0,
    y_pct: f32 = 0.0,
    y_px: f32 = 0.0,

    pub const center: Position2D = .{ .x_pct = 0.5, .y_pct = 0.5 };
    pub const top_left: Position2D = .{ .x_pct = 0.0, .y_pct = 0.0 };

    pub fn resolve(self: Position2D, container_w: f32, container_h: f32, item_w: f32, item_h: f32) struct { x: f32, y: f32 } {
        return .{
            .x = (container_w - item_w) * self.x_pct + self.x_px,
            .y = (container_h - item_h) * self.y_pct + self.y_px,
        };
    }
};

pub fn parsePosition2D(raw: []const u8, len_ctx: css_v2.LengthContext, default_pos: Position2D) Position2D {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0) return default_pos;

    var tokens: [2][]const u8 = undefined;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(u8, s, " \t\r\n");
    while (it.next()) |tok| {
        if (count < 2) {
            tokens[count] = tok;
            count += 1;
        }
    }
    if (count == 0) return default_pos;

    if (count == 1) {
        const t = tokens[0];
        if (std.ascii.eqlIgnoreCase(t, "center")) return Position2D.center;
        if (std.ascii.eqlIgnoreCase(t, "left")) return .{ .x_pct = 0.0, .y_pct = 0.5 };
        if (std.ascii.eqlIgnoreCase(t, "right")) return .{ .x_pct = 1.0, .y_pct = 0.5 };
        if (std.ascii.eqlIgnoreCase(t, "top")) return .{ .x_pct = 0.5, .y_pct = 0.0 };
        if (std.ascii.eqlIgnoreCase(t, "bottom")) return .{ .x_pct = 0.5, .y_pct = 1.0 };
        const x = parsePosCoord(t, true, len_ctx) orelse return default_pos;
        return .{ .x_pct = x.pct, .x_px = x.px, .y_pct = 0.5, .y_px = 0.0 };
    }

    var t0 = tokens[0];
    var t1 = tokens[1];
    const t0_is_y = std.ascii.eqlIgnoreCase(t0, "top") or std.ascii.eqlIgnoreCase(t0, "bottom");
    const t1_is_x = std.ascii.eqlIgnoreCase(t1, "left") or std.ascii.eqlIgnoreCase(t1, "right");
    if (t0_is_y and (t1_is_x or std.ascii.eqlIgnoreCase(t1, "center"))) {
        const tmp = t0;
        t0 = t1;
        t1 = tmp;
    }

    const x = parsePosCoord(t0, true, len_ctx) orelse return default_pos;
    const y = parsePosCoord(t1, false, len_ctx) orelse return default_pos;
    return .{ .x_pct = x.pct, .x_px = x.px, .y_pct = y.pct, .y_px = y.px };
}

fn parsePosCoord(tok: []const u8, is_x: bool, len_ctx: css_v2.LengthContext) ?struct { pct: f32, px: f32 } {
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .pct = 0.5, .px = 0.0 };
    if (is_x) {
        if (std.ascii.eqlIgnoreCase(tok, "left")) return .{ .pct = 0.0, .px = 0.0 };
        if (std.ascii.eqlIgnoreCase(tok, "right")) return .{ .pct = 1.0, .px = 0.0 };
    } else {
        if (std.ascii.eqlIgnoreCase(tok, "top")) return .{ .pct = 0.0, .px = 0.0 };
        if (std.ascii.eqlIgnoreCase(tok, "bottom")) return .{ .pct = 1.0, .px = 0.0 };
    }
    const l = css_v2.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(l.value)) return null;
    return switch (l.unit) {
        .percent => .{ .pct = l.value * 0.01, .px = 0.0 },
        else => .{ .pct = 0.0, .px = l.toPx(len_ctx) },
    };
}

pub const BackgroundRepeat = enum(u8) {
    repeat,
    repeat_x,
    repeat_y,
    no_repeat,
};

pub fn parseBackgroundRepeat(raw: []const u8) BackgroundRepeat {
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "no-repeat")) return .no_repeat;
    if (std.ascii.eqlIgnoreCase(s, "repeat-x")) return .repeat_x;
    if (std.ascii.eqlIgnoreCase(s, "repeat-y")) return .repeat_y;
    return .repeat;
}

pub const BackgroundSize = union(enum) {
    auto,
    cover,
    contain,
    explicit: struct {
        w: layout_v2.Length = .auto,
        h: layout_v2.Length = .auto,
    },
};

pub fn parseBackgroundSize(raw: []const u8, len_ctx: css_v2.LengthContext) BackgroundSize {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(s, "cover")) return .cover;
    if (std.ascii.eqlIgnoreCase(s, "contain")) return .contain;

    var tokens: [2][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(s, &tokens);
    if (count == 0) return .auto;
    const w = parseBgSizeDim(tokens[0], len_ctx);
    const h = if (count == 2) parseBgSizeDim(tokens[1], len_ctx) else layout_v2.Length.auto;
    return .{ .explicit = .{ .w = w, .h = h } };
}

fn parseBgSizeDim(tok: []const u8, len_ctx: css_v2.LengthContext) layout_v2.Length {
    const s = css_v2.parser.trimCss(tok);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(s, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(s, "max-content")) return .max_content;
    if (std.ascii.eqlIgnoreCase(s, "fit-content")) return .{ .fit_content = 0.0 };
    if (s.len >= 13 and std.ascii.startsWithIgnoreCase(s, "fit-content(") and s[s.len - 1] == ')') {
        const inner = css_v2.parser.trimCss(s[12 .. s.len - 1]);
        if (css_v2.values.parseLength(inner)) |lim| {
            const px = lim.toPx(len_ctx);
            if (std.math.isFinite(px) and px > 0.0) return .{ .fit_content = px };
        }
        return .{ .fit_content = 0.0 };
    }
    const l = css_v2.values.parseLength(s) orelse return .auto;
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
                return css_v2.parser.trimCss(raw[start..pos]);
            }
        }
    }
    return null;
}

pub const TextDecoration = struct {
    underline: bool = false,
    line_through: bool = false,
    overline: bool = false,
    color: ?layout_v2.Color = null,
    thickness: f32 = 0.0, // 0 = auto (~max(1, font_size / 14))

    pub fn any(self: TextDecoration) bool {
        return self.underline or self.line_through or self.overline;
    }
};

pub fn parseTextDecoration(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    base: TextDecoration,
) TextDecoration {
    return parseTextDecorationWithScheme(raw, current_color, len_ctx, base, .light);
}

pub fn parseTextDecorationWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    base: TextDecoration,
    scheme: css_v2.ColorScheme,
) TextDecoration {
    var out = base;
    const s = css_v2.parser.trimCss(raw);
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
        } else if (css_v2.values.parseLength(tok)) |l| {
            if (l.unit != .percent) {
                const px = l.toPx(len_ctx);
                if (std.math.isFinite(px) and px > 0.0) {
                    out.thickness = std.math.clamp(px, 0.5, 32.0);
                }
            }
        } else if (css_v2.values.parseColorWithScheme(tok, scheme)) |cv| {
            out.color = switch (cv) {
                .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                .transparent => layout_v2.Color.transparent,
                .current_color => current_color,
            };
        }
    }
    return out;
}

pub const TextShadow = struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    color: layout_v2.Color = layout_v2.Color.black,
};

pub const TextShadowSlice = struct {
    start: u32 = 0,
    len: u16 = 0,
};

pub fn parseTextShadow(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    out: []TextShadow,
) usize {
    return parseTextShadowWithScheme(raw, current_color, len_ctx, out, .light);
}

pub fn parseTextShadowWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    out: []TextShadow,
    scheme: css_v2.ColorScheme,
) usize {
    const s = css_v2.parser.trimCss(raw);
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
            const seg = css_v2.parser.trimCss(s[start..i]);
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
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?TextShadow {
    var tokens: [6][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(raw, &tokens);
    if (count < 2) return null;

    var lengths: [3]f32 = .{ 0.0, 0.0, 0.0 };
    var len_count: usize = 0;
    var color: layout_v2.Color = current_color;
    var has_color = false;

    for (tokens[0..count]) |tok| {
        if (css_v2.values.parseLength(tok)) |l| {
            if (l.unit == .percent or len_count >= 3) return null;
            const px = l.toPx(len_ctx);
            if (!std.math.isFinite(px)) return null;
            lengths[len_count] = px;
            len_count += 1;
        } else if (css_v2.values.parseColorWithScheme(tok, scheme)) |cv| {
            if (has_color) return null;
            color = switch (cv) {
                .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
                .transparent => layout_v2.Color.transparent,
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
    const s = css_v2.parser.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "ellipsis")) return .ellipsis;
    return .clip;
}

fn splitWhitespaceOutsideParens(raw: []const u8, out: [][]const u8) usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < raw.len and count < out.len) {
        while (i < raw.len and std.ascii.isWhitespace(raw[i])) : (i += 1) {}
        if (i >= raw.len) break;
        const start = i;
        var depth: usize = 0;
        while (i < raw.len) : (i += 1) {
            if (raw[i] == '(') {
                depth += 1;
            } else if (raw[i] == ')' and depth > 0) {
                depth -= 1;
            } else if (depth == 0 and std.ascii.isWhitespace(raw[i])) {
                break;
            }
        }
        out[count] = raw[start..i];
        count += 1;
    }
    return count;
}

fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}

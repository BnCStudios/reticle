const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");
const value_tokens = @import("value_tokens.zig");
const blend_mode = @import("blend_mode.zig");
const box_shadow = @import("box_shadow.zig");

const splitWhitespaceOutsideParens = value_tokens.splitWhitespaceOutsideParens;
const clampByte = blend_mode.clampByte;

pub const max_filter_ops: usize = 8;
pub const max_filter_blur_px: f32 = 64.0;
pub const max_filter_scratch_bytes: usize = 16 * 1024 * 1024;

pub const DropShadowFilter = struct {
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,
    blur_radius: f32 = 0.0,
    color: layout_mod.Color = layout_mod.Color.black,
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

pub fn parseFilter(raw: []const u8, current_color: layout_mod.Color, len_ctx: css_mod.LengthContext) FilterList {
    return parseFilterWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseFilterWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) FilterList {
    var list: FilterList = .{};
    const s = css_mod.parser.trimCss(raw);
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
        const args = css_mod.parser.trimCss(s[args_start .. pos - 1]);

        const op = parseFilterFunction(fn_name, args, current_color, len_ctx, scheme) orelse return .{};
        list.ops[list.len] = op;
        list.len += 1;
    }

    return list;
}

fn parseFilterFunction(
    name: []const u8,
    args: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?FilterOp {
    if (std.ascii.eqlIgnoreCase(name, "blur")) {
        if (args.len == 0) return .{ .blur = 0.0 };
        const l = css_mod.values.parseLength(args) orelse return null;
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
    const s = css_mod.parser.trimCss(raw);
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
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?DropShadowFilter {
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
        box_shadow.blurAlphaSeparable(alpha, scratch, w, h, ds.blur_radius, 0);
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

const std = @import("std");
const css_v2 = @import("css_v2");
const layout_v2 = @import("layout_v2");

pub const max_stops: usize = 64;
pub const max_gradient_input_bytes: usize = 16 * 1024;

/// A single axis of a CSS corner radius (`<length-percentage>`).
pub const RadiusDim = struct {
    value: f32 = 0.0,
    is_percent: bool = false,

    pub fn isPositive(self: RadiusDim) bool {
        return std.math.isFinite(self.value) and self.value > 0.0;
    }

    pub fn resolve(self: RadiusDim, ref_size: f32) f32 {
        if (!self.isPositive() or !std.math.isFinite(ref_size) or ref_size <= 0.0) return 0.0;
        const r = if (self.is_percent) (self.value / 100.0) * ref_size else self.value;
        return if (std.math.isFinite(r) and r > 0.0) r else 0.0;
    }
};

/// Horizontal and vertical radius specification for a single box corner.
pub const CornerSpec = struct {
    x: RadiusDim = .{},
    y: RadiusDim = .{},

    pub fn isPositive(self: CornerSpec) bool {
        return self.x.isPositive() and self.y.isPositive();
    }
};

/// Unresolved per-corner CSS `border-*-radius` specification for a box.
pub const CornerRadiiSpec = struct {
    tl: CornerSpec = .{},
    tr: CornerSpec = .{},
    br: CornerSpec = .{},
    bl: CornerSpec = .{},

    pub fn uniformPx(r: f32) CornerRadiiSpec {
        if (!std.math.isFinite(r) or r <= 0.0) return .{};
        const d: RadiusDim = .{ .value = r, .is_percent = false };
        const c: CornerSpec = .{ .x = d, .y = d };
        return .{ .tl = c, .tr = c, .br = c, .bl = c };
    }

    pub fn isZero(self: CornerRadiiSpec) bool {
        return !self.tl.isPositive() and !self.tr.isPositive() and
            !self.br.isPositive() and !self.bl.isPositive();
    }

    /// Returns a positive hint radius whenever any corner is non-zero so
    /// `layout_v2.buildDisplayList` emits `.rounded_rect` / rounded `.stroke_rect`.
    pub fn maxPxHint(self: CornerRadiiSpec) f32 {
        if (self.isZero()) return 0.0;
        var best: f32 = 0.0;
        const corners = [_]CornerSpec{ self.tl, self.tr, self.br, self.bl };
        for (corners) |c| {
            if (!c.isPositive()) continue;
            if (!c.x.is_percent) best = @max(best, c.x.value);
            if (!c.y.is_percent) best = @max(best, c.y.value);
        }
        return if (best > 0.0) best else 1.0;
    }

    /// Resolves percentages against `(w, h)` and applies CSS Backgrounds & Borders Level 3
    /// §5.5 overlapping corner radius scaling so adjacent corner arcs never overlap.
    pub fn resolve(self: CornerRadiiSpec, w: f32, h: f32) ResolvedCornerRadii {
        if (self.isZero() or !std.math.isFinite(w) or !std.math.isFinite(h) or w <= 0.0 or h <= 0.0) {
            return .{};
        }
        var out: ResolvedCornerRadii = .{
            .tl_x = self.tl.x.resolve(w),
            .tl_y = self.tl.y.resolve(h),
            .tr_x = self.tr.x.resolve(w),
            .tr_y = self.tr.y.resolve(h),
            .br_x = self.br.x.resolve(w),
            .br_y = self.br.y.resolve(h),
            .bl_x = self.bl.x.resolve(w),
            .bl_y = self.bl.y.resolve(h),
        };
        out.clampToBox(w, h);
        return out;
    }
};

/// Resolved, overlap-clamped pixel radii for all four box corners.
pub const ResolvedCornerRadii = struct {
    tl_x: f32 = 0.0,
    tl_y: f32 = 0.0,
    tr_x: f32 = 0.0,
    tr_y: f32 = 0.0,
    br_x: f32 = 0.0,
    br_y: f32 = 0.0,
    bl_x: f32 = 0.0,
    bl_y: f32 = 0.0,

    pub fn uniform(r: f32, w: f32, h: f32) ResolvedCornerRadii {
        if (!std.math.isFinite(r) or r <= 0.0 or w <= 0.0 or h <= 0.0) return .{};
        var out: ResolvedCornerRadii = .{
            .tl_x = r,
            .tl_y = r,
            .tr_x = r,
            .tr_y = r,
            .br_x = r,
            .br_y = r,
            .bl_x = r,
            .bl_y = r,
        };
        out.clampToBox(w, h);
        return out;
    }

    pub fn isZero(self: ResolvedCornerRadii) bool {
        return (self.tl_x <= 0.0 or self.tl_y <= 0.0) and
            (self.tr_x <= 0.0 or self.tr_y <= 0.0) and
            (self.br_x <= 0.0 or self.br_y <= 0.0) and
            (self.bl_x <= 0.0 or self.bl_y <= 0.0);
    }

    /// Applies CSS Backgrounds & Borders Level 3 §5.5 scaling factor `f`.
    pub fn clampToBox(self: *ResolvedCornerRadii, w: f32, h: f32) void {
        if (w <= 0.0 or h <= 0.0) {
            self.* = .{};
            return;
        }
        // Zero out degenerate corners where only one axis is positive.
        if (self.tl_x <= 0.0 or self.tl_y <= 0.0) {
            self.tl_x = 0.0;
            self.tl_y = 0.0;
        }
        if (self.tr_x <= 0.0 or self.tr_y <= 0.0) {
            self.tr_x = 0.0;
            self.tr_y = 0.0;
        }
        if (self.br_x <= 0.0 or self.br_y <= 0.0) {
            self.br_x = 0.0;
            self.br_y = 0.0;
        }
        if (self.bl_x <= 0.0 or self.bl_y <= 0.0) {
            self.bl_x = 0.0;
            self.bl_y = 0.0;
        }

        var f: f32 = 1.0;
        const top_sum = self.tl_x + self.tr_x;
        if (top_sum > w) f = @min(f, w / top_sum);
        const bot_sum = self.bl_x + self.br_x;
        if (bot_sum > w) f = @min(f, w / bot_sum);
        const left_sum = self.tl_y + self.bl_y;
        if (left_sum > h) f = @min(f, h / left_sum);
        const right_sum = self.tr_y + self.br_y;
        if (right_sum > h) f = @min(f, h / right_sum);

        if (f < 1.0) {
            self.tl_x *= f;
            self.tl_y *= f;
            self.tr_x *= f;
            self.tr_y *= f;
            self.br_x *= f;
            self.br_y *= f;
            self.bl_x *= f;
            self.bl_y *= f;
        }
    }

    /// Computes inner padding-edge radii by subtracting `inset` from each corner radius.
    pub fn insetBy(self: ResolvedCornerRadii, inset: f32, inner_w: f32, inner_h: f32) ResolvedCornerRadii {
        var out: ResolvedCornerRadii = .{
            .tl_x = @max(0.0, self.tl_x - inset),
            .tl_y = @max(0.0, self.tl_y - inset),
            .tr_x = @max(0.0, self.tr_x - inset),
            .tr_y = @max(0.0, self.tr_y - inset),
            .br_x = @max(0.0, self.br_x - inset),
            .br_y = @max(0.0, self.br_y - inset),
            .bl_x = @max(0.0, self.bl_x - inset),
            .bl_y = @max(0.0, self.bl_y - inset),
        };
        out.clampToBox(inner_w, inner_h);
        return out;
    }

    /// Computes inner padding-edge radii for per-edge border widths.
    pub fn insetEdges(
        self: ResolvedCornerRadii,
        top: f32,
        right: f32,
        bottom: f32,
        left: f32,
        inner_w: f32,
        inner_h: f32,
    ) ResolvedCornerRadii {
        var out: ResolvedCornerRadii = .{
            .tl_x = @max(0.0, self.tl_x - left),
            .tl_y = @max(0.0, self.tl_y - top),
            .tr_x = @max(0.0, self.tr_x - right),
            .tr_y = @max(0.0, self.tr_y - top),
            .br_x = @max(0.0, self.br_x - right),
            .br_y = @max(0.0, self.br_y - bottom),
            .bl_x = @max(0.0, self.bl_x - left),
            .bl_y = @max(0.0, self.bl_y - bottom),
        };
        out.clampToBox(inner_w, inner_h);
        return out;
    }

    /// Adjusts corner radii for CSS `box-shadow` spread (CSS Backgrounds & Borders 3 §7.1.1):
    /// positive spread expands non-zero corners (sharp corners stay sharp);
    /// negative spread shrinks corners down to 0.
    pub fn adjustForSpread(self: ResolvedCornerRadii, spread: f32, target_w: f32, target_h: f32) ResolvedCornerRadii {
        var out: ResolvedCornerRadii = .{
            .tl_x = adjustCornerRadius(self.tl_x, spread),
            .tl_y = adjustCornerRadius(self.tl_y, spread),
            .tr_x = adjustCornerRadius(self.tr_x, spread),
            .tr_y = adjustCornerRadius(self.tr_y, spread),
            .br_x = adjustCornerRadius(self.br_x, spread),
            .br_y = adjustCornerRadius(self.br_y, spread),
            .bl_x = adjustCornerRadius(self.bl_x, spread),
            .bl_y = adjustCornerRadius(self.bl_y, spread),
        };
        out.clampToBox(target_w, target_h);
        return out;
    }
};

fn adjustCornerRadius(r: f32, spread: f32) f32 {
    if (!std.math.isFinite(r) or !std.math.isFinite(spread) or r <= 0.0) return 0.0;
    return @max(0.0, r + spread);
}

/// Parses a single corner longhand value (`<length-percentage> [<length-percentage>]?`).
pub fn parseCornerRadiusValue(raw: []const u8, len_ctx: css_v2.LengthContext) CornerSpec {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0) return .{};
    var it = std.mem.tokenizeAny(u8, s, " \t\n\r\x0c");
    const first_tok = it.next() orelse return .{};
    const rx = parseRadiusDim(first_tok, len_ctx) orelse return .{};
    const ry = if (it.next()) |second_tok|
        parseRadiusDim(second_tok, len_ctx) orelse rx
    else
        rx;
    return .{ .x = rx, .y = ry };
}

/// Parses a `border-radius` shorthand fallback (`1..4` values, optional `/ 1..4` vertical values).
pub fn parseBorderRadiusShorthand(raw: []const u8, len_ctx: css_v2.LengthContext) CornerRadiiSpec {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0) return .{};

    var horiz_str = s;
    var vert_str: ?[]const u8 = null;
    if (std.mem.indexOfScalar(u8, s, '/')) |slash| {
        horiz_str = css_v2.parser.trimCss(s[0..slash]);
        vert_str = css_v2.parser.trimCss(s[slash + 1 ..]);
    }

    const hx = parseFourDims(horiz_str, len_ctx) orelse return .{};
    const hy = if (vert_str) |vs|
        parseFourDims(vs, len_ctx) orelse hx
    else
        hx;

    return .{
        .tl = .{ .x = hx[0], .y = hy[0] },
        .tr = .{ .x = hx[1], .y = hy[1] },
        .br = .{ .x = hx[2], .y = hy[2] },
        .bl = .{ .x = hx[3], .y = hy[3] },
    };
}

fn parseFourDims(raw: []const u8, len_ctx: css_v2.LengthContext) ?[4]RadiusDim {
    var vals: [4]RadiusDim = undefined;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(u8, raw, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (count >= 4) return null;
        vals[count] = parseRadiusDim(tok, len_ctx) orelse return null;
        count += 1;
    }
    return switch (count) {
        1 => .{ vals[0], vals[0], vals[0], vals[0] },
        2 => .{ vals[0], vals[1], vals[0], vals[1] },
        3 => .{ vals[0], vals[1], vals[2], vals[1] },
        4 => vals,
        else => null,
    };
}

fn parseRadiusDim(tok: []const u8, len_ctx: css_v2.LengthContext) ?RadiusDim {
    const len = css_v2.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value) or len.value < 0.0) return null;
    return switch (len.unit) {
        .percent => .{ .value = len.value, .is_percent = true },
        else => .{ .value = @max(0.0, len.toPx(len_ctx)), .is_percent = false },
    };
}

/// Direction of a CSS `linear-gradient(...)`.
pub const Direction = union(enum) {
    /// CSS angle in radians: `0` = to top, `pi/2` = to right, `pi` = to bottom, `3*pi/2` = to left.
    angle_rad: f32,
    /// Corner keyword (`to top right`, etc.), resolved against box aspect ratio per CSS Images 3 §3.2.1.
    to_corner: Corner,

    pub const Corner = enum {
        top_right,
        bottom_right,
        bottom_left,
        top_left,
    };

    /// Computes unit direction vector `(dx, dy)` in screen coordinates (`+x` right, `+y` down)
    /// and total gradient line length `L` across a box of size `w x h`.
    pub fn resolveAxis(self: Direction, w: f32, h: f32) struct { dx: f32, dy: f32, length: f32 } {
        var dx: f32 = 0.0;
        var dy: f32 = 1.0;
        switch (self) {
            .angle_rad => |a| {
                dx = @sin(a);
                dy = -@cos(a);
            },
            .to_corner => |c| {
                const hyp = @sqrt(w * w + h * h);
                if (hyp > 1e-6) {
                    const ux = h / hyp;
                    const uy = w / hyp;
                    switch (c) {
                        .top_right => {
                            dx = ux;
                            dy = -uy;
                        },
                        .bottom_right => {
                            dx = ux;
                            dy = uy;
                        },
                        .bottom_left => {
                            dx = -ux;
                            dy = uy;
                        },
                        .top_left => {
                            dx = -ux;
                            dy = -uy;
                        },
                    }
                }
            },
        }
        const length = @abs(w * dx) + @abs(h * dy);
        return .{ .dx = dx, .dy = dy, .length = length };
    }
};

pub const StopPosition = union(enum) {
    auto,
    percent: f32,
    px: f32,
};

pub const ColorStop = struct {
    color: layout_v2.Color,
    pos: StopPosition = .auto,
};

pub const ResolvedStop = struct {
    color: layout_v2.Color,
    t: f32,
};

/// Parsed, bounded CSS `linear-gradient(...)` or `repeating-linear-gradient(...)`.
pub const LinearGradient = struct {
    direction: Direction = .{ .angle_rad = std.math.pi },
    repeating: bool = false,
    stops: [max_stops]ColorStop = undefined,
    stop_count: u8 = 0,

    /// Resolves stop positions against gradient line length `line_len` per CSS Images 3 §3.4.3.
    pub fn resolveStops(self: *const LinearGradient, line_len: f32, out: *[max_stops]ResolvedStop) usize {
        const n: usize = @min(@as(usize, self.stop_count), max_stops);
        if (n == 0) return 0;

        var specified: [max_stops]bool = @splat(false);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            out[i].color = self.stops[i].color;
            switch (self.stops[i].pos) {
                .auto => {
                    out[i].t = 0.0;
                    specified[i] = false;
                },
                .percent => |p| {
                    out[i].t = p / 100.0;
                    specified[i] = true;
                },
                .px => |px| {
                    out[i].t = if (line_len > 1e-6) px / line_len else 0.0;
                    specified[i] = true;
                },
            }
        }

        // Step 1: Default first stop to 0% and last stop to 100%.
        if (!specified[0]) {
            out[0].t = 0.0;
            specified[0] = true;
        }
        if (n > 1 and !specified[n - 1]) {
            out[n - 1].t = 1.0;
            specified[n - 1] = true;
        }

        // Step 2: Clamp specified stops to be monotonically non-decreasing.
        var max_so_far: f32 = out[0].t;
        i = 1;
        while (i < n) : (i += 1) {
            if (specified[i]) {
                if (out[i].t < max_so_far) {
                    out[i].t = max_so_far;
                } else {
                    max_so_far = out[i].t;
                }
            }
        }

        // Step 3: Evenly space any unspecified runs between surrounding specified stops.
        var start: usize = 0;
        while (start < n) {
            if (!specified[start]) {
                var end = start + 1;
                while (end < n and !specified[end]) : (end += 1) {}
                const prev_t = out[start - 1].t;
                const next_t = out[end].t;
                const span_count: f32 = @floatFromInt(end - (start - 1));
                var k = start;
                while (k < end) : (k += 1) {
                    const step: f32 = @floatFromInt(k - (start - 1));
                    out[k].t = prev_t + (next_t - prev_t) * (step / span_count);
                }
                start = end + 1;
            } else {
                start += 1;
            }
        }

        return n;
    }

    /// Evaluates the resolved gradient color at normalized position `t`.
    pub fn sampleResolved(repeating: bool, stops: []const ResolvedStop, raw_t: f32) layout_v2.Color {
        if (stops.len == 0) return layout_v2.Color.transparent;
        if (stops.len == 1) return stops[0].color;

        var t = raw_t;
        if (!std.math.isFinite(t)) t = 0.0;

        const first_t = stops[0].t;
        const last_t = stops[stops.len - 1].t;

        if (repeating) {
            const period = last_t - first_t;
            if (period <= 1e-6) return stops[stops.len - 1].color;
            const rel = t - first_t;
            t = first_t + (rel - @floor(rel / period) * period);
        }

        if (t <= first_t) return stops[0].color;
        if (t >= last_t) return stops[stops.len - 1].color;

        var i: usize = 0;
        while (i + 1 < stops.len) : (i += 1) {
            const s0 = stops[i];
            const s1 = stops[i + 1];
            if (t <= s1.t or i + 2 == stops.len) {
                const seg = s1.t - s0.t;
                if (seg <= 1e-6) return s1.color;
                const f = std.math.clamp((t - s0.t) / seg, 0.0, 1.0);
                return lerpPremulColor(s0.color, s1.color, f);
            }
        }
        return stops[stops.len - 1].color;
    }
};

fn lerpPremulColor(c0: layout_v2.Color, c1: layout_v2.Color, f: f32) layout_v2.Color {
    if (c0.a == 255 and c1.a == 255) {
        const inv = 1.0 - f;
        return .{
            .r = clampByte(@as(f32, @floatFromInt(c0.r)) * inv + @as(f32, @floatFromInt(c1.r)) * f),
            .g = clampByte(@as(f32, @floatFromInt(c0.g)) * inv + @as(f32, @floatFromInt(c1.g)) * f),
            .b = clampByte(@as(f32, @floatFromInt(c0.b)) * inv + @as(f32, @floatFromInt(c1.b)) * f),
            .a = 255,
        };
    }
    const inv = 1.0 - f;
    const a0 = @as(f32, @floatFromInt(c0.a)) / 255.0;
    const a1 = @as(f32, @floatFromInt(c1.a)) / 255.0;
    const a = a0 * inv + a1 * f;
    if (a <= 1e-6) return layout_v2.Color.transparent;
    const r = (@as(f32, @floatFromInt(c0.r)) * a0 * inv + @as(f32, @floatFromInt(c1.r)) * a1 * f) / a;
    const g = (@as(f32, @floatFromInt(c0.g)) * a0 * inv + @as(f32, @floatFromInt(c1.g)) * a1 * f) / a;
    const b = (@as(f32, @floatFromInt(c0.b)) * a0 * inv + @as(f32, @floatFromInt(c1.b)) * a1 * f) / a;
    return .{
        .r = clampByte(r),
        .g = clampByte(g),
        .b = clampByte(b),
        .a = clampByte(a * 255.0),
    };
}

fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}

/// Extracts and parses the first valid `linear-gradient(...)` or `repeating-linear-gradient(...)`
/// expression from a CSS `background-image` (or `background`) property value.
pub fn parseLinearGradient(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
) ?LinearGradient {
    return parseLinearGradientWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseLinearGradientWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?LinearGradient {
    if (raw.len == 0 or raw.len > max_gradient_input_bytes) return null;
    const found = findGradientCall(raw) orelse return null;
    return parseGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme);
}

const GradientCall = struct {
    repeating: bool,
    inner: []const u8,
};

fn findGradientCall(raw: []const u8) ?GradientCall {
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const rest = raw[i..];
        var repeating = false;
        var prefix_len: usize = 0;
        if (std.ascii.startsWithIgnoreCase(rest, "repeating-linear-gradient(")) {
            repeating = true;
            prefix_len = "repeating-linear-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "linear-gradient(")) {
            // Ensure not preceded by an identifier char (e.g. `foo-linear-gradient(`).
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            repeating = false;
            prefix_len = "linear-gradient(".len;
        } else {
            continue;
        }

        // Find matching closing ')'.
        var depth: usize = 1;
        var j = i + prefix_len;
        while (j < raw.len) : (j += 1) {
            if (raw[j] == '(') {
                depth += 1;
            } else if (raw[j] == ')') {
                depth -= 1;
                if (depth == 0) {
                    return .{
                        .repeating = repeating,
                        .inner = raw[i + prefix_len .. j],
                    };
                }
            }
        }
        return null;
    }
    return null;
}

fn isIdentChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_';
}

fn parseGradientArgs(
    inner: []const u8,
    repeating: bool,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?LinearGradient {
    var parts: [max_stops + 2][]const u8 = undefined;
    const part_count = splitTopLevelCommas(inner, &parts) orelse return null;
    if (part_count < 2) return null;

    var grad: LinearGradient = .{
        .direction = .{ .angle_rad = std.math.pi }, // CSS default: `to bottom` (180deg)
        .repeating = repeating,
    };

    var stop_start: usize = 0;
    if (parseDirection(parts[0])) |dir| {
        grad.direction = dir;
        stop_start = 1;
    }

    if (part_count - stop_start < 2) return null;

    var i = stop_start;
    while (i < part_count) : (i += 1) {
        const parsed = parseColorStop(parts[i], current_color, len_ctx, scheme) orelse return null;
        if (grad.stop_count >= max_stops) return null;
        grad.stops[grad.stop_count] = .{ .color = parsed.color, .pos = parsed.pos1 };
        grad.stop_count += 1;
        if (parsed.pos2) |p2| {
            if (grad.stop_count >= max_stops) return null;
            grad.stops[grad.stop_count] = .{ .color = parsed.color, .pos = p2 };
            grad.stop_count += 1;
        }
    }

    if (grad.stop_count < 2) return null;
    return grad;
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

fn parseDirection(raw: []const u8) ?Direction {
    const s = css_v2.parser.trimCss(raw);
    if (s.len == 0) return null;

    // `to <side-or-corner>`
    if (std.ascii.startsWithIgnoreCase(s, "to")) {
        if (s.len > 2 and isCssSpace(s[2])) {
            const rest = css_v2.parser.trimCss(s[2..]);
            var it = std.mem.tokenizeAny(u8, rest, " \t\n\r\x0c");
            const k1 = it.next() orelse return null;
            const k2 = it.next();
            if (it.next() != null) return null;

            var horiz: i8 = 0; // -1 left, +1 right
            var vert: i8 = 0; // -1 top, +1 bottom

            if (!applySideKeyword(k1, &horiz, &vert)) return null;
            if (k2) |kw2| {
                if (!applySideKeyword(kw2, &horiz, &vert)) return null;
            }

            if (horiz == 0 and vert == -1) return .{ .angle_rad = 0.0 };
            if (horiz == 1 and vert == 0) return .{ .angle_rad = std.math.pi * 0.5 };
            if (horiz == 0 and vert == 1) return .{ .angle_rad = std.math.pi };
            if (horiz == -1 and vert == 0) return .{ .angle_rad = std.math.pi * 1.5 };
            if (horiz == 1 and vert == -1) return .{ .to_corner = .top_right };
            if (horiz == 1 and vert == 1) return .{ .to_corner = .bottom_right };
            if (horiz == -1 and vert == 1) return .{ .to_corner = .bottom_left };
            if (horiz == -1 and vert == -1) return .{ .to_corner = .top_left };
            return null;
        }
    }

    // Angle (`deg`, `rad`, `grad`, `turn`, or bare `0`).
    if (parseAngleRad(s)) |rad| {
        return .{ .angle_rad = rad };
    }
    return null;
}

fn applySideKeyword(kw: []const u8, horiz: *i8, vert: *i8) bool {
    if (std.ascii.eqlIgnoreCase(kw, "top")) {
        if (vert.* != 0) return false;
        vert.* = -1;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(kw, "bottom")) {
        if (vert.* != 0) return false;
        vert.* = 1;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(kw, "left")) {
        if (horiz.* != 0) return false;
        horiz.* = -1;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(kw, "right")) {
        if (horiz.* != 0) return false;
        horiz.* = 1;
        return true;
    }
    return false;
}

fn parseAngleRad(s: []const u8) ?f32 {
    if (std.mem.eql(u8, s, "0")) return 0.0;
    if (s.len > 3 and std.ascii.endsWithIgnoreCase(s, "deg")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        return if (std.math.isFinite(v)) v * (std.math.pi / 180.0) else null;
    }
    if (s.len > 4 and std.ascii.endsWithIgnoreCase(s, "grad")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        return if (std.math.isFinite(v)) v * (std.math.pi / 200.0) else null;
    }
    if (s.len > 4 and std.ascii.endsWithIgnoreCase(s, "turn")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        return if (std.math.isFinite(v)) v * (std.math.pi * 2.0) else null;
    }
    if (s.len > 3 and std.ascii.endsWithIgnoreCase(s, "rad")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        return if (std.math.isFinite(v)) v else null;
    }
    return null;
}

const ParsedStop = struct {
    color: layout_v2.Color,
    pos1: StopPosition = .auto,
    pos2: ?StopPosition = null,
};

fn parseColorStop(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?ParsedStop {
    var tokens: [3][]const u8 = undefined;
    const tok_count = splitTopLevelWhitespace(raw, &tokens) orelse return null;
    if (tok_count == 0) return null;

    const cv = css_v2.values.parseColorWithScheme(tokens[0], scheme) orelse return null;
    const col: layout_v2.Color = switch (cv) {
        .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
        .transparent => layout_v2.Color.transparent,
        .current_color => current_color,
    };

    var out: ParsedStop = .{ .color = col };
    if (tok_count >= 2) {
        out.pos1 = parseStopPosition(tokens[1], len_ctx) orelse return null;
    }
    if (tok_count == 3) {
        out.pos2 = parseStopPosition(tokens[2], len_ctx) orelse return null;
    }
    return out;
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

fn parseStopPosition(tok: []const u8, len_ctx: css_v2.LengthContext) ?StopPosition {
    const len = css_v2.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value)) return null;
    return switch (len.unit) {
        .percent => .{ .percent = len.value },
        else => .{ .px = len.toPx(len_ctx) },
    };
}

fn isCssSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}

/// Ending shape of a CSS `radial-gradient(...)`.
pub const RadialShape = enum {
    circle,
    ellipse,
};

/// Extent keyword of a CSS `radial-gradient(...)`.
pub const RadialExtent = enum {
    closest_side,
    farthest_side,
    closest_corner,
    farthest_corner,
};

/// Center position axis for a radial gradient.
pub const PositionDim = union(enum) {
    percent: f32,
    px: f32,

    pub fn resolve(self: PositionDim, ref_size: f32) f32 {
        if (!std.math.isFinite(ref_size)) return 0.0;
        const v = switch (self) {
            .percent => |p| if (std.math.isFinite(p)) (p / 100.0) * ref_size else 0.0,
            .px => |px| if (std.math.isFinite(px)) px else 0.0,
        };
        return if (std.math.isFinite(v)) v else 0.0;
    }
};

/// Ending shape sizing specification for a radial gradient.
pub const RadialSize = union(enum) {
    extent: RadialExtent,
    explicit_circle: StopPosition,
    explicit_ellipse: struct {
        rx: StopPosition,
        ry: StopPosition,
    },
};

/// Resolved pixel geometry of a radial gradient within a box.
pub const ResolvedRadialGeometry = struct {
    cx: f32,
    cy: f32,
    rx: f32,
    ry: f32,
};

/// Parsed, bounded CSS `radial-gradient(...)` or `repeating-radial-gradient(...)`.
pub const RadialGradient = struct {
    shape: RadialShape = .ellipse,
    size: RadialSize = .{ .extent = .farthest_corner },
    pos_x: PositionDim = .{ .percent = 50.0 },
    pos_y: PositionDim = .{ .percent = 50.0 },
    repeating: bool = false,
    stops: [max_stops]ColorStop = undefined,
    stop_count: u8 = 0,

    /// Resolves center `(cx, cy)` (box-relative) and radii `(rx, ry)` per CSS Images 3 §3.3.1.
    pub fn resolveGeometry(self: *const RadialGradient, w: f32, h: f32) ResolvedRadialGeometry {
        if (!std.math.isFinite(w) or !std.math.isFinite(h) or w <= 0.0 or h <= 0.0) {
            return .{ .cx = 0.0, .cy = 0.0, .rx = 0.0, .ry = 0.0 };
        }
        const cx = self.pos_x.resolve(w);
        const cy = self.pos_y.resolve(h);

        const dl = @abs(cx);
        const dr = @abs(w - cx);
        const dt = @abs(cy);
        const db = @abs(h - cy);

        const dx_min = @min(dl, dr);
        const dx_max = @max(dl, dr);
        const dy_min = @min(dt, db);
        const dy_max = @max(dt, db);

        var rx: f32 = 0.0;
        var ry: f32 = 0.0;

        switch (self.size) {
            .extent => |ext| switch (self.shape) {
                .circle => {
                    const r = switch (ext) {
                        .closest_side => @min(dx_min, dy_min),
                        .farthest_side => @max(dx_max, dy_max),
                        .closest_corner => @sqrt(dx_min * dx_min + dy_min * dy_min),
                        .farthest_corner => @sqrt(dx_max * dx_max + dy_max * dy_max),
                    };
                    rx = r;
                    ry = r;
                },
                .ellipse => switch (ext) {
                    .closest_side => {
                        rx = dx_min;
                        ry = dy_min;
                    },
                    .farthest_side => {
                        rx = dx_max;
                        ry = dy_max;
                    },
                    .closest_corner => {
                        const sqrt2: f32 = @sqrt(2.0);
                        rx = dx_min * sqrt2;
                        ry = dy_min * sqrt2;
                    },
                    .farthest_corner => {
                        const sqrt2: f32 = @sqrt(2.0);
                        rx = dx_max * sqrt2;
                        ry = dy_max * sqrt2;
                    },
                },
            },
            .explicit_circle => |r_dim| {
                const r = switch (r_dim) {
                    .px => |px| @max(0.0, px),
                    .percent => |p| @max(0.0, (p / 100.0) * @max(w, h)),
                    .auto => 0.0,
                };
                rx = r;
                ry = r;
            },
            .explicit_ellipse => |e| {
                rx = switch (e.rx) {
                    .px => |px| @max(0.0, px),
                    .percent => |p| @max(0.0, (p / 100.0) * w),
                    .auto => 0.0,
                };
                ry = switch (e.ry) {
                    .px => |px| @max(0.0, px),
                    .percent => |p| @max(0.0, (p / 100.0) * h),
                    .auto => 0.0,
                };
            },
        }

        if (!std.math.isFinite(rx) or rx < 0.0) rx = 0.0;
        if (!std.math.isFinite(ry) or ry < 0.0) ry = 0.0;
        return .{ .cx = cx, .cy = cy, .rx = rx, .ry = ry };
    }

    /// Resolves stop positions against the ending shape's gradient ray length `ray_len`.
    pub fn resolveStops(self: *const RadialGradient, ray_len: f32, out: *[max_stops]ResolvedStop) usize {
        var tmp: LinearGradient = .{
            .repeating = self.repeating,
            .stops = self.stops,
            .stop_count = self.stop_count,
        };
        return tmp.resolveStops(ray_len, out);
    }
};

/// Unified CSS background gradient (`linear-gradient` or `radial-gradient`).
pub const BackgroundGradient = union(enum) {
    linear: LinearGradient,
    radial: RadialGradient,
};

/// Extracts and parses the first valid `linear-gradient(...)`, `repeating-linear-gradient(...)`,
/// `radial-gradient(...)`, or `repeating-radial-gradient(...)` expression.
pub fn parseBackgroundGradient(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
) ?BackgroundGradient {
    return parseBackgroundGradientWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseBackgroundGradientWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?BackgroundGradient {
    if (raw.len == 0 or raw.len > max_gradient_input_bytes) return null;
    const found = findAnyGradientCall(raw) orelse return null;
    return switch (found.kind) {
        .linear => if (parseGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme)) |lg|
            .{ .linear = lg }
        else
            null,
        .radial => if (parseRadialGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme)) |rg|
            .{ .radial = rg }
        else
            null,
    };
}

/// Extracts and parses the first valid `radial-gradient(...)` or `repeating-radial-gradient(...)`.
pub fn parseRadialGradient(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
) ?RadialGradient {
    return parseRadialGradientWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseRadialGradientWithScheme(
    raw: []const u8,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?RadialGradient {
    if (raw.len == 0 or raw.len > max_gradient_input_bytes) return null;
    const found = findRadialGradientCall(raw) orelse return null;
    return parseRadialGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme);
}

const AnyGradientCall = struct {
    kind: enum { linear, radial },
    repeating: bool,
    inner: []const u8,
};

fn findAnyGradientCall(raw: []const u8) ?AnyGradientCall {
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const rest = raw[i..];
        var kind: @FieldType(AnyGradientCall, "kind") = .linear;
        var repeating = false;
        var prefix_len: usize = 0;

        if (std.ascii.startsWithIgnoreCase(rest, "repeating-linear-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .linear;
            repeating = true;
            prefix_len = "repeating-linear-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "linear-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .linear;
            repeating = false;
            prefix_len = "linear-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "repeating-radial-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .radial;
            repeating = true;
            prefix_len = "repeating-radial-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "radial-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .radial;
            repeating = false;
            prefix_len = "radial-gradient(".len;
        } else {
            continue;
        }

        var depth: usize = 1;
        var j = i + prefix_len;
        while (j < raw.len) : (j += 1) {
            if (raw[j] == '(') {
                depth += 1;
            } else if (raw[j] == ')') {
                depth -= 1;
                if (depth == 0) {
                    return .{
                        .kind = kind,
                        .repeating = repeating,
                        .inner = raw[i + prefix_len .. j],
                    };
                }
            }
        }
        return null;
    }
    return null;
}

fn findRadialGradientCall(raw: []const u8) ?GradientCall {
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const rest = raw[i..];
        var repeating = false;
        var prefix_len: usize = 0;
        if (std.ascii.startsWithIgnoreCase(rest, "repeating-radial-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            repeating = true;
            prefix_len = "repeating-radial-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "radial-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            repeating = false;
            prefix_len = "radial-gradient(".len;
        } else {
            continue;
        }

        var depth: usize = 1;
        var j = i + prefix_len;
        while (j < raw.len) : (j += 1) {
            if (raw[j] == '(') {
                depth += 1;
            } else if (raw[j] == ')') {
                depth -= 1;
                if (depth == 0) {
                    return .{
                        .repeating = repeating,
                        .inner = raw[i + prefix_len .. j],
                    };
                }
            }
        }
        return null;
    }
    return null;
}

fn parseRadialGradientArgs(
    inner: []const u8,
    repeating: bool,
    current_color: layout_v2.Color,
    len_ctx: css_v2.LengthContext,
    scheme: css_v2.ColorScheme,
) ?RadialGradient {
    var parts: [max_stops + 2][]const u8 = undefined;
    const part_count = splitTopLevelCommas(inner, &parts) orelse return null;
    if (part_count < 2) return null;

    var grad: RadialGradient = .{
        .repeating = repeating,
    };

    var stop_start: usize = 0;
    if (parseRadialPrelude(parts[0], len_ctx, &grad)) {
        stop_start = 1;
    }

    if (part_count - stop_start < 2) return null;

    var i = stop_start;
    while (i < part_count) : (i += 1) {
        const parsed = parseColorStop(parts[i], current_color, len_ctx, scheme) orelse return null;
        if (grad.stop_count >= max_stops) return null;
        grad.stops[grad.stop_count] = .{ .color = parsed.color, .pos = parsed.pos1 };
        grad.stop_count += 1;
        if (parsed.pos2) |p2| {
            if (grad.stop_count >= max_stops) return null;
            grad.stops[grad.stop_count] = .{ .color = parsed.color, .pos = p2 };
            grad.stop_count += 1;
        }
    }

    if (grad.stop_count < 2) return null;
    return grad;
}

fn parseRadialPrelude(raw: []const u8, len_ctx: css_v2.LengthContext, grad: *RadialGradient) bool {
    var tokens: [8][]const u8 = undefined;
    const tok_count = splitTopLevelWhitespace(raw, &tokens) orelse return false;
    if (tok_count == 0) return false;

    // Split around optional `at` keyword.
    var at_idx: ?usize = null;
    for (tokens[0..tok_count], 0..) |t, idx| {
        if (std.ascii.eqlIgnoreCase(t, "at")) {
            if (at_idx != null) return false;
            at_idx = idx;
        }
    }

    const shape_tokens = if (at_idx) |ai| tokens[0..ai] else tokens[0..tok_count];
    const pos_tokens = if (at_idx) |ai| tokens[ai + 1 .. tok_count] else &[_][]const u8{};
    if (at_idx != null and pos_tokens.len == 0) return false;

    var shape_opt: ?RadialShape = null;
    var extent_opt: ?RadialExtent = null;
    var explicit_dims: [2]StopPosition = undefined;
    var dim_count: usize = 0;

    for (shape_tokens) |tok| {
        if (std.ascii.eqlIgnoreCase(tok, "circle")) {
            if (shape_opt != null) return false;
            shape_opt = .circle;
        } else if (std.ascii.eqlIgnoreCase(tok, "ellipse")) {
            if (shape_opt != null) return false;
            shape_opt = .ellipse;
        } else if (std.ascii.eqlIgnoreCase(tok, "closest-side")) {
            if (extent_opt != null or dim_count > 0) return false;
            extent_opt = .closest_side;
        } else if (std.ascii.eqlIgnoreCase(tok, "farthest-side")) {
            if (extent_opt != null or dim_count > 0) return false;
            extent_opt = .farthest_side;
        } else if (std.ascii.eqlIgnoreCase(tok, "closest-corner")) {
            if (extent_opt != null or dim_count > 0) return false;
            extent_opt = .closest_corner;
        } else if (std.ascii.eqlIgnoreCase(tok, "farthest-corner")) {
            if (extent_opt != null or dim_count > 0) return false;
            extent_opt = .farthest_corner;
        } else if (parseNonNegRadialDim(tok, len_ctx)) |dim| {
            if (extent_opt != null or dim_count >= 2) return false;
            explicit_dims[dim_count] = dim;
            dim_count += 1;
        } else {
            return false;
        }
    }

    // Validate shape vs explicit radii.
    if (dim_count == 1) {
        if (shape_opt == .ellipse) return false;
        // Single length is only valid for circle (percent not allowed for single-length circle per CSS Images 3,
        // though we gracefully allow non-negative lengths).
        if (explicit_dims[0] == .percent) return false;
        grad.shape = .circle;
        grad.size = .{ .explicit_circle = explicit_dims[0] };
    } else if (dim_count == 2) {
        if (shape_opt == .circle) return false;
        grad.shape = .ellipse;
        grad.size = .{ .explicit_ellipse = .{ .rx = explicit_dims[0], .ry = explicit_dims[1] } };
    } else {
        grad.shape = shape_opt orelse .ellipse;
        grad.size = .{ .extent = extent_opt orelse .farthest_corner };
    }

    if (pos_tokens.len > 0) {
        if (!parseRadialPosition(pos_tokens, len_ctx, &grad.pos_x, &grad.pos_y)) return false;
    }

    return true;
}

fn parseNonNegRadialDim(tok: []const u8, len_ctx: css_v2.LengthContext) ?StopPosition {
    const len = css_v2.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value) or len.value < 0.0) return null;
    return switch (len.unit) {
        .percent => .{ .percent = len.value },
        else => .{ .px = @max(0.0, len.toPx(len_ctx)) },
    };
}

fn parseRadialPosition(
    toks: []const []const u8,
    len_ctx: css_v2.LengthContext,
    out_x: *PositionDim,
    out_y: *PositionDim,
) bool {
    if (toks.len == 0 or toks.len > 2) return false;
    if (toks.len == 1) {
        const t = toks[0];
        if (std.ascii.eqlIgnoreCase(t, "left")) {
            out_x.* = .{ .percent = 0.0 };
            out_y.* = .{ .percent = 50.0 };
            return true;
        }
        if (std.ascii.eqlIgnoreCase(t, "right")) {
            out_x.* = .{ .percent = 100.0 };
            out_y.* = .{ .percent = 50.0 };
            return true;
        }
        if (std.ascii.eqlIgnoreCase(t, "top")) {
            out_x.* = .{ .percent = 50.0 };
            out_y.* = .{ .percent = 0.0 };
            return true;
        }
        if (std.ascii.eqlIgnoreCase(t, "bottom")) {
            out_x.* = .{ .percent = 50.0 };
            out_y.* = .{ .percent = 100.0 };
            return true;
        }
        if (std.ascii.eqlIgnoreCase(t, "center")) {
            out_x.* = .{ .percent = 50.0 };
            out_y.* = .{ .percent = 50.0 };
            return true;
        }
        const dim = parsePosDim(t, len_ctx) orelse return false;
        out_x.* = dim;
        out_y.* = .{ .percent = 50.0 };
        return true;
    }

    // 2 tokens: handle swapped keywords like `top left` as well as `<x> <y>`.
    const t0 = toks[0];
    const t1 = toks[1];
    const t0_vert = std.ascii.eqlIgnoreCase(t0, "top") or std.ascii.eqlIgnoreCase(t0, "bottom");
    const t1_horiz = std.ascii.eqlIgnoreCase(t1, "left") or std.ascii.eqlIgnoreCase(t1, "right");
    if (t0_vert or t1_horiz) {
        const px = parseHorizPos(t1, len_ctx) orelse return false;
        const py = parseVertPos(t0, len_ctx) orelse return false;
        out_x.* = px;
        out_y.* = py;
        return true;
    }
    const px = parseHorizPos(t0, len_ctx) orelse return false;
    const py = parseVertPos(t1, len_ctx) orelse return false;
    out_x.* = px;
    out_y.* = py;
    return true;
}

fn parseHorizPos(tok: []const u8, len_ctx: css_v2.LengthContext) ?PositionDim {
    if (std.ascii.eqlIgnoreCase(tok, "left")) return .{ .percent = 0.0 };
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .percent = 50.0 };
    if (std.ascii.eqlIgnoreCase(tok, "right")) return .{ .percent = 100.0 };
    return parsePosDim(tok, len_ctx);
}

fn parseVertPos(tok: []const u8, len_ctx: css_v2.LengthContext) ?PositionDim {
    if (std.ascii.eqlIgnoreCase(tok, "top")) return .{ .percent = 0.0 };
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .percent = 50.0 };
    if (std.ascii.eqlIgnoreCase(tok, "bottom")) return .{ .percent = 100.0 };
    return parsePosDim(tok, len_ctx);
}

fn parsePosDim(tok: []const u8, len_ctx: css_v2.LengthContext) ?PositionDim {
    const len = css_v2.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value)) return null;
    return switch (len.unit) {
        .percent => .{ .percent = len.value },
        else => .{ .px = len.toPx(len_ctx) },
    };
}

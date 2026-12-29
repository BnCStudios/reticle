const std = @import("std");
const css_mod = @import("css");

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
    /// `layout_mod.buildDisplayList` emits `.rounded_rect` / rounded `.stroke_rect`.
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

/// Larger radii are cut to this, so that sums of them stay finite.
const max_radius = 1e18;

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

    pub fn isFinite(self: ResolvedCornerRadii) bool {
        inline for (@typeInfo(ResolvedCornerRadii).@"struct".field_names) |name| {
            if (!std.math.isFinite(@field(self, name))) return false;
        }
        return true;
    }

    pub fn isZero(self: ResolvedCornerRadii) bool {
        return (self.tl_x <= 0.0 or self.tl_y <= 0.0) and
            (self.tr_x <= 0.0 or self.tr_y <= 0.0) and
            (self.br_x <= 0.0 or self.br_y <= 0.0) and
            (self.bl_x <= 0.0 or self.bl_y <= 0.0);
    }

    /// Applies CSS Backgrounds & Borders Level 3 §5.5 scaling factor `f`.
    pub fn clampToBox(self: *ResolvedCornerRadii, w: f32, h: f32) void {
        if (!(w > 0.0 and h > 0.0)) {
            self.* = .{};
            return;
        }
        inline for (@typeInfo(ResolvedCornerRadii).@"struct".field_names) |name| {
            const r = &@field(self, name);
            r.* = if (r.* > 0.0) @min(r.*, max_radius) else 0.0;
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

    /// The corners of the shadow of a box that is `by` larger on each side (CSS
    /// Backgrounds 3, corner shaping): small corners stay sharper than round ones.
    pub fn outsetFor(self: ResolvedCornerRadii, box_w: f32, box_h: f32, by: f32) ResolvedCornerRadii {
        if (by == 0) return self;
        var out = self;
        inline for (.{ "tl", "tr", "br", "bl" }) |corner| {
            const x = &@field(out, corner ++ "_x");
            const y = &@field(out, corner ++ "_y");
            if (x.* > 0 or y.* > 0) {
                const coverage = 2.0 * @min(x.* / box_w, y.* / box_h);
                x.* = outsetRadius(x.*, by, coverage);
                y.* = outsetRadius(y.*, by, coverage);
            }
        }
        out.clampToBox(box_w + 2.0 * by, box_h + 2.0 * by);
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

fn outsetRadius(r: f32, by: f32, coverage: f32) f32 {
    if (r > by or coverage > 1) return @max(0.0, r + by);
    const rest = 1.0 - r / by;
    return r + by * (1.0 - rest * rest * rest * (1.0 - coverage * coverage * coverage));
}

fn adjustCornerRadius(r: f32, spread: f32) f32 {
    if (!std.math.isFinite(r) or !std.math.isFinite(spread) or r <= 0.0) return 0.0;
    return @max(0.0, r + spread);
}

/// Parses a single corner longhand value (`<length-percentage> [<length-percentage>]?`).
pub fn parseCornerRadiusValue(raw: []const u8, len_ctx: css_mod.LengthContext) CornerSpec {
    const s = css_mod.parser.trimCss(raw);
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
pub fn parseBorderRadiusShorthand(raw: []const u8, len_ctx: css_mod.LengthContext) CornerRadiiSpec {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return .{};

    var horiz_str = s;
    var vert_str: ?[]const u8 = null;
    if (std.mem.indexOfScalar(u8, s, '/')) |slash| {
        horiz_str = css_mod.parser.trimCss(s[0..slash]);
        vert_str = css_mod.parser.trimCss(s[slash + 1 ..]);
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

fn parseFourDims(raw: []const u8, len_ctx: css_mod.LengthContext) ?[4]RadiusDim {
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

fn parseRadiusDim(tok: []const u8, len_ctx: css_mod.LengthContext) ?RadiusDim {
    const len = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value) or len.value < 0.0) return null;
    return switch (len.unit) {
        .percent => .{ .value = len.value, .is_percent = true },
        else => .{ .value = @max(0.0, len.toPx(len_ctx)), .is_percent = false },
    };
}

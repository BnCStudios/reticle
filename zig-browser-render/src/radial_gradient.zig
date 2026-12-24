const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");
const gradient_stops = @import("gradient_stops.zig");
const linear_gradient = @import("linear_gradient.zig");

const StopPosition = gradient_stops.StopPosition;
const max_stops = gradient_stops.max_stops;
const ColorStop = gradient_stops.ColorStop;
const ResolvedStop = gradient_stops.ResolvedStop;
const LinearGradient = linear_gradient.LinearGradient;
const max_gradient_input_bytes = gradient_stops.max_gradient_input_bytes;
const GradientCall = gradient_stops.GradientCall;
const isIdentChar = gradient_stops.isIdentChar;
const splitTopLevelCommas = gradient_stops.splitTopLevelCommas;
const parseColorStop = gradient_stops.parseColorStop;
const splitTopLevelWhitespace = gradient_stops.splitTopLevelWhitespace;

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

/// Extracts and parses the first valid `radial-gradient(...)` or `repeating-radial-gradient(...)`.
pub fn parseRadialGradient(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
) ?RadialGradient {
    return parseRadialGradientWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseRadialGradientWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?RadialGradient {
    if (raw.len == 0 or raw.len > max_gradient_input_bytes) return null;
    const found = findRadialGradientCall(raw) orelse return null;
    return parseRadialGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme);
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

pub fn parseRadialGradientArgs(
    inner: []const u8,
    repeating: bool,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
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

fn parseRadialPrelude(raw: []const u8, len_ctx: css_mod.LengthContext, grad: *RadialGradient) bool {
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

fn parseNonNegRadialDim(tok: []const u8, len_ctx: css_mod.LengthContext) ?StopPosition {
    const len = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value) or len.value < 0.0) return null;
    return switch (len.unit) {
        .percent => .{ .percent = len.value },
        else => .{ .px = @max(0.0, len.toPx(len_ctx)) },
    };
}

fn parseRadialPosition(
    toks: []const []const u8,
    len_ctx: css_mod.LengthContext,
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

fn parseHorizPos(tok: []const u8, len_ctx: css_mod.LengthContext) ?PositionDim {
    if (std.ascii.eqlIgnoreCase(tok, "left")) return .{ .percent = 0.0 };
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .percent = 50.0 };
    if (std.ascii.eqlIgnoreCase(tok, "right")) return .{ .percent = 100.0 };
    return parsePosDim(tok, len_ctx);
}

fn parseVertPos(tok: []const u8, len_ctx: css_mod.LengthContext) ?PositionDim {
    if (std.ascii.eqlIgnoreCase(tok, "top")) return .{ .percent = 0.0 };
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .percent = 50.0 };
    if (std.ascii.eqlIgnoreCase(tok, "bottom")) return .{ .percent = 100.0 };
    return parsePosDim(tok, len_ctx);
}

fn parsePosDim(tok: []const u8, len_ctx: css_mod.LengthContext) ?PositionDim {
    const len = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value)) return null;
    return switch (len.unit) {
        .percent => .{ .percent = len.value },
        else => .{ .px = len.toPx(len_ctx) },
    };
}

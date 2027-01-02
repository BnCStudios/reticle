const std = @import("std");
const css_mod = @import("css");
const splitWhitespaceOutsideParens = @import("value_tokens.zig").splitWhitespaceOutsideParens;
const layout_mod = @import("layout");
const Percentages = @import("percentages.zig").Percentages;

const Allocator = std.mem.Allocator;
const Calc = layout_mod.Calc;
const Rect = layout_mod.Rect;

pub const ImageRendering = enum(u8) {
    auto,
    pixelated,
    crisp_edges,

    pub fn isNearest(self: ImageRendering) bool {
        return self == .pixelated or self == .crisp_edges;
    }
};

pub fn parseImageRendering(raw: []const u8) ImageRendering {
    const s = css_mod.parser.trimCss(raw);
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
    const s = css_mod.parser.trimCss(raw);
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
    /// What only the free space decides. It is added to the others.
    x_calc: ?*const Calc = null,
    y_calc: ?*const Calc = null,

    pub const center: Position2D = .{ .x_pct = 0.5, .y_pct = 0.5 };
    pub const top_left: Position2D = .{ .x_pct = 0.0, .y_pct = 0.0 };

    pub fn resolve(self: Position2D, container_w: f32, container_h: f32, item_w: f32, item_h: f32) struct { x: f32, y: f32 } {
        return .{
            .x = along(container_w - item_w, self.x_pct, self.x_px, self.x_calc),
            .y = along(container_h - item_h, self.y_pct, self.y_px, self.y_calc),
        };
    }

    fn along(free: f32, pct: f32, px: f32, calc: ?*const Calc) f32 {
        const linear = free * pct + px;
        return if (calc) |c| linear + (c.eval(c, free) orelse 0) else linear;
    }

    fn of(x: Coord, y: Coord) Position2D {
        return .{ .x_pct = x.pct, .x_px = x.px, .x_calc = x.calc, .y_pct = y.pct, .y_px = y.px, .y_calc = y.calc };
    }
};

/// Calculations stay in `arena`.
pub fn parsePosition2D(arena: Allocator, raw: []const u8, len_ctx: css_mod.LengthContext, default_pos: Position2D) Allocator.Error!Position2D {
    var words: [4][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(raw, &words);
    if (count == 0) return default_pos;
    if (count > 2) return try fromEdges(arena, words[0..count], len_ctx) orelse default_pos;

    if (count == 1) {
        const t = words[0];
        if (std.ascii.eqlIgnoreCase(t, "center")) return Position2D.center;
        if (std.ascii.eqlIgnoreCase(t, "left")) return .{ .x_pct = 0.0, .y_pct = 0.5 };
        if (std.ascii.eqlIgnoreCase(t, "right")) return .{ .x_pct = 1.0, .y_pct = 0.5 };
        if (std.ascii.eqlIgnoreCase(t, "top")) return .{ .x_pct = 0.5, .y_pct = 0.0 };
        if (std.ascii.eqlIgnoreCase(t, "bottom")) return .{ .x_pct = 0.5, .y_pct = 1.0 };
        return .of(try parsePosCoord(arena, t, true, len_ctx) orelse return default_pos, .{ .pct = 0.5 });
    }

    var t0 = words[0];
    var t1 = words[1];
    const t0_is_y = std.ascii.eqlIgnoreCase(t0, "top") or std.ascii.eqlIgnoreCase(t0, "bottom");
    // Keywords name their axis, so `top left` and `center left` are read in the other order.
    const t1_is_x = std.ascii.eqlIgnoreCase(t1, "left") or std.ascii.eqlIgnoreCase(t1, "right");
    if ((t0_is_y and (t1_is_x or std.ascii.eqlIgnoreCase(t1, "center"))) or (std.ascii.eqlIgnoreCase(t0, "center") and t1_is_x)) {
        std.mem.swap([]const u8, &t0, &t1);
    }

    const x = try parsePosCoord(arena, t0, true, len_ctx) orelse return default_pos;
    const y = try parsePosCoord(arena, t1, false, len_ctx) orelse return default_pos;
    return .of(x, y);
}

/// An edge for each axis and how far it is from there, as in `right 10px center`.
fn fromEdges(arena: Allocator, words: []const []const u8, len_ctx: css_mod.LengthContext) Allocator.Error!?Position2D {
    var x: ?Coord = null;
    var y: ?Coord = null;
    var i: usize = 0;
    while (i < words.len) {
        const edge = words[i];
        i += 1;
        // It is for the axis that the other one does not name.
        if (std.ascii.eqlIgnoreCase(edge, "center")) continue;
        const is_far = std.ascii.eqlIgnoreCase(edge, "right") or std.ascii.eqlIgnoreCase(edge, "bottom");
        const is_x = std.ascii.eqlIgnoreCase(edge, "left") or std.ascii.eqlIgnoreCase(edge, "right");
        if (!is_x and !is_far and !std.ascii.eqlIgnoreCase(edge, "top")) return null;
        var at: Coord = .{ .pct = if (is_far) 1 else 0 };
        if (i < words.len) if (try parseOffset(arena, words[i], is_far, len_ctx)) |offset| {
            at = offset;
            i += 1;
        };
        const axis = if (is_x) &x else &y;
        if (axis.* != null) return null;
        axis.* = at;
    }
    const middle: Coord = .{ .pct = 0.5 };
    return .of(x orelse middle, y orelse middle);
}

const Coord = struct { pct: f32 = 0, px: f32 = 0, calc: ?*const Calc = null };

fn parsePosCoord(arena: Allocator, tok: []const u8, is_x: bool, len_ctx: css_mod.LengthContext) Allocator.Error!?Coord {
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .pct = 0.5 };
    if (std.ascii.eqlIgnoreCase(tok, if (is_x) "left" else "top")) return .{};
    if (std.ascii.eqlIgnoreCase(tok, if (is_x) "right" else "bottom")) return .{ .pct = 1 };
    return parseOffset(arena, tok, false, len_ctx);
}

/// How far `tok` is from the near edge, or from the far one.
fn parseOffset(arena: Allocator, tok: []const u8, is_far: bool, len_ctx: css_mod.LengthContext) Allocator.Error!?Coord {
    const l = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(l.value)) return null;
    var plain = len_ctx;
    plain.percent_base = 0;
    const start: Coord = .{ .pct = if (is_far) 1 else 0 };
    if (l.has_math_expr and l.dependsOnPercentage()) {
        return .{ .pct = start.pct, .calc = try Percentages.make(arena, .{ .length = l, .units = plain, .is_back = is_far }) };
    }
    const at: Coord = if (l.is_calc and !l.has_math_expr)
        .{ .pct = l.calc_terms.percent * 0.01, .px = l.toPx(plain) }
    else if (l.unit == .percent) .{ .pct = l.value * 0.01 } else .{ .px = l.toPx(plain) };
    return if (is_far) .{ .pct = start.pct - at.pct, .px = -at.px } else at;
}

const nothing: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 };

/// The rectangle that an image of `img_w` by `img_h` is drawn into, for the
/// content box `box`. It can reach outside `box`, which the caller clips to.
///
/// The result is always finite. It has no area when an input is not finite
/// or the result would overflow. A box or image with no area gives `box`.
pub fn placeObjectFit(
    box: Rect,
    img_w: f32,
    img_h: f32,
    fit: ObjectFit,
    pos: Position2D,
) Rect {
    if (!isFinite(box) or !std.math.isFinite(img_w) or !std.math.isFinite(img_h)) return nothing;
    if (img_w <= 0.0 or img_h <= 0.0 or box.w <= 0.0 or box.h <= 0.0) return box;

    var draw_w = box.w;
    var draw_h = box.h;

    // The scale of a tiny image may be larger than any `f32`.
    const across = @as(f64, box.w) / img_w;
    const down = @as(f64, box.h) / img_h;
    const scale: ?f64 = switch (fit) {
        .fill => null,
        .contain => @min(across, down),
        .cover => @max(across, down),
        .none => 1.0,
        .scale_down => @min(1.0, across, down),
    };
    if (scale) |by| {
        draw_w = @floatCast(img_w * by);
        draw_h = @floatCast(img_h * by);
    }

    const off = pos.resolve(box.w, box.h, draw_w, draw_h);
    const placed: Rect = .{
        .x = box.x + off.x,
        .y = box.y + off.y,
        .w = draw_w,
        .h = draw_h,
    };
    return if (isFinite(placed)) placed else nothing;
}

fn isFinite(r: Rect) bool {
    return std.math.isFinite(r.x) and std.math.isFinite(r.y) and std.math.isFinite(r.w) and std.math.isFinite(r.h);
}

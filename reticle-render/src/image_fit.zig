const std = @import("std");
const css_mod = @import("css");
const splitWhitespaceOutsideParens = @import("value_tokens.zig").splitWhitespaceOutsideParens;
const Rect = @import("layout").Rect;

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

    pub const center: Position2D = .{ .x_pct = 0.5, .y_pct = 0.5 };
    pub const top_left: Position2D = .{ .x_pct = 0.0, .y_pct = 0.0 };

    pub fn resolve(self: Position2D, container_w: f32, container_h: f32, item_w: f32, item_h: f32) struct { x: f32, y: f32 } {
        return .{
            .x = (container_w - item_w) * self.x_pct + self.x_px,
            .y = (container_h - item_h) * self.y_pct + self.y_px,
        };
    }
};

pub fn parsePosition2D(raw: []const u8, len_ctx: css_mod.LengthContext, default_pos: Position2D) Position2D {
    var words: [4][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(raw, &words);
    if (count == 0) return default_pos;
    if (count > 2) return fromEdges(words[0..count], len_ctx) orelse default_pos;

    if (count == 1) {
        const t = words[0];
        if (std.ascii.eqlIgnoreCase(t, "center")) return Position2D.center;
        if (std.ascii.eqlIgnoreCase(t, "left")) return .{ .x_pct = 0.0, .y_pct = 0.5 };
        if (std.ascii.eqlIgnoreCase(t, "right")) return .{ .x_pct = 1.0, .y_pct = 0.5 };
        if (std.ascii.eqlIgnoreCase(t, "top")) return .{ .x_pct = 0.5, .y_pct = 0.0 };
        if (std.ascii.eqlIgnoreCase(t, "bottom")) return .{ .x_pct = 0.5, .y_pct = 1.0 };
        const x = parsePosCoord(t, true, len_ctx) orelse return default_pos;
        return .{ .x_pct = x.pct, .x_px = x.px, .y_pct = 0.5, .y_px = 0.0 };
    }

    var t0 = words[0];
    var t1 = words[1];
    const t0_is_y = std.ascii.eqlIgnoreCase(t0, "top") or std.ascii.eqlIgnoreCase(t0, "bottom");
    // Keywords name their axis, so `top left` and `center left` are read in the other order.
    const t1_is_x = std.ascii.eqlIgnoreCase(t1, "left") or std.ascii.eqlIgnoreCase(t1, "right");
    if ((t0_is_y and (t1_is_x or std.ascii.eqlIgnoreCase(t1, "center"))) or (std.ascii.eqlIgnoreCase(t0, "center") and t1_is_x)) {
        std.mem.swap([]const u8, &t0, &t1);
    }

    const x = parsePosCoord(t0, true, len_ctx) orelse return default_pos;
    const y = parsePosCoord(t1, false, len_ctx) orelse return default_pos;
    return .{ .x_pct = x.pct, .x_px = x.px, .y_pct = y.pct, .y_px = y.px };
}

/// An edge for each axis and how far it is from there, as in `right 10px center`.
fn fromEdges(words: []const []const u8, len_ctx: css_mod.LengthContext) ?Position2D {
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
        var at: Coord = .{};
        if (i < words.len) if (parseOffset(words[i], len_ctx)) |offset| {
            at = offset;
            i += 1;
        };
        if (is_far) at = .{ .pct = 1 - at.pct, .px = -at.px };
        const axis = if (is_x) &x else &y;
        if (axis.* != null) return null;
        axis.* = at;
    }
    const middle: Coord = .{ .pct = 0.5 };
    const across = x orelse middle;
    const down = y orelse middle;
    return .{ .x_pct = across.pct, .x_px = across.px, .y_pct = down.pct, .y_px = down.px };
}

const Coord = struct { pct: f32 = 0, px: f32 = 0 };

fn parsePosCoord(tok: []const u8, is_x: bool, len_ctx: css_mod.LengthContext) ?Coord {
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .pct = 0.5 };
    if (std.ascii.eqlIgnoreCase(tok, if (is_x) "left" else "top")) return .{};
    if (std.ascii.eqlIgnoreCase(tok, if (is_x) "right" else "bottom")) return .{ .pct = 1 };
    return parseOffset(tok, len_ctx);
}

fn parseOffset(tok: []const u8, len_ctx: css_mod.LengthContext) ?Coord {
    const l = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(l.value)) return null;
    var plain = len_ctx;
    plain.percent_base = 0;
    if (l.is_calc and !l.has_math_expr) return .{ .pct = l.calc_terms.percent * 0.01, .px = l.toPx(plain) };
    return if (l.unit == .percent) .{ .pct = l.value * 0.01 } else .{ .px = l.toPx(plain) };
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

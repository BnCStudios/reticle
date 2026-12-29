const std = @import("std");
const css_mod = @import("css");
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
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return default_pos;

    var tokens: [2][]const u8 = undefined;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(u8, s, " \t\r\n\x0c");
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
    // Keywords name their axis, so `top left` and `center left` are read in the other order.
    const t1_is_x = std.ascii.eqlIgnoreCase(t1, "left") or std.ascii.eqlIgnoreCase(t1, "right");
    if ((t0_is_y and (t1_is_x or std.ascii.eqlIgnoreCase(t1, "center"))) or (std.ascii.eqlIgnoreCase(t0, "center") and t1_is_x)) {
        std.mem.swap([]const u8, &t0, &t1);
    }

    const x = parsePosCoord(t0, true, len_ctx) orelse return default_pos;
    const y = parsePosCoord(t1, false, len_ctx) orelse return default_pos;
    return .{ .x_pct = x.pct, .x_px = x.px, .y_pct = y.pct, .y_px = y.px };
}

fn parsePosCoord(tok: []const u8, is_x: bool, len_ctx: css_mod.LengthContext) ?struct { pct: f32, px: f32 } {
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .pct = 0.5, .px = 0.0 };
    if (is_x) {
        if (std.ascii.eqlIgnoreCase(tok, "left")) return .{ .pct = 0.0, .px = 0.0 };
        if (std.ascii.eqlIgnoreCase(tok, "right")) return .{ .pct = 1.0, .px = 0.0 };
    } else {
        if (std.ascii.eqlIgnoreCase(tok, "top")) return .{ .pct = 0.0, .px = 0.0 };
        if (std.ascii.eqlIgnoreCase(tok, "bottom")) return .{ .pct = 1.0, .px = 0.0 };
    }
    const l = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(l.value)) return null;
    return switch (l.unit) {
        .percent => .{ .pct = l.value * 0.01, .px = 0.0 },
        else => .{ .pct = 0.0, .px = l.toPx(len_ctx) },
    };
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

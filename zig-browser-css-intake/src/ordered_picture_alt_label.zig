//! One real nonempty alternate text run inside a neutral standards-mode
//! block IMG. No bitmap, URL, synthetic face, DOM mutation or action.
//! Formatting, glyph emission and final ink qualification are separate.
const std = @import("std");
const css = @import("cascade");
const layout = @import("layout");
const font = @import("browser_font_contract");
const image = @import("ordered_terminal_picture_scope.zig");
const ink = layout.ImageFallbackInk;
const shaping = font.OrdinaryOutlineRun;
const alt_error = error.UnprovedOrderedPictureAltLabel;
const max_bytes = 96;
const unit: u32 = layout.subpixels_per_px;

/// The HTML/CSS formatter owns this choice: non-replaced alternate text
/// is never a decoded image and never blindly inherits a ratio box.
pub const AutoBlock = enum {
    content_only,
    preferred_ratio_with_content_minimum,
};

/// A UA indicator is distinct from author's alternate text. A proved
/// rectangle represents all native indicator ink (not its color pixels).
/// Existing indicator code must supply it, never an external image path.
pub const Indicator = union(enum) {
    unproved,
    no_draw: ink.Owner,
    drawn: struct {
        owner: ink.Owner,
        inline_advance_64: u32,
        block_contribution_64: u32,
        local_ink: ink.Bounds,
    },
};

pub const Profile = struct {
    owner: ink.Owner,
    /// Host-selected face with exact authorized captured-font identity.
    face_id: u32,
    allow_authentic_ordinary_strut: bool = false,
    /// From resolved CSS plus exact ordinary enrolled face metrics.
    resolved_line_height_64: u32,
    /// Ordinary native SVG path paint's contract (outward pixel guard).
    /// Obtained once for this class of rasterizer; not an author's style.
    font_raster_margin_64: u32,
    auto_block: AutoBlock,
    indicator: Indicator,
};

pub const Flow = struct {
    owner: ink.Owner,
    text: []const u8,
    requested_font_px: f64,
    face_id: u32,
    color: css.Color,
    positions: []const font.PositionedAsciiGlyph,
    outline: font.OutlineRunInk,
    raster_margin_64: u32,
    pen_inline_64: u32,
    baseline_64: u32,
    line_height_64: u32,
    advance_64: u32,
    image_width_64: u32,
    holder_width_64: u32,
    image_height_64: u32,
    indicator: ?ink.Bounds,
};

fn same(a: ink.Owner, b: ink.Owner) bool {
    return a.source != 0 and a.generation != 0 and a.source == b.source and a.generation == b.generation;
}

fn normalText(label: []const u8, c: *const css.Computed) bool {
    if (label.len < 2 or label.len > max_bytes or label[0] == ' ' or label[label.len - 1] == ' ' or
        std.mem.indexOf(u8, label, "  ") != null or c.wide_color_omissions != 0)
        return false;
    for (label) |x| if (x < ' ' or x > '~') return false;
    const s = &c.style;
    return s.font_family != null and std.math.isFinite(c.font_px) and c.font_px >= 8 and c.font_px <= 96 and
        c.font_px == @floor(c.font_px) and (s.direction orelse .ltr) == .ltr and
        (s.white_space orelse .normal) == .normal and
        ((s.text_align orelse .start) == .start or s.text_align == .left) and
        (s.text_align_last orelse .auto) == .auto and (s.text_transform orelse .none) == .none and
        (s.text_decoration_line orelse .none) == .none and s.text_box_trim == null and s.text_indent == null and
        (s.letter_spacing orelse 0) == 0 and (s.font_variant_ligatures orelse .normal) == .normal and
        (s.font_feature_settings orelse css.FontFeatures{}).isNormal() and s.font_variant_numeric != .tabular;
}

fn lineHeight(c: *const css.Computed, resolved: u32) !bool {
    const authored_px: ?f64 = if (c.style.line_height) |height| switch (height) {
        .normal => null,
        .px => |x| x,
        .number => |n| @floor(c.font_px * unit) * n / unit,
    } else null;
    if (resolved < unit or resolved > layout.max_metric * unit) return alt_error;
    if (authored_px) |px| {
        const frac = @floor(px * unit);
        if (!std.math.isFinite(frac) or frac != @as(f64, @floatFromInt(resolved))) return alt_error;
    }
    return authored_px == null;
}

fn markerReservation(profile: Profile) !struct { inline_64: u32, block_64: u32, local_ink: ?ink.Bounds } {
    return switch (profile.indicator) {
        .unproved => alt_error,
        .no_draw => |owner| if (same(owner, profile.owner))
            .{ .inline_64 = 0, .block_64 = 0, .local_ink = null }
        else
            alt_error,
        .drawn => |m| if (same(m.owner, profile.owner) and
            m.inline_advance_64 > 0 and m.inline_advance_64 <= 32 * unit and
            m.block_contribution_64 <= 32 * unit)
            .{ .inline_64 = m.inline_advance_64, .block_64 = m.block_contribution_64, .local_ink = m.local_ink }
        else
            alt_error,
    };
}

/// Standalone block formatting. One actual verified uninterrupted run
/// must fit beside the same-frame indicator reservation. The ratio is
/// merely the preferred auto block size; measured min-content wins.
pub noinline fn measure(
    arena: std.mem.Allocator,
    source: *const image.Evidence,
    computed: *const css.Computed,
    provider: font.TextMetricsProvider,
    holder_width_64: u32,
    profile: Profile,
) !Flow {
    if (@as(u32, source.subjects.image) + 1 != profile.owner.source or profile.owner.generation == 0 or
        profile.face_id == 0 or profile.font_raster_margin_64 < unit or profile.font_raster_margin_64 > 2 * unit)
        return alt_error;
    const label = switch (source.alternate) {
        .literal_text => |value| value,
        .absent, .explicit_empty => return alt_error,
    };
    if (!normalText(label, computed)) return alt_error;
    const color = computed.style.color orelse return alt_error;
    if (color.a != 255) return alt_error;
    const marker = try markerReservation(profile);
    const preferred = try source.hints.preferredBox(holder_width_64);
    const width = preferred.image_inline_64;
    if (marker.inline_64 >= width) return alt_error;
    const line_64 = profile.resolved_line_height_64;
    const ordinary_normal = try lineHeight(computed, line_64);
    const run = try shaping.position(provider, .{
        .family = computed.style.font_family,
        .weight = computed.style.font_weight orelse 400,
        .font_px = computed.font_px,
        .text = label,
        .synthesis = font.uprightSynthesis(&computed.style),
    }, .positioned_ascii, .{
        .exact_used_face = profile.face_id,
        .line_box_64 = line_64,
        .content_inline_64 = width - marker.inline_64,
        .allow_authentic_ordinary_strut = profile.allow_authentic_ordinary_strut,
    });
    const positions = run.positions.positioned_ascii[0..label.len];
    for (positions) |slot| if (slot.substitute_glyph != 0) return alt_error;
    if (run.face.unicode_count != 0 or
        (ordinary_normal and line_64 != run.face.normal_line_height * unit) or
        @as(u64, run.face.ascent_64) + run.face.descent_64 > line_64)
        return alt_error;
    const baseline = @as(u32, @intCast(run.strut_64[0]));
    const outlines = run.ink;
    if (@as(i64, baseline) + outlines.top_64 < 0 or @as(i64, baseline) + outlines.bottom_64 > line_64 or
        @as(i64, marker.inline_64) + outlines.left_64 < 0 or
        @as(i64, marker.inline_64) + outlines.right_64 > width)
        return alt_error;
    const natural = @max(line_64, marker.block_64);
    return .{
        .owner = profile.owner,
        .text = label,
        .requested_font_px = computed.font_px,
        .face_id = run.face.face_id,
        .color = color,
        .positions = try arena.dupe(font.PositionedAsciiGlyph, positions),
        .outline = outlines,
        .raster_margin_64 = profile.font_raster_margin_64,
        .pen_inline_64 = marker.inline_64,
        .baseline_64 = baseline,
        .line_height_64 = line_64,
        .advance_64 = run.width_64,
        .image_width_64 = width,
        .holder_width_64 = holder_width_64,
        .image_height_64 = if (profile.auto_block == .preferred_ratio_with_content_minimum)
            @max(natural, preferred.ratio_block_64)
        else
            natural,
        .indicator = marker.local_ink,
    };
}

pub const Placement = struct {
    owner: ink.Owner,
    precise_x_64: u32,
    precise_y_64: u32,
    integer_x_64: u32,
    integer_y_64: u32,
    image_width_64: u32,
    image_height_64: u32,
};

pub const Emission = struct {
    /// This paired output can become ordinary outline primitives; it
    /// is not by itself a published frame or full UA indicator paint.
    line: layout.Line,
    face_id: u32,
    text: []const u8,
    positions: []const font.PositionedAsciiGlyph,
    color: css.Color,
    text_ink: ink.Bounds,
    indicator_ink: ?ink.Bounds,
    owner: ink.Owner,

    pub fn decision(out: Emission, owner: ink.Owner, aperture: ink.Rect) !ink.Decision {
        if (owner.source != out.line.node_id) return alt_error;
        var ranges: [2]ink.Bounds = undefined;
        ranges[0] = out.text_ink;
        const count: usize = if (out.indicator_ink) |m| count: {
            ranges[1] = m;
            break :count 2;
        } else 1;
        return ink.decide(owner, aperture, .{ .owner = out.owner, .projection = .{ .all_primitives = ranges[0..count] } });
    }
};

fn shifted(b: ink.Rect, x: u32, y: u32) !ink.Rect {
    return .{
        .left = std.math.add(i64, x, b.left) catch return alt_error,
        .top = std.math.add(i64, y, b.top) catch return alt_error,
        .right = std.math.add(i64, x, b.right) catch return alt_error,
        .bottom = std.math.add(i64, y, b.bottom) catch return alt_error,
    };
}

fn outlineBounds(flow: *const Flow, x: u32, y: u32) ink.Rect {
    const guard = @as(i64, flow.raster_margin_64);
    const a = @as(i64, x) + flow.pen_inline_64;
    const b = @as(i64, y) + flow.baseline_64;
    return .{
        .left = a + flow.outline.left_64 - guard,
        .top = b + flow.outline.top_64 - guard,
        .right = a + flow.outline.right_64 + guard,
        .bottom = b + flow.outline.bottom_64 + guard,
    };
}

/// Generate the actual glyph line/pen map and both whole-run raster
/// bounds, but do not mutate any public frame, DOM, hit map or CSS tree.
fn roundOutward(b: ink.Rect) ink.Rect {
    return .{
        .left = @divFloor(b.left, unit) * unit,
        .top = @divFloor(b.top, unit) * unit,
        .right = -@divFloor(-b.right, unit) * unit,
        .bottom = -@divFloor(-b.bottom, unit) * unit,
    };
}

pub fn emit(flow: *const Flow, final: Placement) !Emission {
    if (!same(flow.owner, final.owner) or flow.image_width_64 != final.image_width_64 or
        flow.image_height_64 != final.image_height_64 or final.integer_x_64 % unit != 0 or final.integer_y_64 % unit != 0)
        return alt_error;
    const pen = std.math.add(u32, final.precise_x_64, flow.pen_inline_64) catch return alt_error;
    const extent = std.math.add(u32, flow.advance_64, pen % unit) catch return alt_error;
    const vertical: layout.VerticalGeometry = .{ .y_64 = final.precise_y_64, .height_64 = flow.line_height_64 };
    return .{
        .owner = flow.owner,
        .line = .{
            .node_id = flow.owner.source,
            .byte_start = 0,
            .byte_end = flow.text.len,
            .rect = vertical.toRect(pen / unit, layout.ceilPx(extent)),
            .font = .{ .face_id = flow.face_id, .font_px = flow.requested_font_px, .x_64 = pen, .advance_64 = flow.advance_64, .baseline_64 = @as(i64, final.precise_y_64) + flow.baseline_64, .top_64 = final.precise_y_64, .line_height_64 = flow.line_height_64 },
        },
        .face_id = flow.face_id,
        .color = flow.color,
        .text = flow.text,
        .positions = flow.positions,
        .text_ink = .{
            .precise = outlineBounds(flow, final.precise_x_64, final.precise_y_64),
            .integer_pixel = roundOutward(outlineBounds(flow, final.integer_x_64, final.integer_y_64)),
        },
        .indicator_ink = if (flow.indicator) |m| .{
            .precise = try shifted(m.precise, final.precise_x_64, final.precise_y_64),
            .integer_pixel = try shifted(m.integer_pixel, final.integer_x_64, final.integer_y_64),
        } else null,
    };
}

test "same IMG layout can require visible genuine ALT paint; outer box never proves ink is clear" {
    const owner: ink.Owner = .{ .source = 18, .generation = 2 };
    const positions = [_]font.PositionedAsciiGlyph{
        .{ .layout_advance_64 = 8 * 64, .draw_pen_65536 = 0 },
        .{ .layout_advance_64 = 9 * 64, .draw_pen_65536 = 8 * 65536 },
    };
    const f: Flow = .{
        .owner = owner,
        .text = "Ag",
        .requested_font_px = 16,
        .face_id = 7,
        .color = .{ .r = 0, .g = 0, .b = 0, .a = 255 },
        .positions = &positions,
        .outline = .{ .left_64 = 0, .top_64 = -12 * 64, .right_64 = 17 * 64, .bottom_64 = 4 * 64 },
        .raster_margin_64 = 64,
        .pen_inline_64 = 16 * 64,
        .baseline_64 = 12 * 64,
        .line_height_64 = 24 * 64,
        .advance_64 = 17 * 64,
        .image_width_64 = 320 * 64,
        .holder_width_64 = 634 * 64,
        .image_height_64 = 160 * 64,
        .indicator = null,
    };
    const at = Placement{ .owner = owner, .precise_x_64 = 0, .precise_y_64 = 800 * 64, .integer_x_64 = 0, .integer_y_64 = 800 * 64, .image_width_64 = 320 * 64, .image_height_64 = 160 * 64 };
    const a = try emit(&f, at);
    const aperture = ink.Rect{ .left = 0, .top = 0, .right = 1280 * 64, .bottom = 800 * 64 };
    try std.testing.expectEqualStrings("Ag", a.text);
    try std.testing.expectEqual(ink.Decision.paint_required, try a.decision(owner, aperture));
    var below = at;
    below.precise_y_64 += 64;
    below.integer_y_64 += 64;
    try std.testing.expectEqual(ink.Decision.outside_aperture, try (try emit(&f, below)).decision(owner, aperture));
    below.owner.generation += 1;
    try std.testing.expectError(alt_error, emit(&f, below));
}

test "zero authored leading is not a valid sole-line envelope" {
    const cs: css.Computed = .{ .font_px = 96, .style = .{ .line_height = .{ .px = 0 } } };
    try std.testing.expectError(alt_error, lineHeight(&cs, 96 * 64));
}

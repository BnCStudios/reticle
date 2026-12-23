//! Prepare an ordered-Grid's real IMG fallback paint and used contribution.
//! Caller proves the already supported ordered holder/effects and exact
//! source capture. Only the same-draft fixed native clip/ink path consumes
//! this material; visible stock-icon equality is not claimed.
const std = @import("std");
const css = @import("cascade");
const layout = @import("layout");
const font = @import("browser_font_contract");
const capture = @import("offline_image_capture.zig");
const source_scope = @import("ordered_terminal_picture_scope.zig");
const label = @import("ordered_picture_alt_label.zig");
pub const Marker = @import("native_missing_image_mark.zig");
const ink = layout.ImageFallbackInk;
const unit = layout.subpixels_per_px;
const fault = error.UnprovedOrderedNativeAltOwner;

pub const Prepared = struct {
    /// Source identity and verified terminal response are kept through the
    /// actual width assignment and paint transaction.
    source: *const source_scope.Evidence,
    draft: DraftIdentity,
    initial: label.Flow,

    fit: layout.ImageFallbackGeometry.AltBlockFit,

    /// The existing ordered Grid member uses this after the real track
    /// assignment, not an early viewport or captured reference width.
    pub fn orderedFit(p: *const Prepared) layout.OrderedGridPicture {
        const d = p.fit.hints.axes;
        return .{ .width = d.inline_px, .height = d.block_px, .max_inline = d.inline_px, .basis = .settled_author_alternate, .settled_alternate = &p.fit };
    }
};

/// Live draft addresses are just synchronous ownership tokens, not a
/// permission or serialized identity. Every proof and borrowed byte dies
/// with the ordinary render arena. Capture and document are rechecked too.
pub const DraftIdentity = struct {
    frame_id: usize,
    document_sha256: [64]u8,
    capture: *const capture.Capture,
    capture_sha256: [32]u8,
    width: u32,
    height: u32,

    fn matches(a: DraftIdentity, b: DraftIdentity) bool {
        return a.frame_id != 0 and a.frame_id == b.frame_id and a.capture == b.capture and
            a.width != 0 and a.height != 0 and a.width == b.width and a.height == b.height and
            !std.mem.allEqual(u8, &a.document_sha256, '0') and
            std.mem.eql(u8, &a.document_sha256, &b.document_sha256) and
            std.mem.eql(u8, &a.capture_sha256, &b.capture_sha256) and
            std.mem.eql(u8, &a.capture_sha256, &a.capture.expected);
    }
};

/// Shape once on the same authenticated face. This prepares the line
/// program; actual Grid assigned width is later solved by layout itself.
pub fn prepare(
    arena: std.mem.Allocator,
    draft: DraftIdentity,
    source: *const source_scope.Evidence,
    computed: *const css.Computed,
    provider: font.TextMetricsProvider,
    incoming: label.Profile,
) !Prepared {
    if (!draft.matches(draft) or incoming.owner.generation != @as(u64, @intCast(draft.frame_id)) or
        !source.responseStillExact(draft.capture)) return fault;
    var p = incoming;
    p.indicator = .{ .drawn = .{
        .owner = p.owner,
        .inline_advance_64 = Marker.size_64,
        .block_contribution_64 = Marker.size_64,
        .local_ink = Marker.localInk(),
    } };
    const shape = try label.measure(arena, source, computed, provider, source.hints.axes.inline_px * unit, p);
    const required = std.math.add(u32, shape.pen_inline_64, shape.advance_64) catch return fault;
    return .{
        .source = source,
        .draft = draft,
        .initial = shape,
        .fit = .{
            .hints = source.hints,
            .minimum_inline_64 = required,
            .minimum_block_64 = @max(shape.line_height_64, Marker.size_64),
            .preferred_ratio_applies = p.auto_block == .preferred_ratio_with_content_minimum,
        },
    };
}

pub const Final = struct {
    expected_source: u32,
    holder: layout.Box,
    viewport_width: u32,
    viewport_height: u32,
    image: layout.Box,
    rectangle: ink.Bounds,
    label: label.Emission,
    disposition: ink.Decision,
};

fn remainder(b: ink.Rect) bool {
    return b.left < b.right and b.top < b.bottom;
}
fn encloses(a: ink.Rect, b: ink.Rect) bool {
    return remainder(a) and remainder(b) and a.left <= b.left and a.top <= b.top and a.right >= b.right and a.bottom >= b.bottom;
}
fn rect(x: u32, y: u32, w: u32, h: u32) ink.Rect {
    return .{ .left = x, .top = y, .right = @as(i64, x) + w, .bottom = @as(i64, y) + h };
}
fn boundsFit(a: ink.Bounds, b: ink.Bounds) bool {
    return encloses(a.precise, b.precise) and encloses(a.integer_pixel, b.integer_pixel);
}

/// The ordered holder's settled position is supplied by native layout;
/// no Chromium rectangle can be used as layout input. Prove both precise
/// and integral ink fit within the real edge-free IMG. We do not add a CSS
/// clip. Unknown pixels crossing the host or viewport still hold.
pub fn finish(prep: *const Prepared, draft: DraftIdentity, holder: layout.Box, opt: layout.Options) !Final {
    if (!prep.draft.matches(draft) or opt.width != draft.width or opt.height != draft.height or
        !prep.source.responseStillExact(draft.capture) or opt.scroll_y != 0 or holder.actionable or
        holder.continuations != null or holder.line_count != 0 or holder.visible_text_overflow or
        holder.id != @as(u32, prep.source.subjects.holder) + 1)
        return fault;
    const h = holder.horizontal orelse layout.HorizontalGeometry{
        .x_px64 = holder.rect.x * unit,
        .width_px64 = holder.rect.width * unit,
        .content_px64 = holder.rect.width * unit,
    };
    const v = holder.precise orelse layout.VerticalGeometry.fromRect(holder.rect);
    if (h.width_px64 != h.content_px64) return fault;
    const placed = try prep.fit.resolve(h.content_px64);
    if (placed.holder_block_64 != v.height_64) return fault;
    var shaped = prep.initial;
    shaped.image_width_64 = placed.image_inline_64;
    shaped.holder_width_64 = placed.holder_inline_64;
    shaped.image_height_64 = placed.image_block_64;
    const actual_img = layout.HorizontalGeometry{
        .x_px64 = h.x_px64,
        .width_px64 = placed.image_inline_64,
        .content_px64 = placed.image_inline_64,
    };
    const image_v: layout.VerticalGeometry = .{ .y_64 = v.y_64, .height_64 = placed.image_block_64 };
    const projected = actual_img.project(image_v);
    const emission = try label.emit(&shaped, .{
        .owner = shaped.owner,
        .precise_x_64 = actual_img.x_px64,
        .precise_y_64 = image_v.y_64,
        .integer_x_64 = projected.x * unit,
        .integer_y_64 = projected.y * unit,
        .image_width_64 = shaped.image_width_64,
        .image_height_64 = shaped.image_height_64,
    });
    const img: ink.Bounds = .{
        .precise = rect(actual_img.x_px64, image_v.y_64, actual_img.width_px64, image_v.height_64),
        .integer_pixel = rect(projected.x * unit, projected.y * unit, projected.width * unit, projected.height * unit),
    };
    const ua = emission.indicator_ink orelse return fault;
    if (!boundsFit(img, ua) or !boundsFit(img, emission.text_ink)) return fault;
    const viewport = rect(0, 0, opt.width * unit, opt.height * unit);
    const fitted = try emission.decision(shaped.owner, viewport);
    if (fitted == .paint_required and (!encloses(viewport, ua.precise) or !encloses(viewport, ua.integer_pixel) or
        !encloses(viewport, emission.text_ink.precise) or !encloses(viewport, emission.text_ink.integer_pixel)))
        return fault; // No partial icon/label or new clip policy.
    return .{
        .expected_source = shaped.owner.source,
        .holder = holder,
        .viewport_width = opt.width,
        .viewport_height = opt.height,
        .image = .{
            .id = shaped.owner.source,
            .rect = projected,
            .visible = if (fitted == .paint_required) if (layout.clipVertical(projected, image_v.optional(), opt.height, 0)) |clipped| clipped.rect else null else null,
            .horizontal = actual_img,
            .precise = image_v.optional(),
            .visible_precise = if (fitted == .paint_required) if (layout.clipVertical(projected, image_v.optional(), opt.height, 0)) |clipped| clipped.precise else null else null,
            .line_count = 0,
            .first_line = 0,
            .actionable = false,
        },
        .rectangle = img,
        .label = emission,
        .disposition = fitted,
    };
}

test "clip-fit needs both paint planes, independently of rectangle geometry" {
    const clip: ink.Bounds = .{ .precise = rect(0, 64, 1024, 1024), .integer_pixel = rect(0, 64, 1024, 1024) };
    const escaping_ink: ink.Bounds = .{ .precise = rect(0, 64, 1024, 1024), .integer_pixel = rect(0, 63, 1024, 1024) };
    try std.testing.expect(!boundsFit(clip, escaping_ink));
    try std.testing.expect(boundsFit(clip, clip));
}

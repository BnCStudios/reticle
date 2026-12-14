//! Production intake adapter proposal for one proved neutral, ordered,
//! physical block picture. Selects only among already attested inputs.
//! It owns no acquisition, app action, paint clipping, or font synthesis.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const layout = @import("layout");
const capture = @import("offline_image_capture.zig");
const picture = @import("picture_source.zig");
const media = @import("media.zig");
const effects = @import("pending_background_capture.zig");

pub const Error = picture.Error || layout.ImageFallbackGeometry.Error || error{
    UnprovedOrderedTerminalPictureSource,
    UnprovedOrderedTerminalPictureAsset,
    UnprovedOrderedTerminalPictureFormatting,
};

pub const Alternate = union(enum) {
    absent,
    explicit_empty,
    literal_text: []const u8,
};

/// These are the resolved actual PICTURE and IMG subjects, not the
/// inherited planning records of descendants elided by a wrapper owner.
pub const Styles = struct {
    picture: *const cascade.Style,
    image: *const cascade.Style,
    css_authored_image_width: bool,
};

/// Zero-based exact native DOM identities supplied by the ordered holder.
pub const Subjects = struct {
    tile: u16,
    holder: u16,
    picture: u16,
    image: u16,
};

pub const Evidence = struct {
    subjects: Subjects,
    selected_source: ?u16,
    selected: picture.Result,
    response: capture.ResponsiveUnavailable.Response,
    alternate: Alternate,
    hints: layout.ImageFallbackGeometry.Hints,
    own_overflow: OverflowProof,

    /// An authored dimension box is not intrinsic decoded content. For
    /// nonempty ALT the ordinary content formatter must decide the size
    /// and build its own ink plan; normal terminal proof cannot invent it.
    pub fn measure(self: Evidence, holder_inline_64: u32) Error!layout.ImageFallbackGeometry.UsedImageAndHolder {
        const formatting: layout.ImageFallbackGeometry.Formatting = switch (self.alternate) {
            .literal_text => .ordinary_alternate_text_flow,
            .absent, .explicit_empty => .proven_dimension_preserving_box,
        };
        return self.hints.resolve(formatting, holder_inline_64);
    }

    pub fn responseStillExact(self: Evidence, images: *const capture.Capture) bool {
        const actual = images.selectedResponsiveUnavailable(self.selected.candidate.route) orelse return false;
        return actual.eql(self.response);
    }
};

fn direct(doc: dom.Document, child: u16, parent: u16, tag: []const u8) bool {
    return parent < child and child < doc.nodes.len and doc.nodes[child].kind == .element and
        doc.nodes[child].parent == parent and dom.eq(doc.nodes[child].value, tag);
}

fn descendantsMatch(doc: dom.Document, subjects: Subjects, source_ids: []const u16) bool {
    var i: usize = @as(usize, subjects.holder) + 1;
    while (i < doc.nodes.len) : (i += 1) {
        const entry = doc.nodes[i];
        var within = false;
        var ancestor = entry.parent;
        while (ancestor) |up| : (ancestor = doc.nodes[up].parent) {
            if (up <= subjects.holder) {
                within = up == subjects.holder;
                break;
            }
        }
        if (!within) break;
        if (entry.kind == .text) {
            if ((entry.parent != subjects.holder and entry.parent != subjects.picture) or dom.trim(entry.value).len != 0)
                return false;
        } else if (i != subjects.picture and i != subjects.image) {
            if (std.mem.indexOfScalar(u16, source_ids, @intCast(i)) == null) return false;
        }
    }
    return true;
}

pub const OverflowProof = enum { unspecified_own_overflow, explicit_clip_both };

/// Only author-overflow-neutral or a physical clip on both axes may enter.
/// This does not infer a UA clip margin or install a new clip. All fallback
/// ink must later fit inside both projections of the edge-free IMG box.
pub fn overflowProof(s: *const cascade.Style) Error!OverflowProof {
    if (s.overflow_clip_margin != null) return error.UnprovedOrderedTerminalPictureFormatting;
    if (s.overflow_x == null and s.overflow_y == null) return .unspecified_own_overflow;
    if (s.overflow_x == .clip and s.overflow_y == .clip) return .explicit_clip_both;
    return error.UnprovedOrderedTerminalPictureFormatting;
}

fn neutralEffects(s: *const cascade.Style) bool {
    return effects.safeChainStyle(s.*) and s.scale == null and s.neutral_filter == null and
        (s.visibility orelse .visible) == .visible and (s.pointer_events orelse .auto) == .auto;
}

fn alternate(attrs: []const cascade.Attribute) Error!Alternate {
    var seen: Alternate = .absent;
    for (attrs) |a| {
        if (dom.eq(a.name, "title")) return error.UnprovedOrderedTerminalPictureFormatting;
        if (!dom.eq(a.name, "alt")) continue;
        if (seen != .absent) return error.UnprovedOrderedTerminalPictureSource;
        seen = if (a.value.len == 0) .explicit_empty else .{ .literal_text = a.value };
    }
    return seen;
}

fn dimensions(u: picture.Dimensions) layout.ImageFallbackGeometry.Dimensions {
    return .{ .inline_px = u.width, .block_px = u.height };
}

/// Only the current ordered holder's already checked shape, regular
/// tracked CSS, and existing capture may enter. No default entry point
/// calls this unqualified source adapter.
pub fn prove(
    doc: dom.Document,
    subjects: Subjects,
    styles: Styles,
    source_ids: []const u16,
    sources: []const picture.Source,
    img: picture.Source,
    img_attrs: []const cascade.Attribute,
    viewport: u32,
    color: media.ColorPreference,
    images: *const capture.Capture,
) Error!Evidence {
    if (!direct(doc, subjects.holder, subjects.tile, "div") or
        !direct(doc, subjects.picture, subjects.holder, "picture") or
        !direct(doc, subjects.image, subjects.picture, "img") or
        source_ids.len == 0 or source_ids.len != sources.len or source_ids.len > 8)
        return error.UnprovedOrderedTerminalPictureSource;
    var previous = subjects.picture;
    for (source_ids) |source| {
        if (source <= previous or source >= subjects.image or !direct(doc, source, subjects.picture, "source"))
            return error.UnprovedOrderedTerminalPictureSource;
        previous = source;
    }
    if (!descendantsMatch(doc, subjects, source_ids)) return error.UnprovedOrderedTerminalPictureSource;
    // Full normal unbordered/single-child and owner/media-neutral checks
    // are also required upstream. Definite width, inline, authored ratio,
    // or a real style effect cannot be widened by this algebra.
    const image_style = styles.image;
    const own_overflow = try overflowProof(image_style);
    var effect_subject = image_style.*;
    // Only clip/clip has passed above. Its equivalence is proved on
    // complete native ink after placement, never inferred from the style.
    effect_subject.overflow_x = null;
    effect_subject.overflow_y = null;
    if (styles.css_authored_image_width or image_style.display != .block or
        (styles.picture.display != null and styles.picture.display != .inline_box) or
        image_style.width != null or image_style.height == null or image_style.height.? != .auto or
        image_style.max_width == null or image_style.max_width.? != .percent or image_style.max_width.?.percent != 100 or
        image_style.min_width != null or image_style.min_height != null or image_style.max_height != null or
        image_style.aspect_ratio != null or !neutralEffects(styles.picture) or !neutralEffects(&effect_subject) or
        (image_style.object_fit orelse .fill) != .fill)
        return error.UnprovedOrderedTerminalPictureFormatting;
    const selection = try picture.selectWithColor(sources, img, images.origin, viewport, color);
    const response = images.selectedResponsiveUnavailable(selection.candidate.route) orelse
        return error.UnprovedOrderedTerminalPictureAsset;
    const choice: layout.ImageFallbackGeometry.Selection = if (selection.source) |at|
        .{ .source = if (sources[at].dimensions) |a| .{ .both = dimensions(a) } else .neither }
    else
        .img;
    const hints = try layout.ImageFallbackGeometry.dimensionHints(choice, dimensions(img.dimensions orelse
        return error.UnprovedOrderedTerminalPictureFormatting));
    if (!std.meta.eql(hints.axes, dimensions(selection.hint)))
        return error.UnprovedOrderedTerminalPictureFormatting;
    return .{
        .subjects = subjects,
        .selected_source = if (selection.source) |at| source_ids[at] else null,
        .selected = selection,
        .response = response,
        .alternate = try alternate(img_attrs),
        .hints = hints,
        .own_overflow = own_overflow,
    };
}

test "absence and empty remain distinct, and nonempty does not become a blank dimension box" {
    const absent = try alternate(&.{});
    const empty = try alternate(&.{.{ .name = "alt", .value = "" }});
    const text = try alternate(&.{.{ .name = "alt", .value = "Fallback label" }});
    try std.testing.expect(absent == .absent and empty == .explicit_empty and text == .literal_text);
    try std.testing.expectError(error.UnprovedOrderedTerminalPictureFormatting, alternate(&.{.{ .name = "title", .value = "Other fallback" }}));
    try std.testing.expectError(error.UnprovedOrderedTerminalPictureSource, alternate(&.{
        .{ .name = "alt", .value = "" }, .{ .name = "ALT", .value = "Duplicate" },
    }));
}

test "closed single picture topology never consumes an unrelated child" {
    const doc = try dom.parse(std.testing.allocator, "<div><div> <picture><source><img></picture></div></div>", .{});
    defer doc.deinit(std.testing.allocator);
    try std.testing.expect(descendantsMatch(doc, .{ .tile = 0, .holder = 1, .picture = 3, .image = 5 }, &.{4}));
    const extra = try dom.parse(std.testing.allocator, "<div><div> <picture><source><img></picture><span>x</span></div></div>", .{});
    defer extra.deinit(std.testing.allocator);
    try std.testing.expect(!descendantsMatch(extra, .{ .tile = 0, .holder = 1, .picture = 3, .image = 5 }, &.{4}));
}

test "only unconfigured physical overflow or exact clip-clip enters terminal IMG ink proof" {
    try std.testing.expectEqual(OverflowProof.unspecified_own_overflow, try overflowProof(&.{}));
    try std.testing.expectEqual(OverflowProof.explicit_clip_both, try overflowProof(&.{ .overflow_x = .clip, .overflow_y = .clip }));
    try std.testing.expectError(error.UnprovedOrderedTerminalPictureFormatting, overflowProof(&.{ .overflow_x = .clip, .overflow_y = .visible }));
    try std.testing.expectError(error.UnprovedOrderedTerminalPictureFormatting, overflowProof(&.{ .overflow_x = .hidden, .overflow_y = .hidden }));
    try std.testing.expectError(error.UnprovedOrderedTerminalPictureFormatting, overflowProof(&.{ .overflow_x = .clip,
        .overflow_y = .clip, .overflow_clip_margin = .{ .box = .content_box, .pixels = 2 } }));
}

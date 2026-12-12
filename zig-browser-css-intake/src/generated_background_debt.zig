//! Source-bound placement for an unresolved background of an empty
//! ordinary ::before/::after. This is geometry, not an asset outcome.
//! The separate image planner owns the complete generated census and must
//! obtain containing padding edges from final native layout, never an oracle.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const witness = @import("background_placement_witness.zig");

pub const Slot = enum { before, after };

pub const Owner = struct {
    source: u16,
    /// Final native padding edges, after positioning, in signed screen 1/64 px.
    padding: witness.Rect64,
    style: cascade.Style,
    /// Retained native proof: the principal owner, not a grid-line,
    /// transformed, fragmented or synthesized box, is the containing block.
    principal_padding_containing_block: bool,
};

pub const Result = struct {
    source: u16,
    slot: Slot,
    path: []const u8,
    clipped_border: witness.Rect64,
};

const Hold = error{UnprovedGeneratedBackgroundPlacement};

pub const Geometry = struct {
    width_px: u32,
    inline_edge: union(enum) { left: i32, right: i32 },
};

pub const Declaration = struct {
    path: []const u8,
    geometry: Geometry,
};

fn neutralChain(s: cascade.Style) bool {
    return s.transform == null and s.translate == null and s.scale == null and
        (s.filter orelse .none) == .none and (s.backdrop_filter orelse .none) == .none and
        s.neutral_filter == null and s.clip == null and s.clip_path == null and
        (s.overflow_x orelse .visible) == .visible and (s.overflow_y orelse .visible) == .visible and
        (s.isolation orelse .auto) == .auto and (s.mix_blend_mode orelse .normal) == .normal and
        (s.opacity orelse 1.0) == 1.0 and (s.visibility orelse .visible) == .visible and
        !s.hasColumns() and s.contain == null and s.content_visibility == null and s.animation_effect == null;
}

fn zero(value: ?cascade.Offset) bool {
    const offset = value orelse return false;
    return offset == .px and offset.px == 0;
}

fn amount(value: ?cascade.Offset) Hold!?i32 {
    const offset = value orelse return null;
    return switch (offset) {
        .auto => null,
        .px => |n| if (n >= 0) n else error.UnprovedGeneratedBackgroundPlacement,
        else => error.UnprovedGeneratedBackgroundPlacement,
    };
}

pub fn permitsAncestor(s: cascade.Style) bool {
    const position = s.position orelse .static;
    return (position == .static or position == .relative) and neutralChain(s);
}

/// Only source-owned, paint-confined physical shape. It is independent
/// of whether the separate broker resolved the background image bytes.
pub fn physicalGeometry(style: *const cascade.Style) Hold!Geometry {
    const s = style.*;
    if (!neutralChain(s)) return error.UnprovedGeneratedBackgroundPlacement;
    if (s.position != .absolute or s.display != .block or (s.content orelse .suppressed) != .empty or
        !zero(s.top) or !zero(s.bottom) or
        (s.height orelse .auto) != .auto or s.min_width != null or s.max_width != null or
        s.min_height != null or s.max_height != null or s.aspect_ratio != null or
        s.grid_column_start != null or s.grid_column_end != null or s.grid_row_start != null or s.grid_row_end != null or
        s.inset_inline_start != null or s.inset_inline_end != null or s.inset_block_start != null or s.inset_block_end != null or
        s.padding_inline_start != null or s.padding_inline_end != null or s.padding_block_start != null or s.padding_block_end != null or
        s.margin_inline_start != null or s.margin_inline_end != null or s.margin_block_start != null or s.margin_block_end != null or
        s.float != null or s.clear != null or s.z_index != null or s.box_shadow != null or s.outline_style != null or
        (s.border_width orelse 0) != 0 or s.borders != null or s.border_image_source != null or s.hasCornerPaint() or
        (s.background_clip orelse .border_box) != .border_box or (s.background_attachment orelse .scroll) != .scroll)
        return error.UnprovedGeneratedBackgroundPlacement;
    for ([_]?cascade.PaddingLength{ s.padding_top, s.padding_right, s.padding_bottom, s.padding_left }) |v| {
        if (v) |n| if (n != .px or n.px != 0) return error.UnprovedGeneratedBackgroundPlacement;
    }
    for ([_]?cascade.MarginLength{ s.margin_top, s.margin_right, s.margin_bottom, s.margin_left }) |v| {
        if (!cascade.MarginLength.isZero(v)) return error.UnprovedGeneratedBackgroundPlacement;
    }
    const w = s.width orelse return error.UnprovedGeneratedBackgroundPlacement;
    if (w != .px or w.px == 0 or w.px > 1024) return error.UnprovedGeneratedBackgroundPlacement;
    const left = try amount(s.left);
    const right = try amount(s.right);
    if ((left == null) == (right == null)) return error.UnprovedGeneratedBackgroundPlacement;
    if (s.align_self != null or s.justify_self != null) return error.UnprovedGeneratedBackgroundPlacement;
    return .{ .width_px = w.px, .inline_edge = if (left) |n| .{ .left = n } else .{ .right = right.? } };
}

/// Check while the cascade's temporary generated style storage is alive.
/// Retain only scalars and a path copied by the shared capture census.
pub fn declaration(style: *const cascade.Style) Hold!Declaration {
    const s = style.*;
    const bg = s.background_image orelse return error.UnprovedGeneratedBackgroundPlacement;
    const path = bg.external_root orelse return error.UnprovedGeneratedBackgroundPlacement;
    if (!cascade.StaticBackground.rootResourcePath(path) or bg.layered != null or bg.horizontal != .untyped or bg.conic != null or
        bg.repeating_diagonal_315 != null or bg.unavailable != null or bg.hosted_svg != null or bg.hosted_png != null or bg.hosted_rgb8_png != null)
        return error.UnprovedGeneratedBackgroundPlacement;
    return .{ .path = path, .geometry = try physicalGeometry(style) };
}

/// This is a single consumer bound, not a certificate for all uses of the URL.
pub fn placeDeclared(owner: *const Owner, slot: Slot, desc: Declaration) Hold!Result {
    if (!owner.principal_padding_containing_block or owner.style.position != .relative or
        !neutralChain(owner.style) or !cascade.StaticBackground.rootResourcePath(desc.path))
        return error.UnprovedGeneratedBackgroundPlacement;
    const pad = owner.padding;
    if (pad.left >= pad.right or pad.top >= pad.bottom or desc.geometry.width_px == 0 or
        desc.geometry.width_px > 1024) return error.UnprovedGeneratedBackgroundPlacement;
    const width: i64 = @as(i64, desc.geometry.width_px) * 64;
    const x: i64 = switch (desc.geometry.inline_edge) {
        .left => |n| @as(i64, pad.left) + @as(i64, n) * 64,
        .right => |n| @as(i64, pad.right) - @as(i64, n) * 64 - width,
    };
    if (x < pad.left or x + width > pad.right) return error.UnprovedGeneratedBackgroundPlacement;
    return .{ .source = owner.source, .slot = slot, .path = desc.path, .clipped_border = .{
        .left = @intCast(x),
        .top = pad.top,
        .right = @intCast(x + width),
        .bottom = pad.bottom,
    } };
}

fn place(owner: *const Owner, ancestors: []const cascade.Style, slot: Slot, style: *const cascade.Style) Hold!Result {
    if (ancestors.len > 32) return error.UnprovedGeneratedBackgroundPlacement;
    for (ancestors) |s| if (!permitsAncestor(s)) return error.UnprovedGeneratedBackgroundPlacement;
    return placeDeclared(owner, slot, try declaration(style));
}

/// Same padding-box construction as the ordinary native positioned owner,
/// with a conservative explicit option for the final subpixel geometry.
pub fn nativePadding(box: layout.Box, border: layout.Insets, precise: bool) Hold!witness.Rect64 {
    const x: i64 = if (precise and box.horizontal != null) box.horizontal.?.x_px64 else @as(i64, box.rect.x) * 64;
    const y: i64 = if (precise and box.precise != null) box.precise.?.y_64 else @as(i64, box.rect.y) * 64;
    const w: i64 = if (precise and box.horizontal != null) box.horizontal.?.width_px64 else @as(i64, box.rect.width) * 64;
    const h: i64 = if (precise and box.precise != null) box.precise.?.height_64 else @as(i64, box.rect.height) * 64;
    const left = x + @as(i64, border.left) * 64;
    const top = y + @as(i64, border.top) * 64;
    const right = x + w - @as(i64, border.right) * 64;
    const bottom = y + h - @as(i64, border.bottom) * 64;
    if (left >= right or top >= bottom) return error.UnprovedGeneratedBackgroundPlacement;
    return .{
        .left = std.math.cast(i32, left) orelse return error.UnprovedGeneratedBackgroundPlacement,
        .top = std.math.cast(i32, top) orelse return error.UnprovedGeneratedBackgroundPlacement,
        .right = std.math.cast(i32, right) orelse return error.UnprovedGeneratedBackgroundPlacement,
        .bottom = std.math.cast(i32, bottom) orelse return error.UnprovedGeneratedBackgroundPlacement,
    };
}

pub fn coverBoth(a: Result, b: Result) Hold!Result {
    if (a.source != b.source or a.slot != b.slot or !std.mem.eql(u8, a.path, b.path))
        return error.UnprovedGeneratedBackgroundPlacement;
    return .{ .source = a.source, .slot = a.slot, .path = a.path, .clipped_border = .{
        .left = @min(a.clipped_border.left, b.clipped_border.left),
        .top = @min(a.clipped_border.top, b.clipped_border.top),
        .right = @max(a.clipped_border.right, b.clipped_border.right),
        .bottom = @max(a.clipped_border.bottom, b.clipped_border.bottom),
    } };
}

const owner_fixture: Owner = .{
    .source = 42,
    .padding = .{ .left = 0, .top = 900 * 64 + 13, .right = 1200 * 64, .bottom = 959 * 64 + 13 },
    .style = .{ .position = .relative },
    .principal_padding_containing_block = true,
};
const icon: cascade.Style = .{
    .position = .absolute,
    .content = .empty,
    .display = .block,
    .left = .{ .px = 21 },
    .top = .{ .px = 0 },
    .bottom = .{ .px = 0 },
    .width = .{ .px = 28 },
    .background_image = .{ .raw = "url(\"/art/positive.svg\")", .external_root = "/art/positive.svg" },
};

test "unresolved empty generated icon derives from already positioned signed padding" {
    const first = try place(&owner_fixture, &.{}, .before, &icon);
    try std.testing.expectEqual(Slot.before, first.slot);
    try std.testing.expectEqual(owner_fixture.source, first.source);
    try std.testing.expectEqualStrings("/art/positive.svg", first.path);
    try std.testing.expectEqual(witness.Rect64{ .left = 21 * 64, .top = owner_fixture.padding.top, .right = 49 * 64, .bottom = owner_fixture.padding.bottom }, first.clipped_border);
    var other = icon;
    other.left = .auto;
    other.right = .{ .px = 19 };
    const second = try place(&owner_fixture, &.{}, .after, &other);
    try std.testing.expectEqual(@as(i32, (1200 - 19 - 28) * 64), second.clipped_border.left);
}

test "unknown containing block, effects, content and physical edge ambiguity cannot authorize paint exclusion" {
    var unowned = owner_fixture;
    unowned.principal_padding_containing_block = false;
    try std.testing.expectError(error.UnprovedGeneratedBackgroundPlacement, place(&unowned, &.{}, .before, &icon));
    try std.testing.expectError(error.UnprovedGeneratedBackgroundPlacement, place(&owner_fixture, &.{.{ .position = .fixed }}, .before, &icon));
    var s = icon;
    s.content = .suppressed;
    try std.testing.expectError(error.UnprovedGeneratedBackgroundPlacement, place(&owner_fixture, &.{}, .before, &s));
    s = icon;
    s.right = .{ .px = 20 };
    try std.testing.expectError(error.UnprovedGeneratedBackgroundPlacement, place(&owner_fixture, &.{}, .before, &s));
    s = icon;
    s.background_attachment = .fixed;
    try std.testing.expectError(error.UnprovedGeneratedBackgroundPlacement, place(&owner_fixture, &.{}, .before, &s));
}

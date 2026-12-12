//! CSS author scrollbar appearance, actual affordance and reserved geometry
//! are separate results. A hidden UI doesn't necessarily make stable zero.
const std = @import("std");
const cssom = @import("cssom_values.zig");
const colors = @import("color_cssom.zig");
const white = " \t\n\r\x0c";
pub const Error = error{ UnsupportedValue, UnprovedPlatform, UnprovedOwnerGeometry };
pub const Width = enum { auto, thin, none };
pub const Gutter = enum { auto, stable, stable_both_edges };
pub const Overflow = enum { visible, clip, hidden, scroll, auto };
pub const Color = union(enum) { current, rgba: [4]f64 };
pub const Material = union(enum) { auto, colors: struct { thumb: Color, track: Color } };

pub fn width(raw: []const u8) Error!Width {
    inline for (std.enums.values(Width)) |k| if (std.ascii.eqlIgnoreCase(raw, @tagName(k))) return k;
    return error.UnsupportedValue;
}
pub fn gutter(raw: []const u8) Error!Gutter {
    var pieces = std.mem.tokenizeAny(u8, raw, white);
    const a = pieces.next() orelse return error.UnsupportedValue;
    const b = pieces.next() orelse {
        if (std.ascii.eqlIgnoreCase(a, "auto")) return .auto;
        if (std.ascii.eqlIgnoreCase(a, "stable")) return .stable;
        return error.UnsupportedValue;
    };
    if (pieces.next() != null) return error.UnsupportedValue;
    if ((std.ascii.eqlIgnoreCase(a, "stable") and std.ascii.eqlIgnoreCase(b, "both-edges")) or
        (std.ascii.eqlIgnoreCase(b, "stable") and std.ascii.eqlIgnoreCase(a, "both-edges")))
        return .stable_both_edges;
    return error.UnsupportedValue;
}
fn color(raw: []const u8, ctx: colors.Context) Error!Color {
    if (std.ascii.eqlIgnoreCase(raw, "currentcolor")) return .current;
    const sample = colors.paintSdrUnquantized(raw, ctx) orelse return error.UnsupportedValue;
    for (sample) |component| if (!std.math.isFinite(component) or component < 0 or component > 1)
        return error.UnsupportedValue;
    return .{ .rgba = sample };
}
pub fn material(raw: []const u8, ctx: colors.Context) Error!Material {
    const terms = cssom.scrollbarColorParts(raw) catch return error.UnsupportedValue;
    const pair = terms orelse return .auto;
    return .{ .colors = .{ .thumb = try color(pair[0], ctx), .track = try color(pair[1], ctx) } };
}

pub const Platform = union(enum) {
    overlay: struct { displayed: bool },
    classic: struct { displayed: bool, normal_px64: u16, thin_px64: u16 },
    unknown,
};
pub const StockHidden = Platform{ .classic = .{ .displayed = false, .normal_px64 = 15 * 64, .thin_px64 = 10 * 64 } };
pub const Side = enum { inline_edge, block_edge };
pub const Use = struct {
    near_px64: u16 = 0,
    far_px64: u16 = 0,
    paints_widget: bool = false,
    /// A width:none scrollbar remains scrollable by ordinary methods.
    programmatic_scroll: bool = false,
    direct_scroll: bool = false,
};

pub fn used(platform: Platform, scrollbar: Width, reserved: Gutter, overflow: Overflow, actual_overflow: bool, edge: Side) Error!Use {
    if (platform == .unknown) return error.UnprovedPlatform;
    const can_scroll = overflow == .hidden or overflow == .scroll or overflow == .auto;
    var v: Use = .{
        .programmatic_scroll = can_scroll and actual_overflow,
        .direct_scroll = (overflow == .scroll or overflow == .auto) and actual_overflow,
    };
    if (!can_scroll or scrollbar == .none) return v;
    const show = overflow == .scroll or (overflow == .auto and actual_overflow);
    switch (platform) {
        .unknown => unreachable,
        .overlay => |native| v.paints_widget = native.displayed and show,
        .classic => |native| {
            if (native.normal_px64 == 0 or native.thin_px64 == 0 or native.thin_px64 > native.normal_px64)
                return error.UnprovedPlatform;
            const pixels = if (scrollbar == .thin) native.thin_px64 else native.normal_px64;
            v.paints_widget = native.displayed and show;
            const stable = edge == .inline_edge and reserved != .auto;
            if (v.paints_widget or stable) v.far_px64 = pixels;
            if (stable and reserved == .stable_both_edges) v.near_px64 = pixels;
        },
    }
    return v;
}

/// Missing physical gutter support is a named hold in this stock viewport
/// publication scope. This is not authority to apply geometry globally.
pub fn requireStockZero(scrollbar: Width, reserved: Gutter, overflow: Overflow) Error!void {
    const v = try used(StockHidden, scrollbar, reserved, overflow, false, .inline_edge);
    if (v.near_px64 != 0 or v.far_px64 != 0 or v.paints_widget) return error.UnprovedOwnerGeometry;
}

test "stock hidden classic stable reserves subpixels; none still permits scrolling; overlay distinct" {
    const silent = try used(StockHidden, .auto, .auto, .auto, true, .inline_edge);
    try std.testing.expect(silent.direct_scroll and !silent.paints_widget);
    try std.testing.expectEqual(@as(u16, 0), silent.far_px64);
    const stable = try used(StockHidden, .thin, .stable_both_edges, .hidden, true, .inline_edge);
    try std.testing.expect(!stable.direct_scroll and stable.programmatic_scroll and !stable.paints_widget);
    try std.testing.expectEqual(@as(u16, 640), stable.far_px64);
    try std.testing.expectEqual(stable.far_px64, stable.near_px64);
    try std.testing.expectError(error.UnprovedOwnerGeometry, requireStockZero(.auto, .stable, .auto));
    try requireStockZero(.none, .stable_both_edges, .auto);
    try requireStockZero(.auto, .stable, .clip);
    const no_bar = try used(StockHidden, .none, .stable_both_edges, .auto, true, .inline_edge);
    try std.testing.expect(no_bar.direct_scroll and no_bar.programmatic_scroll);
    const classic: Platform = .{ .classic = .{ .displayed = true, .normal_px64 = 15 * 64, .thin_px64 = 10 * 64 } };
    const native = try used(classic, .thin, .auto, .auto, true, .inline_edge);
    try std.testing.expect(native.paints_widget);
    try std.testing.expectEqual(@as(u16, 640), native.far_px64);
    const overlay = try used(.{ .overlay = .{ .displayed = true } }, .thin, .stable_both_edges, .auto, true, .inline_edge);
    try std.testing.expect(overlay.paints_widget);
    try std.testing.expectEqual(@as(u16, 0), overlay.far_px64);
}
test "scrollbar material preserves thumb then track, transparent and currentcolor" {
    const p = try material("rgb(100 25 255 / .5) transparent", .{});
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), p.colors.thumb.rgba[3], 1e-8);
    try std.testing.expectEqual(@as(f64, 0), p.colors.track.rgba[3]);
    const contextual = try material("currentColor black", .{});
    try std.testing.expect(contextual.colors.thumb == .current);
    try std.testing.expectEqual(Gutter.stable_both_edges, try gutter("both-edges stable"));
    try std.testing.expectError(error.UnsupportedValue, gutter("both-edges"));
}

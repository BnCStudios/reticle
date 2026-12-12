//! Exact transform geometry for an already admitted, source-owned used box.
//! This layer does not grant a containing block, stack, layout route or
//! permission to move an action. The caller establishes those separately.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");

/// An enabled, identity-valued transform still establishes a transform
/// context. Do not use the eventual zero displacement to waive any gate.
pub fn establishesTransform(style: cascade.Style) bool {
    return (if (style.transform) |t| t.enabled else false) or (if (style.translate) |t| t.enabled else false);
}

pub fn compose(transform: ?cascade.Translate.Value, individual: ?cascade.Translate.Value) !cascade.Translate.Value {
    return cascade.Translate.Value.plus(transform orelse .{}, individual orelse .{});
}

pub const Projection = union(enum) {
    shift: [2]i64,
    exchange: layout.Rect,
};

/// Resolve using the actual border box, retaining the physical position and
/// fractional bounds. Nothing is written to the frame until bind succeeds.
pub fn bind(t: cascade.Translate.Value, style: cascade.Style, box: layout.Box, options: layout.Options) !Projection {
    const unit = layout.subpixels_per_px;
    if (t.exchange != null) {
        if (box.actionable or box.line_count != 0 or box.precise != null or options.scroll_y != 0 or
            style.translate != null or style.z_index != null or
            (style.filter != null and style.filter.? != .none) or
            (style.backdrop_filter != null and style.backdrop_filter.? != .none) or
            (style.mix_blend_mode orelse .normal) != .normal)
            return error.UnsupportedTranslationScope;
        const axis = cascade.AxisExchange.Transform.fromTyped(t) catch return error.UnsupportedTranslationPrecision;
        const used = axis.bind(style.transform_origin, .{
            .x = @as(i64, box.rect.x) * unit,
            .y = @as(i64, box.rect.y) * unit,
        }, @as(i64, box.rect.width) * unit, @as(i64, box.rect.height) * unit) catch return error.UnsupportedTranslationPrecision;
        if (@mod(used.min.x, unit) != 0 or @mod(used.min.y, unit) != 0 or
            @mod(used.max.x, unit) != 0 or @mod(used.max.y, unit) != 0 or
            used.min.x < 0 or used.min.y < 0 or used.max.x > @as(i64, options.width) * unit or
            used.max.y > @as(i64, options.height) * unit)
            return error.UnsupportedTranslationPrecision;
        return .{ .exchange = .{
            .x = @intCast(@divExact(used.min.x, unit)),
            .y = @intCast(@divExact(used.min.y, unit)),
            .width = @intCast(@divExact(used.max.x - used.min.x, unit)),
            .height = @intCast(@divExact(used.max.y - used.min.y, unit)),
        } };
    }
    const raw = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    const shift = t.boundaryShift(style.transform_origin, @floatFromInt(box.rect.width), @as(f64, @floatFromInt(raw.height_64)) / unit) catch return error.UnsupportedTranslationPrecision;
    return .{ .shift = shift };
}

const used_box: layout.Box = .{
    .id = 1,
    .rect = .{ .x = 30, .y = 40, .width = 20, .height = 30 },
    .visible = null,
    .first_line = 0,
    .line_count = 0,
    .actionable = false,
};
const viewport: layout.Options = .{ .width = 100, .height = 100 };

test "enabled identity differs from none without changing used displacement" {
    const off = try cascade.Translate.list("none");
    const identity = try cascade.Translate.list("translate(0px, 0px)");
    try std.testing.expect(!establishesTransform(.{ .transform = off }));
    try std.testing.expect(establishesTransform(.{ .transform = identity }));
    try std.testing.expectEqual([2]i64{ 0, 0 }, (try bind(try compose(identity, null), .{ .transform = identity }, used_box, viewport)).shift);
}

test "translation binds percentages to precise border extents and refuses nonintegral results" {
    const translate = try cascade.Translate.individual("50% 25%");
    const style: cascade.Style = .{ .translate = translate };
    var box = used_box;
    box.rect.height = 29;
    box.precise = .{ .y_64 = 40 * 64, .height_64 = 28 * 64 };
    try std.testing.expectEqual([2]i64{ 10, 7 }, (try bind(try compose(null, translate), style, box, viewport)).shift);
    box.precise.?.height_64 += 1;
    try std.testing.expectError(error.UnsupportedTranslationPrecision, bind(translate, style, box, viewport));
}

test "axis exchange keeps precision and effect admission separate" {
    const exchange: cascade.Translate.Value = .{ .enabled = true, .exchange = .positive_positive };
    const style: cascade.Style = .{ .transform = exchange };
    try std.testing.expectEqual(layout.Rect{ .x = 25, .y = 45, .width = 30, .height = 20 }, (try bind(exchange, style, used_box, viewport)).exchange);
    var box = used_box;
    box.actionable = true;
    try std.testing.expectError(error.UnsupportedTranslationScope, bind(exchange, style, box, viewport));
    box.actionable = false;
    box.rect.width += 1;
    try std.testing.expectError(error.UnsupportedTranslationPrecision, bind(exchange, style, box, viewport));
    var scroll = viewport;
    scroll.scroll_y = 1;
    try std.testing.expectError(error.UnsupportedTranslationScope, bind(exchange, style, used_box, scroll));
}

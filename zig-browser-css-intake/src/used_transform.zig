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
        if (t.exchange.? == .diagonal) return diagonalRect(t, style, box, options);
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

fn integralEdge(value: f64, cap: u32) !u32 {
    if (!std.math.isFinite(value) or value < 0 or value > @as(f64, @floatFromInt(cap)) or @trunc(value) != value)
        return error.UnsupportedTranslationPrecision;
    return @intFromFloat(value);
}

/// Validate the original source, not merely its flat plan. A descendant
/// positioned against a transformed containing block cannot be detached
/// and painted as a sibling. A native control is likewise not a CSS block.
pub fn requireDiagonalLeaf(doc: anytype, index: usize, style: *const cascade.Style) !void {
    const t = style.transform orelse return;
    const shape = t.exchange orelse return;
    if (shape != .diagonal) return;
    if ((style.display orelse .block) != .block or (style.float orelse .none) != .none or
        (style.position orelse .static) != .static or (style.visibility orelse .visible) != .visible or
        (style.content_visibility orelse .visible) != .visible or style.contain != null or style.scale != null or
        (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible)
        return error.UnsupportedTranslationScope;
    for (doc.nodes[index + 1 ..]) |child| {
        if (child.parent != @as(u16, @intCast(index))) continue;
        if (child.kind != .text) return error.UnsupportedTranslationScope;
        for (child.value) |ch| switch (ch) {
            ' ', '\t', '\n', '\r', '\x0c' => {},
            else => return error.UnsupportedTranslationScope,
        };
    }
}

/// The caller has proved uniform opaque ink and will check the final
/// overlap in document order. Only exact integer edges can use the
/// current rectangle tape; never round a fractional edge into a pass.
fn diagonalRect(t: cascade.Translate.Value, style: cascade.Style, box: layout.Box, options: layout.Options) !Projection {
    if (box.horizontal != null or box.visible_precise != null or box.continuations != null or
        box.column_bands != null or box.column_decoration != null or box.visible_text_overflow or
        (box.resolved_percent_padding != null and !std.meta.eql(box.resolved_percent_padding.?, layout.Insets{})) or
        !std.meta.eql(box.visible orelse return error.UnsupportedTranslationScope, box.rect))
        return error.UnsupportedTranslationScope;
    const mapped = cascade.DiagonalTransform.bind(t, style.transform_origin, .{
        @floatFromInt(box.rect.x), @floatFromInt(box.rect.y),
    }, .{
        @floatFromInt(box.rect.width), @floatFromInt(box.rect.height),
    }) catch return error.UnsupportedTranslationPrecision;
    const left = try integralEdge(mapped.min[0], options.width);
    const top = try integralEdge(mapped.min[1], options.height);
    const right = try integralEdge(mapped.max[0], options.width);
    const bottom = try integralEdge(mapped.max[1], options.height);
    return .{ .exchange = .{ .x = left, .y = top, .width = right - left, .height = bottom - top } };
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

test "diagonal leaf uses the real border, not a scale of its parent coordinates" {
    const t = try cascade.DiagonalTransform.parse("translateX(25%) scale(.5,2)");
    const style: cascade.Style = .{ .transform = t };
    var box = used_box;
    box.visible = box.rect;
    try std.testing.expectEqual(layout.Rect{ .x = 40, .y = 25, .width = 10, .height = 60 }, (try bind(t, style, box, viewport)).exchange);
    try std.testing.expectError(error.UnsupportedAxisExchange, cascade.AxisExchange.Transform.fromTyped(t));
    try std.testing.expectError(error.UnsupportedValue, t.boundaryShift(null, 20, 30));
    box.actionable = true;
    try std.testing.expectError(error.UnsupportedTranslationScope, bind(t, style, box, viewport));
    box.actionable = false;
    box.line_count = 1;
    try std.testing.expectError(error.UnsupportedTranslationScope, bind(t, style, box, viewport));
    box.line_count = 0;
    box.visible.?.width -= 1;
    try std.testing.expectError(error.UnsupportedTranslationScope, bind(t, style, box, viewport));
}

test "unowned fractional edges and viewport overhang refuse rather than round or crop" {
    var box = used_box;
    box.visible = box.rect;
    for ([_][]const u8{ "scaleY(.5)", "scaleX(8)", "matrix(1,0,0,1,0,-41)" }) |raw| {
        const t = try cascade.DiagonalTransform.parse(raw);
        try std.testing.expectError(error.UnsupportedTranslationPrecision, bind(t, .{ .transform = t }, box, viewport));
    }
}

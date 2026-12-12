//! Decode sparse CSS terms to an ordinary layout recipe. No Style is
//! copied; its standard per-property sizing readers keep their own path.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const Math = layout.OrdinaryInlineMath;
const Flex = Math.DefiniteFlex;

const width_fields = .{ "width", "min_width", "max_width" };
const margin_fields = .{ "margin_top", "margin_right", "margin_bottom", "margin_left" };
const padding_fields = .{ "padding_top", "padding_right", "padding_bottom", "padding_left" };
const Error = error{ UnsupportedFractionalWidthScope, OutOfMemory };

pub noinline fn present(style: *const cascade.Style) bool {
    inline for (width_fields ++ margin_fields ++ padding_fields) |field| {
        if (@field(style, field)) |value| if (value == .ordinary_affine) return true;
    }
    return false;
}

pub fn ordinary(value: anytype) @TypeOf(value) {
    return if (value) |v| if (v == .ordinary_affine) null else v else null;
}

fn term(v: anytype, storage: *const cascade.InlineMathStore) Error!?Math.Term {
    const value = v orelse return null;
    if (value != .ordinary_affine) return null;
    const real = storage.value(value.ordinary_affine) orelse return error.UnsupportedFractionalWidthScope;
    return .{ .px = real.px, .percent = real.percent };
}

/// A live source owner is the only path able to allocate this recipe.
pub noinline fn stage(allocator: std.mem.Allocator, authored: *const cascade.Style, storage: *const cascade.InlineMathStore) Error!*Math.Recipe {
    const recipe = try allocator.create(Math.Recipe);
    recipe.* = .{
        .width = try term(authored.width, storage),
        .minimum = try term(authored.min_width, storage),
        .maximum = try term(authored.max_width, storage),
    };
    inline for (margin_fields, 0..) |field, side| recipe.margin[side] = try term(@field(authored, field), storage);
    inline for (padding_fields, 0..) |field, side| recipe.padding[side] = try term(@field(authored, field), storage);
    return recipe;
}

fn flexTerm(value: cascade.Width, storage: *const cascade.InlineMathStore) Error!Flex.Term {
    return switch (value) {
        .px => |px| .{ .px = @floatFromInt(px), .percent = 0 },
        .percent => |percent| .{ .px = 0, .percent = @floatFromInt(percent) },
        .ordinary_affine => |index| entries: {
            const parsed = storage.value(index) orelse return error.UnsupportedFractionalWidthScope;
            break :entries .{ .px = parsed.px, .percent = parsed.percent };
        },
        else => error.UnsupportedFractionalWidthScope,
    };
}

pub noinline fn stageDefiniteFlex(allocator: std.mem.Allocator, authored: *const cascade.Style, storage: *const cascade.InlineMathStore, source: Flex.Source) Error!*Math.Recipe {
    if ((authored.width orelse return error.UnsupportedFractionalWidthScope) != .ordinary_affine or
        source.parent == 0 or source.member <= source.parent)
        return error.UnsupportedFractionalWidthScope;
    inline for (margin_fields ++ padding_fields) |field| {
        if (@field(authored, field)) |value| if (value == .ordinary_affine) return error.UnsupportedFractionalWidthScope;
    }
    const preferred = try flexTerm(authored.width.?, storage);
    const min: Flex.Constraint = if (authored.min_width) |value| .{ .term = try flexTerm(value, storage) } else .auto;
    const max: Flex.Constraint = if (authored.max_width) |value| .{ .term = try flexTerm(value, storage) } else .unbounded;
    const owned = try allocator.create(Math.Recipe);
    owned.* = .{ .definite_flex = .{ .source = source, .preferred = preferred, .min = min, .max = max, .sizing = if (authored.box_sizing == .border_box) .border_box else .content_box } };
    return owned;
}

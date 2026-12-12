//! Ordered independent CSS scale geometry; not a paint or layout admission.
const std = @import("std");
const numbers = @import("font_length.zig");
const Origin = @import("transform_origin.zig");
const cssom = @import("cssom_values.zig");
pub const Error = error{ UnsupportedGrammar, UnsupportedReference, UnsupportedThreeDimensionalScale, UninvertibleScale };
pub const Point = Origin.Point;
pub const Rect = struct { x: f64, y: f64, width: f64, height: f64 };
pub const Component = struct {
    value: f64,
    percent: bool = false,

    fn parse(token: []const u8) Error!Component {
        const percent = std.mem.endsWith(u8, token, "%");
        const magnitude = if (percent) token[0 .. token.len - 1] else token;
        return .{ .value = numbers.number(magnitude) orelse return error.UnsupportedGrammar, .percent = percent };
    }

    pub fn ratio(self: Component) f64 {
        return if (self.percent) self.value / 100 else self.value;
    }
};

pub const Scale = union(enum) {
    none,
    specified: struct { x: Component, y: Component, z: Component },

    /// Cascade owns CSS-wide keywords and vars. This receives substituted
    /// values; unsupported syntax cannot be converted to none.
    pub fn parse(resolved: []const u8) Error!Scale {
        var parts = std.mem.tokenizeAny(u8, resolved, " \t\n\r\x0c");
        const first = parts.next() orelse return error.UnsupportedGrammar;
        if (std.ascii.eqlIgnoreCase(first, "none")) {
            if (parts.next() != null) return error.UnsupportedGrammar;
            return .none;
        }
        const x = try Component.parse(first);
        const y = if (parts.next()) |token| try Component.parse(token) else x;
        const z = if (parts.next()) |token| try Component.parse(token) else Component{ .value = 1 };
        if (parts.next() != null) return error.UnsupportedGrammar;
        return .{ .specified = .{ .x = x, .y = y, .z = z } };
    }

    pub fn fromFactors(values: cssom.ScaleFactors) Scale {
        return switch (values) {
            .none => .none,
            .ratios => |components| .{ .specified = .{
                .x = .{ .value = components[0] },
                .y = .{ .value = components[1] },
                .z = .{ .value = components[2] },
            } },
        };
    }

    /// Explicit identity still establishes stacking and a containing block.
    pub fn establishesContext(self: Scale) bool {
        return self == .specified;
    }

    /// Order: origin, individual translate, scale, transform-list translate,
    /// un-origin. Rotate/perspective or a different source matrix needs
    /// a separate adapter and is deliberately not a parameter here.
    pub fn bindTranslations(self: Scale, source: Rect, origin: ?Origin.Value, individual: Point, transform_list: Point) Error!Mapping {
        const all = [_]f64{ source.x, source.y, source.width, source.height, individual.x, individual.y, transform_list.x, transform_list.y };
        for (all) |n| if (!std.math.isFinite(n) or @abs(n) > 1e6) return error.UnsupportedReference;
        if (source.width < 0 or source.height < 0) return error.UnsupportedReference;
        const ratios = if (self == .none) [2]f64{ 1, 1 } else [2]f64{
            self.specified.x.ratio(), self.specified.y.ratio(),
        };
        if (self == .specified and self.specified.z.ratio() != 1)
            return error.UnsupportedThreeDimensionalScale;
        if (@abs(ratios[0]) > 64 or @abs(ratios[1]) > 64) return error.UnsupportedReference;
        const p = Origin.used(origin, .{ .css_border = .{ .width = source.width, .height = source.height } }) catch
            return error.UnsupportedReference;
        return .{
            .x = ratios[0],
            .y = ratios[1],
            .tx = source.x + p.x + individual.x + ratios[0] * (transform_list.x - p.x),
            .ty = source.y + p.y + individual.y + ratios[1] * (transform_list.y - p.y),
            .owns_context = self.establishesContext(),
        };
    }
};

pub const Mapping = struct {
    x: f64,
    y: f64,
    tx: f64,
    ty: f64,
    owns_context: bool,

    pub fn toParent(m: Mapping, p: Point) Point {
        return .{ .x = p.x * m.x + m.tx, .y = p.y * m.y + m.ty };
    }

    pub fn toLocal(m: Mapping, p: Point) Error!Point {
        if (m.x == 0 or m.y == 0) return error.UninvertibleScale;
        return .{ .x = (p.x - m.tx) / m.x, .y = (p.y - m.ty) / m.y };
    }

    pub fn project(m: Mapping, w: f64, h: f64) Rect {
        const far = m.toParent(.{ .x = w, .y = h });
        return .{
            .x = @min(m.tx, far.x),
            .y = @min(m.ty, far.y),
            .width = @abs(far.x - m.tx),
            .height = @abs(far.y - m.ty),
        };
    }
};

const zero: Point = .{ .x = 0, .y = 0 };
const host: Rect = .{ .x = 40, .y = 40, .width = 70, .height = 28 };

test "ordered independent origin and translated list match Chromium, not flat list" {
    const half = try Scale.parse("50% 200%");
    try std.testing.expect(half.specified.x.percent);
    const m = try half.bindTranslations(host, .zero, .{ .x = 10, .y = 2 }, .{ .x = 20, .y = 5 });
    try std.testing.expectEqual(Rect{ .x = 60, .y = 52, .width = 35, .height = 56 }, m.project(host.width, host.height));
    try std.testing.expectEqual(Point{ .x = 64, .y = 64 }, m.toParent(.{ .x = 8, .y = 6 }));
    try std.testing.expectEqual(Point{ .x = 8, .y = 6 }, try m.toLocal(.{ .x = 64, .y = 64 }));
    const o = try Origin.Value.parse("25% 75%");
    const n = try (try Scale.parse("50% 150%")).bindTranslations(host, o, zero, zero);
    try std.testing.expectEqual(Rect{ .x = 48.75, .y = 29.5, .width = 35, .height = 42 }, n.project(host.width, host.height));
}

test "original hero, reflected SVG, identity and scrolled swatch preserve context and geometry" {
    for ([_]struct { []const u8, f64, f64 }{ .{ "1.3", 560, 728 }, .{ "1.6", 650, 1040 }, .{ "1.6", 400, 640 } }) |c| {
        const box: Rect = .{ .x = 10, .y = 22, .width = c[1], .height = c[1] };
        const m = try (try Scale.parse(c[0])).bindTranslations(box, null, zero, zero);
        try std.testing.expectApproxEqAbs(c[2], m.project(c[1], c[1]).width, 1e-8);
    }
    const s: Rect = .{ .x = 793.8125, .y = 264.65625, .width = 16, .height = 16 };
    const small = try (try Scale.parse("50% 50%")).bindTranslations(s, null, zero, zero);
    try std.testing.expectEqual(Rect{ .x = 797.8125, .y = 268.65625, .width = 8, .height = 8 }, small.project(16, 16));
    const off = try (try Scale.parse("none")).bindTranslations(host, null, zero, zero);
    const one = try (try Scale.parse("1")).bindTranslations(host, null, zero, zero);
    try std.testing.expectEqual(off.project(host.width, host.height), one.project(host.width, host.height));
    try std.testing.expect(!off.owns_context and one.owns_context);
    const flip = try (try Scale.parse("-100% 1")).bindTranslations(.{ .x = 0, .y = 0, .width = 24, .height = 24 }, null, zero, zero);
    try std.testing.expectEqual(Point{ .x = 23, .y = 2 }, flip.toParent(.{ .x = 1, .y = 2 }));
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .width = 24, .height = 24 }, flip.project(24, 24));
}

test "singular or three-dimensional mappings must not masquerade as ordinary 2D paint" {
    const s = try (try Scale.parse("0")).bindTranslations(host, null, zero, zero);
    try std.testing.expect(s.owns_context);
    try std.testing.expectError(error.UninvertibleScale, s.toLocal(.{ .x = 75, .y = 54 }));
    try std.testing.expectError(error.UnsupportedThreeDimensionalScale, (try Scale.parse("50% 200% 130%")).bindTranslations(host, null, zero, zero));
    for ([_][]const u8{ "none 1", "1,2", "50px", "var(--unresolved)", "calc(.5)", "1 2 3 4", "1e+ 1" }) |bad|
        try std.testing.expectError(error.UnsupportedGrammar, Scale.parse(bad));
}

test "shared CSSOM typed scale retains ratios and transform presence without serialization" {
    const recipe = try cssom.computedScaleFactors("calc(25% + 25%) 200% 1", .{});
    try std.testing.expectEqual([3]f64{ 0.5, 2, 1 }, recipe.ratios);
    const m = try Scale.fromFactors(recipe).bindTranslations(host, .zero, .{ .x = 10, .y = 2 }, .{ .x = 20, .y = 5 });
    try std.testing.expectEqual(Rect{ .x = 60, .y = 52, .width = 35, .height = 56 }, m.project(host.width, host.height));
    try std.testing.expectEqual(cssom.ScaleFactors.none, try cssom.computedScaleFactors("none", .{}));
    try std.testing.expectEqual([3]f64{ 1, 1, 1 }, (try cssom.computedScaleFactors("100%", .{})).ratios);
    try std.testing.expectEqual([3]f64{ 0.5, 0.5, 1 }, (try cssom.computedScaleFactors("calc(0.25 * sibling-count())", .{ .sibling_count = 2 })).ratios);
    try std.testing.expectError(error.Unsupported, cssom.computedScaleFactors("calc(0.25 * sibling-count())", .{}));
    try std.testing.expectError(error.Invalid, cssom.computedScaleFactors("50px 200%", .{}));
    try std.testing.expectEqualStrings("0.5 2", (try cssom.computedTransform("scale", "calc(25% + 25%) 200% 1", .{})).slice());
}

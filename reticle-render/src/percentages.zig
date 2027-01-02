//! Lengths that need the size of something else for more than one factor, as `min(50%, 40px)` does.

const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");

pub const Percentages = struct {
    calc: layout_mod.Calc = .{ .eval = eval },
    length: css_mod.Length,
    units: css_mod.LengthContext,
    /// Whether it is a way back from the far edge.
    is_back: bool = false,

    pub fn make(arena: std.mem.Allocator, given: Percentages) std.mem.Allocator.Error!*const layout_mod.Calc {
        const kept = try arena.create(Percentages);
        kept.* = given;
        return &kept.calc;
    }

    /// Null for one that is not from here.
    pub fn of(calc: *const layout_mod.Calc) ?*const Percentages {
        return if (calc.eval == eval) @alignCast(@fieldParentPtr("calc", calc)) else null;
    }

    fn eval(calc: *const layout_mod.Calc, basis: f32) ?f32 {
        const self: *const Percentages = @alignCast(@fieldParentPtr("calc", calc));
        var units = self.units;
        units.percent_base = basis;
        const px = self.length.tryToPx(units) orelse return null;
        return if (self.is_back) -px else px;
    }
};

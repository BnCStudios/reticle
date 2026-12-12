//! Chromium's ordinary own-property insertion order for Number and Boolean.
const std = @import("std");

pub const number_static_methods = .{
    "isFinite", "isInteger", "isNaN", "isSafeInteger", "parseFloat", "parseInt",
};
pub const number_constants = .{
    "MAX_VALUE", "MIN_VALUE", "NaN", "NEGATIVE_INFINITY", "POSITIVE_INFINITY", "MAX_SAFE_INTEGER", "MIN_SAFE_INTEGER", "EPSILON",
};
pub const number_prototype_methods = [_][]const u8{
    "toExponential", "toFixed", "toPrecision", "toString", "valueOf", "toLocaleString",
};
pub const boolean_prototype_methods = [_][]const u8{ "toString", "valueOf" };

pub fn numberConstantName(name: []const u8) bool {
    inline for (number_constants) |constant| {
        if (std.mem.eql(u8, name, constant)) return true;
    }
    return false;
}

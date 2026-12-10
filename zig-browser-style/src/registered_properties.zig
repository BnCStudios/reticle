//! Stylesheet-backed custom-property registration in a fixed author cascade.
const std = @import("std");
const color = @import("color_cssom.zig");
const lengths = @import("font_length.zig");

pub const Error = error{UnsupportedPropertyRegistration};
pub const Syntax = enum { universal, length, percentage, length_percentage, color };
pub const Registration = struct {
    name: []const u8,
    syntax: Syntax,
    inherits: bool,
    initial: ?[]const u8,
};
const spaces = " \t\n\r\x0c";
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, spaces);
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

pub fn syntaxString(raw: []const u8) Error!Syntax {
    if (raw.len < 2 or (raw[0] != '"' and raw[0] != '\'') or raw[0] != raw[raw.len - 1]) return error.UnsupportedPropertyRegistration;
    const value = trim(raw[1 .. raw.len - 1]);
    for ([_]struct { []const u8, Syntax }{
        .{ "*", .universal },                           .{ "<length>", .length }, .{ "<percentage>", .percentage },
        .{ "<length-percentage>", .length_percentage }, .{ "<color>", .color },
    }) |item| if (std.mem.eql(u8, value, item[0])) return item[1];
    return error.UnsupportedPropertyRegistration;
}

pub const Value = union(enum) { borrowed: []const u8, encoded: color.Serial, invalid, unsupported };

// This subset handles computationally independent length literals and
// straightforward absolute colors. Don't turn potentially valid but
// unimplemented CSS math/unit/color dependency cases into invalid values.
pub fn compute(syntax: Syntax, raw: []const u8) Value {
    const value = trim(raw);
    if (syntax == .universal) return .{ .borrowed = raw };
    if (syntax == .color) {
        if (eq(value, "currentcolor") or std.mem.indexOfScalar(u8, value, '(') != null)
            return .unsupported;
        return switch (color.computed(value, .{})) {
            .valid => |answer| .{ .encoded = answer },
            .invalid => .invalid,
            .unsupported => .unsupported,
        };
    }
    if (value.len == 0) return .invalid;
    if (value[value.len - 1] == '%') {
        if (syntax == .length or lengths.number(value[0 .. value.len - 1]) == null) return .invalid;
        return .{ .borrowed = value };
    }
    if (syntax == .percentage) {
        if (std.mem.indexOfScalar(u8, value, '(') != null) return .unsupported;
        return .invalid;
    }
    if (value.len >= 2 and eq(value[value.len - 2 ..], "px") and lengths.number(value[0 .. value.len - 2]) != null)
        return .{ .borrowed = value };
    if (lengths.number(value)) |v| return if (v == 0) .{ .borrowed = "0px" } else .invalid;
    if (std.mem.indexOfScalar(u8, value, '(') != null or value[0] == '+' or value[0] == '-' or value[0] == '.' or std.ascii.isDigit(value[0]))
        return .unsupported;
    return .invalid;
}

const std = @import("std");
const font = @import("font_length.zig");
const Visual = @import("visual_values.zig");

pub const Count = union(enum) { auto, integer: u16 };
pub const Width = union(enum) { auto, px: u32 };
pub const Gap = union(enum) { normal, px: u32 };
pub const Fill = enum { auto, balance, balance_all };
pub const Break = enum { auto, column, avoid, avoid_column };
pub const Span = enum { none, all };
pub const LineCount = struct { count: u16 };
const Error = error{ InvalidSyntax, UnsupportedValue };

pub fn integer(raw: []const u8) Error!u16 {
    var digits = raw;
    if (digits.len > 0 and digits[0] == '+') digits = digits[1..];
    if (digits.len == 0) return error.InvalidSyntax;
    for (digits) |ch| if (!std.ascii.isDigit(ch)) return error.InvalidSyntax;
    const value = std.fmt.parseInt(u16, digits, 10) catch return error.UnsupportedValue;
    return if (value == 0) error.InvalidSyntax else value;
}

pub fn length(raw: []const u8) Error!font.Length {
    const value = font.parse(raw) orelse font.parsePhysical(raw) orelse return error.UnsupportedValue;
    if (value.unit == .percent) return error.UnsupportedValue;
    if (value.magnitude < 0) return error.InvalidSyntax;
    return value;
}

pub const Shorthand = struct { count: []const u8 = "auto", width: []const u8 = "auto" };

/// Keep the grammar separate from cascade ranking. An omitted shorthand
/// component still resets that longhand, including when a variable supplies it.
pub fn shorthand(raw: []const u8) Error!Shorthand {
    var tokens: Visual.Tokens = .{ .raw = raw };
    var result: Shorthand = .{};
    var count = false;
    var width = false;
    var auto_count: u8 = 0;
    var total: u8 = 0;
    while (tokens.next() catch return error.InvalidSyntax) |value| {
        total += 1;
        if (total > 2) return error.InvalidSyntax;
        if (std.ascii.eqlIgnoreCase(value, "auto")) {
            auto_count += 1;
        } else if (integer(value)) |_| {
            if (count) return error.InvalidSyntax;
            result.count = value;
            count = true;
        } else |err| switch (err) {
            error.UnsupportedValue => return err,
            error.InvalidSyntax => {
                _ = try length(value);
                if (width) return error.InvalidSyntax;
                result.width = value;
                width = true;
            },
        }
    }
    if (total == 0 or @as(u8, @intFromBool(count)) + @intFromBool(width) + auto_count > 2)
        return error.InvalidSyntax;
    return result;
}

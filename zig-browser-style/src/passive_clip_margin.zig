//! Typed margin shared by ordinary overflow:clip consumers. Grammar
//! comes from CSSOM; this paint profile accepts only integral CSS px
//! values, never contextual/calc lengths, a UA default or a viewport guess.
const std = @import("std");
const css = @import("cssom_values.zig");

pub const Value = struct {
    box: Reference = .padding_box,
    pixels: u32 = 0,

    pub const Reference = enum { content_box, padding_box, border_box };

    pub fn parse(raw: []const u8) error{ UnsupportedValue, UnsupportedComputedValue }!Value {
        const value = switch (css.specified("overflow-clip-margin", raw)) {
            .valid => |v| v,
            .invalid => return error.UnsupportedValue,
            .unsupported => return error.UnsupportedComputedValue,
        };
        var parts = std.mem.tokenizeScalar(u8, value.slice(), ' ');
        var first = parts.next() orelse return error.UnsupportedValue;
        var out: Value = .{};
        if (std.mem.eql(u8, first, "content-box") or std.mem.eql(u8, first, "border-box")) {
            out.box = if (std.mem.eql(u8, first, "content-box")) .content_box else .border_box;
            first = parts.next() orelse return out;
        }
        if (parts.next() != null or !std.mem.endsWith(u8, first, "px")) return error.UnsupportedComputedValue;
        const digits = first[0 .. first.len - 2];
        if (digits.len == 0 or digits[0] == '-') return error.UnsupportedValue;
        for (digits) |byte| if (!std.ascii.isDigit(byte)) return error.UnsupportedComputedValue;
        out.pixels = std.fmt.parseInt(u32, digits, 10) catch return error.UnsupportedComputedValue;
        return out;
    }
};

test "passive clip margin retains shared CSSOM visual-box grammar and exact integral pixels" {
    const t = std.testing;
    try t.expectEqual(Value{}, try Value.parse("padding-box"));
    try t.expectEqual(Value{ .box = .content_box }, try Value.parse("content-box 0"));
    try t.expectEqual(Value{ .box = .border_box, .pixels = 5 }, try Value.parse("5px border-box"));
    try t.expectEqual(Value{ .box = .content_box, .pixels = 13 }, try Value.parse("content-box 13px"));
    try t.expectEqual(Value{ .pixels = 2 }, try Value.parse("2px padding-box"));
    for ([_][]const u8{ "", "auto", "2%", "-1px", "padding-box border-box", "3px 4px" }) |raw|
        try t.expectError(error.UnsupportedValue, Value.parse(raw));
    for ([_][]const u8{ "1.5px", "1em", "calc(1px + 2px)", "revert", "9999999999px" }) |raw|
        try t.expectError(error.UnsupportedComputedValue, Value.parse(raw));
}

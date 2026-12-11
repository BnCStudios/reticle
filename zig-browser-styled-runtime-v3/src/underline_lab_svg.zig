//! Emit the retained opaque Lab color at the SVG material boundary.
const std = @import("std");
const SvgLab = @import("cascade").SvgLab;

pub fn writeFill(w: *std.Io.Writer, lab: SvgLab) !void {
    if (!std.math.isFinite(lab.l) or !std.math.isFinite(lab.a) or !std.math.isFinite(lab.b) or
        lab.l < 0 or lab.l > 100 or @abs(lab.a) > 125 or @abs(lab.b) > 125)
        return error.UnsupportedTextDecorationColor;
    var buffer: [64]u8 = undefined;
    const value = std.fmt.bufPrint(&buffer, "lab({d:.10} {d:.10} {d:.10})", .{ lab.l, lab.a, lab.b }) catch return error.UnsupportedTextDecorationColor;
    const checked = SvgLab.parse(value) orelse return error.UnsupportedTextDecorationColor;
    if (checked.l != lab.l or checked.a != lab.a or checked.b != lab.b)
        return error.UnsupportedTextDecorationColor;
    try w.print(" fill=\"{s}\"", .{value});
}

test "Lab paint stays a typed device value" {
    var buffer: [128]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try writeFill(&writer, SvgLab.parse("lab(70.687% -23.6078 -45.9483)").?);
    const result = writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, result, "lab(") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "#") == null);
    for ([_]SvgLab{
        .{ .l = std.math.inf(f64), .a = 0, .b = 0 },
        .{ .l = 101, .a = 0, .b = 0 },
        .{ .l = 50, .a = 0.00000000001, .b = 0 },
    }) |bad| try std.testing.expectError(error.UnsupportedTextDecorationColor, writeFill(&writer, bad));
}

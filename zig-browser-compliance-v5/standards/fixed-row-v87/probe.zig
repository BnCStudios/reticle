const std = @import("std");
const model = @import("fixed_intrinsic_row.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 15) return error.InvalidInput;
    var n: [12]u32 = undefined;
    for (&n, args[1..13]) |*part, text| part.* = try std.fmt.parseInt(u32, text, 10);
    const border = try model.wholeDevice1x(try std.fmt.parseFloat(f64, args[13]));
    const gap = try model.positiveMargin(try std.fmt.parseFloat(f64, args[14]));
    const k = model.unit;
    var placed: [2]model.Rect = undefined;
    const bounds = try model.layout(.{
        .viewport_width = n[0] * k,
        .viewport_height = n[1] * k,
        .end = n[2] * k,
        .bottom = n[3] * k,
        .inset = .{ .left = n[4] * k, .right = n[5] * k, .top = n[6] * k, .bottom = n[7] * k },
    }, &.{
        .{ .width = n[8] * k, .height = n[9] * k, .margins = .{ .top = n[10] * k, .bottom = n[11] * k } },
        .{ .width = 2 * border * k, .height = border * k, .margins = .{ .left = gap } },
    }, &placed);
    var buf: [512]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buf);
    try out.interface.writeAll("[");
    for ([_]model.Rect{bounds} ++ placed, 0..) |rect, i| {
        if (i != 0) try out.interface.writeByte(',');
        try out.interface.print("[{d},{d},{d},{d}]", .{ rect.x, rect.y, rect.width, rect.height });
    }
    try out.interface.writeAll("]\n");
    try out.interface.flush();
}

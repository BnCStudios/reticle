const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

pub fn evalNum(alloc: std.mem.Allocator, src: []const u8) !f64 {
    var eng = try js.Engine.init(alloc, .{});
    defer eng.deinit();
    const res = try eng.eval(src);
    try testing.expect(res == .number);
    return res.number;
}

pub fn evalStr(alloc: std.mem.Allocator, src: []const u8, expected: []const u8) !void {
    var eng = try js.Engine.init(alloc, .{});
    defer eng.deinit();
    const res = try eng.eval(src);
    try testing.expect(res == .string);
    try testing.expectEqualStrings(expected, res.string.bytes);
}

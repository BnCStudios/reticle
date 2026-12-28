//! `Math.random` and where its numbers come from.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

fn firstNumbers(limits: js.Limits) ![3]f64 {
    var engine = try js.Engine.init(testing.allocator, limits);
    defer engine.deinit();
    var numbers: [3]f64 = undefined;
    for (&numbers) |*number| number.* = (try engine.eval("Math.random()")).number;
    return numbers;
}

test "the numbers follow from the seed" {
    const first = try firstNumbers(.{});
    try testing.expectEqual(first, try firstNumbers(.{}));
    try testing.expect(first[0] != first[1] and first[1] != first[2]);
    try testing.expect(first[0] != (try firstNumbers(.{ .random_seed = 1 }))[0]);
}

const Source = struct {
    byte: u8,
    fails: bool = false,

    fn fill(ctx: *anyopaque, out: []u8) anyerror!void {
        const self: *const Source = @ptrCast(@alignCast(ctx));
        @memset(out, self.byte);
        if (self.fails) return error.EntropyUnavailable;
    }

    fn limits(self: *Source) js.Limits {
        return .{ .entropy = .{ .ctx = self, .fill = fill } };
    }
};

test "entropy starts them instead, if the embedder has any" {
    var one: Source = .{ .byte = 1 };
    var two: Source = .{ .byte = 2 };
    var none: Source = .{ .byte = 3, .fails = true };
    const seeded = try firstNumbers(.{});
    const first = try firstNumbers(one.limits());
    try testing.expect(first[0] != seeded[0]);
    try testing.expect(first[0] != (try firstNumbers(two.limits()))[0]);
    try testing.expectEqual(seeded, try firstNumbers(none.limits()));
}

test "they are spread over all of 0 to 1 without 1" {
    var engine = try js.Engine.init(testing.allocator, .{});
    defer engine.deinit();
    const result = try engine.eval(
        \\let parts = Array(16).fill(0), wrong = 0;
        \\for (let i = 0; i < 8000; i++) { const x = Math.random(); if (!(x >= 0 && x < 1)) wrong++; parts[Math.floor(x * 16)]++ }
        \\String(wrong) + parts.every(n => n > 400 && n < 600) + Math.random.length + Math.random(2, 3).toString().startsWith('0.')
    );
    try testing.expectEqualStrings("0true0true", result.string.bytes);
}

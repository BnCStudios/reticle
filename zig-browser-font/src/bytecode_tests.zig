const std = @import("std");
const synthetic = @import("synthetic.zig");
const ttf = @import("ttf.zig");
const Program = @import("bytecode_glyph.zig").Program;
const testing = std.testing;

const box = 1;
const composite = 3;

const Fitted = struct {
    /// Null when the font's programs fail.
    y: ?[4]i32,
    x: [4]i32 = undefined,
    advance: ?f32 = null,
};

fn fit(instructions: synthetic.Instructions, pixels: f32, glyph: u16) !Fitted {
    const bytes = try synthetic.build(testing.allocator, .{ .instructions = instructions });
    defer testing.allocator.free(bytes);
    const program = try Program.create(testing.allocator, try .parse(bytes), pixels) orelse return .{ .y = null };
    defer program.destroy(testing.allocator);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const drawn = (try program.draw(arena.allocator(), glyph)).?;
    var out: Fitted = .{ .y = @as([4]i32, undefined), .advance = try program.advance(testing.allocator, glyph) };
    for (drawn.outline.points, 0..) |p, i| {
        out.y.?[i] = p.y;
        out.x[i] = p.ox;
    }
    if (out.advance) |a| try testing.expectEqual(a, drawn.advance);
    return out;
}

// Of the box at 12 pixels, the points are at 0, 538, 538 and 0 of 1/64 pixel.
const size = 12;
const vertical = 0x00;
const round_point = 0x2F;
const spread = 0x30;
const jump = 0x1C;
const undefined_code = 0x28;
/// Rounds the upper left and the lower left corner; the others follow.
const rounding = [_]u8{ vertical, 0xB0, 1, round_point, 0xB0, 0, round_point, spread };
const nothing = [_]u8{0x18};

test "a glyph's instructions move its points" {
    const cases = [_]struct { [4]i32, synthetic.Instructions }{
        .{ .{ 0, 512, 512, 0 }, .{ .font = &.{0x18}, .box = &rounding } },
        // To the font's own height, 650, unrounded.
        .{ .{ 0, 499, 499, 0 }, .{ .font = &.{0x18}, .values = &.{650}, .box = &.{ vertical, 0xB1, 1, 0, 0x3E, 0xB0, 0, round_point, spread } } },
        // To the height that the control value program put in its place.
        .{ .{ 0, 64, 64, 0 }, .{ .control_values = &.{ 0xB1, 0, 64, 0x44 }, .values = &.{650}, .box = &.{ vertical, 0xB1, 1, 0, 0x3E, 0xB0, 0, round_point, spread } } },
        // By a function of the font program.
        .{ .{ 0, 512, 512, 0 }, .{ .font = &.{ 0xB0, 2, 0x2C, round_point, 0x2D }, .box = &.{ vertical, 0xB1, 1, 2, 0x2B, 0xB1, 0, 2, 0x2B, spread } } },
        // Only if the control value program stored a 1.
        .{ .{ 0, 512, 538, 0 }, .{ .control_values = &.{ 0xB1, 3, 1, 0x42 }, .box = &.{ vertical, 0xB0, 3, 0x43, 0x58, 0xB0, 1, round_point, 0x1B, 0xB0, 0, round_point, 0x59 } } },
        // An eighth of a pixel further at 12 pixels, and nothing at 13.
        .{ .{ 0, 546, 546, 0 }, .{ .font = &.{0x18}, .box = &.{ vertical, 0xB0, 1, 0x2E, 0xB2, 0x38, 1, 1, 0x5D, 0xB0, 0, 0x2E, spread } } },
        // What was done before a failure stays.
        .{ .{ 0, 512, 538, 0 }, .{ .font = &.{0x18}, .box = &.{ vertical, 0xB0, 1, round_point, undefined_code, 0xB0, 0, round_point, spread } } },
        // A program that never ends.
        .{ .{ 0, 512, 538, 0 }, .{ .font = &.{0x18}, .box = &.{ vertical, 0xB0, 1, round_point, 0xB8, 0xFF, 0xFD, jump } } },
        // Movement along the line is not for the glyph to decide.
        .{ .{ 0, 538, 538, 0 }, .{ .font = &.{0x18}, .box = &.{ 0x01, 0xB0, 0, round_point, 0x31 } } },
    };
    for (cases, 0..) |c, i| {
        errdefer std.debug.print("case {d}\n", .{i});
        const got = try fit(c[1], size, box);
        try testing.expectEqual(c[0], got.y.?);
        try testing.expectEqual([4]i32{ 77, 77, 461, 461 }, got.x);
        try testing.expectEqual(8, got.advance.?);
    }
}

test "the parts of a glyph are fitted before they are put together" {
    // Half as large, and 100 higher.
    const got = try fit(.{ .font = &.{0x18}, .box = &rounding }, size, composite);
    try testing.expectEqual([4]i32{ 77, 333, 333, 77 }, got.y.?);
}

test "a font decides about widths and whether its glyphs are fitted" {
    // Moves the end of the glyph by a pixel.
    const wider = [_]u8{ 0x01, 0xB1, 5, 64, 0x38 };
    const full = [_]u8{ 0xB1, 4, 3, 0x8E };
    try testing.expectEqual(8, (try fit(.{ .font = &.{0x18}, .box = &wider }, size, box)).advance.?);
    try testing.expectEqual(9, (try fit(.{ .control_values = &full, .box = &wider }, size, box)).advance.?);
    const listed: synthetic.Instructions = .{ .control_values = &full, .box = &wider, .widths = .{ .size = 12, .width = 11 } };
    try testing.expectEqual(11, (try fit(listed, 12, box)).advance.?);
    try testing.expectEqual(10, (try fit(listed, 13, box)).advance.?);

    const off = try fit(.{ .control_values = &.{ 0xB1, 1, 1, 0x8E }, .box = &rounding }, size, box);
    try testing.expectEqual([4]i32{ 0, 538, 538, 0 }, off.y.?);
    try testing.expectEqual(null, off.advance);
}

test "a font whose own programs fail has none" {
    const loop = [_]u8{ 0xB8, 0xFF, 0xFD, jump };
    try testing.expectEqual(null, (try fit(.{ .font = &loop, .box = &rounding }, size, box)).y);
    try testing.expectEqual(null, (try fit(.{ .control_values = &.{undefined_code}, .box = &rounding }, size, box)).y);
    try testing.expectEqual(null, (try fit(.{ .box = &rounding }, size, box)).y);
}

test "random instructions end and stay in their memory" {
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    for (0..400) |_| {
        var code: [3][40]u8 = undefined;
        for (&code) |*c| for (c) |*b| {
            // Half of it pushes small numbers, so that instructions have something to work on.
            b.* = if (random.boolean()) random.int(u8) else random.uintLessThan(u8, 9);
        };
        for (&code) |*c| c[0..9].* = .{ 0xB7, 0, 1, 2, 3, 1, 0, 2, 1 };
        const glyph: u16 = if (random.boolean()) box else composite;
        _ = try fit(.{ .font = if (random.boolean()) code[0][0..] else &nothing, .control_values = if (random.boolean()) code[1][0..] else &nothing, .values = &.{ 100, -7, 650 }, .box = &code[2] }, size, glyph);
    }
}

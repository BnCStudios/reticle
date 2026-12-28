//! `click()` and click events that scripts send, with what elements do then.

const std = @import("std");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const open = recorded_mod.open;
const page = recorded_mod.page;
const recorded = @embedFile("clicks.txt");
const replay = recorded_mod.replay;

test "scripts click as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "nothing that a click of a script uses is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "clicks in a loop count as work of the script" {
    for ([_]bool{ false, true }) |is_large| {
        const markup = "<!doctype html><body><input type=radio id=r name=g>" ++ @as([3 * 40_000]u8, @bitCast(@as([40_000][3]u8, @splat("<p>".*))));
        var engine = try open(.{ .js = .{ .max_instructions = 400_000 } }, markup[0 .. markup.len - @as(usize, if (is_large) 0 else 3 * 39_900)]);
        defer engine.deinit();
        const clicks = engine.evalJs("{ const radio = r; for (let i = 0; i < 500; i++) radio.click() }");
        if (is_large) try testing.expectError(error.InstructionLimitExceeded, clicks) else _ = try clicks;
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("document.body.onclick = () => {}; for (;;) document.body.click()"));
        try expectJs(&engine, "r.checked = false; r.click(); String(r.checked)", "true");
    }
}

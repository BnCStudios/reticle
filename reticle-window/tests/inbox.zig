//! Input that waits while a page loads, and keys whose release never arrives.
const std = @import("std");
const session_mod = @import("session");
const Fixture = @import("fixture.zig").Fixture;
const inbox = session_mod.inbox;
const keys = session_mod.keys;
const testing = std.testing;

const space: keys.Key = .{ .vk = ' ', .character = .fromUtf16(' ') };
const a: keys.Key = .{ .vk = 'A', .character = .fromUtf16('a') };

fn plain(event: keys.Event) inbox.Input {
    return .{ .seen = null, .event = event, .injected = false };
}

fn move(x: i32) inbox.Input {
    return plain(.{ .move = .{ .at = .{ .x = x, .y = 0 } } });
}

test "waiting input keeps its order, and a key does not drop the pointer move before it" {
    var box: inbox.Inbox = .{};
    try testing.expectEqual(null, box.next());
    box.put(move(1));
    box.put(move(2));
    box.put(plain(.{ .key_down = a }));
    box.put(move(3));
    try testing.expectEqualDeep(move(2), box.next().?.input);
    try testing.expectEqualDeep(plain(.{ .key_down = a }), box.next().?.input);
    try testing.expectEqual(null, box.next());
    try testing.expectEqualDeep(move(3), box.takeMove().?);
    try testing.expectEqual(null, box.takeMove());
    // A press carries its own position.
    box.put(move(4));
    const press: keys.Press = .{ .button = .left, .at = .{ .x = 5, .y = 0 } };
    box.put(plain(.{ .pointer_down = press }));
    try testing.expectEqualDeep(plain(.{ .pointer_down = press }), box.next().?.input);
    try testing.expectEqual(null, box.takeMove());
}

test "input that finds no room is dropped and reported once, after what did" {
    var box: inbox.Inbox = .{};
    for (0..3) |_| {
        for (0..inbox.Inbox.capacity) |_| box.put(plain(.{ .text = a.character }));
        box.put(plain(.{ .key_down = a }));
        // There is room again, but this belongs to what was dropped.
        _ = box.next().?.input;
        box.put(plain(.{ .key_up = a }));
        box.put(plain(.{ .key_down = space }));
        box.put(plain(.{ .pointer_up = .{ .button = .left, .at = .{ .x = 0, .y = 0 } } }));
        for (1..inbox.Inbox.capacity) |_| try testing.expect(box.next().? == .input);
        const last = box.next().?;
        try testing.expect(last == .lost);
        const lost = last.lost;
        try testing.expectEqual(4, lost.count);
        try testing.expectEqual(.up, lost.keys['A']);
        try testing.expectEqual(.down, lost.keys[' ']);
        try testing.expectEqual(.none, lost.keys['B']);
        try testing.expect(lost.buttons.contains(.left) and !lost.buttons.contains(.right));
        try testing.expectEqual(null, box.next());
    }
}

test "presses whose release was dropped do nothing later" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const session = &fixture.session;
    const buy = try fixture.press("buy1");
    try fixture.now(.{ .pointer_down = buy });
    var lost: inbox.Lost = .{ .count = 1 };
    lost.buttons.insert(.left);
    session.lose(&lost);
    try fixture.expect("not_pressed", try session.stamp(), .{ .pointer_up = buy });

    try fixture.focused("buy1");
    try fixture.now(.{ .key_down = space });
    lost = .{ .count = 1 };
    lost.keys[' '] = .up;
    session.lose(&lost);
    try fixture.expect("not_pressed", try session.stamp(), .{ .key_up = space });
    // Pressed while input was dropped, and still down.
    lost.keys[' '] = .down;
    session.lose(&lost);
    try fixture.expect("stale_frame", try session.stamp(), .{ .text = space.character });
    try fixture.expect("stale_frame", try session.stamp(), .{ .key_down = space });
    try fixture.expect("not_pressed", try session.stamp(), .{ .key_up = space });
    try fixture.expectText("bought", "Bought 0");
    try fixture.tap(' ', " ", .{});
    try fixture.expectText("bought", "Bought 1");
}

test "a key held when the window lost the keyboard starts afresh" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    try fixture.click("buy1");
    try fixture.now(.{ .key_down = space });
    fixture.session.forgetKeys();
    try fixture.expect("not_pressed", try fixture.session.stamp(), .{ .key_up = space });
    try fixture.expectText("bought", "Bought 1");
    try fixture.now(.{ .key_down = space });
    fixture.session.forgetKeys();
    try fixture.click("refresh");
    try fixture.tap(9, "", .{ .shift = true });
    try fixture.tap(' ', " ", .{});
    try fixture.expectText("bought", "Bought 2");
}

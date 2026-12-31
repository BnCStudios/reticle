//! Checks that need no desktop. They drive the same session the window does,
//! with the events that window messages become.
const std = @import("std");
const session_mod = @import("session");
const server_mod = @import("server.zig");
const gate = session_mod.gate;
const keys = session_mod.keys;

const testing = std.testing;
const Fixture = @import("fixture.zig").Fixture;
const Stamp = gate.Stamp;

test {
    _ = @import("holds.zig");
    _ = @import("navigation.zig");
    _ = @import("inbox.zig");
    _ = @import("clipboard.zig");
    _ = @import("browser.zig");
    _ = @import("parts.zig");
    _ = @import("profile.zig");
}

test "a frame is confirmed only by its exact bytes after it was painted" {
    const small: Stamp = .{ .document = 1, .revision = 1, .width = 2, .height = 1 };
    var next = small;
    next.revision = 2;
    const pixels = [_]gate.Pixel{ .{ 1, 2, 3, 255 }, .{ 4, 5, 6, 255 } };
    var covered = pixels;
    covered[1][1] ^= 1;

    var state: gate.Gate = .{};
    try testing.expectEqual(null, state.seenAt(100));
    state.publish(small);
    try testing.expect(!state.confirm(&pixels, &pixels, 100));
    state.paint();
    try testing.expect(!state.confirm(&pixels, &covered, 100));
    try testing.expect(!state.confirm(pixels[0..1], pixels[0..1], 100));
    try testing.expectEqual(null, state.seenAt(100));
    try testing.expect(state.confirm(&pixels, &pixels, 100));
    try testing.expectEqualDeep(small, state.seenAt(100).?);
    try testing.expect(!state.waiting());

    state.publish(next);
    try testing.expect(state.waiting());
    // Equal pixels do not confirm a frame the host has not painted.
    try testing.expect(!state.confirm(&pixels, &pixels, 200));
    try testing.expectEqualDeep(small, state.seenAt(200).?);
    state.paint();
    try testing.expect(state.confirm(&pixels, &pixels, 200));
    // Input made before that confirmation still belongs to the older frame.
    try testing.expectEqualDeep(small, state.seenAt(199).?);
    try testing.expectEqualDeep(next, state.seenAt(200).?);
    // Covered now: the last confirmed frame stands, with its time.
    try testing.expect(!state.confirm(&pixels, &covered, 300));
    try testing.expect(state.confirm(&pixels, &pixels, 400));
    try testing.expectEqualDeep(next, state.seenAt(210).?);
}

test "a painted frame takes window input but shows nothing to an agent without a capture" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const stamp = try fixture.session.stamp();
    const pixels = try fixture.session.render();
    defer testing.allocator.free(pixels);
    var state: gate.Gate = .{};
    state.publish(stamp);
    try testing.expectEqual(.hidden, state.look(pixels, null, 100));
    try testing.expectEqual(null, state.seenAt(100));
    state.paint();
    const sight = state.look(pixels, null, 100);
    try testing.expectEqual(.painted, sight);
    try testing.expect(!state.waiting());

    const node = fixture.session.engine.dom().getElementById("buy1").?;
    try testing.expectEqualStrings("frame_not_visible", (try fixture.agent("{{\"method\":\"observe\"}}", .{}, sight == .captured)).refusal orelse "none");
    try testing.expectEqualStrings("frame_not_visible", (try fixture.agent(Fixture.act_format, .{ stamp.document, stamp.revision, node }, sight == .captured)).refusal orelse "none");
    try fixture.expectText("bought", "Bought 0");
    // The person goes on.
    try testing.expectEqualDeep(stamp, state.seenAt(100).?);
    try testing.expectEqual(null, try fixture.session.window(state.seenAt(100), .{ .key_down = .{ .vk = keys.vk.tab } }));

    const captured = try testing.allocator.dupe(gate.Pixel, pixels);
    defer testing.allocator.free(captured);
    try testing.expectEqual(.captured, state.look(pixels, captured, 200));
    captured[0][0] ^= 1;
    try testing.expectEqual(.hidden, state.look(pixels, captured, 200));
}

test "a window that failed is a failure even when the agent was done first" {
    const Ending = session_mod.ending.Ending;
    var ending: Ending = .{};
    try testing.expectEqual(null, ending.fault());
    // The agent ends, and then the window closes as it should.
    ending.is_window_gone = true;
    try testing.expectEqual(null, ending.failure());
    ending = .{};
    ending.failHost(error.WindowHostFailed);
    ending.failHost(error.Later);
    ending.is_window_gone = true;
    try testing.expectEqual(error.WindowHostFailed, ending.failure().?);
    // The same when the actor heard of it.
    ending.actor = ending.fault();
    try testing.expectEqual(error.WindowHostFailed, ending.failure().?);
    // A window that a person closes under the agent.
    ending = .{ .is_window_gone = true };
    ending.actor = ending.fault();
    try testing.expectEqual(error.WindowClosed, ending.failure().?);
}

test "message time comparison survives the 32-bit tick wrap" {
    const stamp: Stamp = .{ .document = 1, .revision = 1, .width = 1, .height = 1 };
    const pixels = [_]gate.Pixel{.{ 0, 0, 0, 255 }};
    var state: gate.Gate = .{};
    state.publish(stamp);
    state.paint();
    try testing.expect(state.confirm(&pixels, &pixels, std.math.maxInt(u32) - 5));
    try testing.expectEqual(null, state.seenAt(std.math.maxInt(u32) - 6));
    try testing.expectEqualDeep(stamp, state.seenAt(3).?);
}

test "input still finds its frame after a month on one page" {
    const stamp: Stamp = .{ .document = 1, .revision = 1, .width = 1, .height = 1 };
    const pixels = [_]gate.Pixel{.{ 0, 0, 0, 255 }};
    const day = 24 * 60 * 60 * 1000;
    var state: gate.Gate = .{};
    state.publish(stamp);
    state.paint();
    for ([_]u32{ 1000, 1000 + 24 * day }) |now_ms| try testing.expect(state.confirm(&pixels, &pixels, now_ms));
    try testing.expectEqualDeep(stamp, state.seenAt(1000 + 25 * day));
    try testing.expectEqualDeep(stamp, state.seenAt(1000 + 48 * day));
}

test "a character is injected only right after its own injected key press" {
    const injected: keys.Origin = .{ .injected = true, .made_ms = 5 };
    const posted: keys.Origin = .{ .injected = false, .made_ms = 9 };
    var key: keys.KeyPress = .{};
    try testing.expectEqualDeep(posted, key.origin(keys.kind.text, posted));
    _ = key.origin(keys.kind.key_down, injected);
    try testing.expectEqualDeep(injected, key.origin(keys.kind.text, posted));
    try testing.expectEqualDeep(posted, key.origin(keys.kind.text, posted));
    _ = key.origin(keys.kind.key_down, injected);
    _ = key.origin(keys.kind.key_up, injected);
    try testing.expectEqualDeep(posted, key.origin(keys.kind.text, posted));
}

test "clicks count up while they are close together" {
    const at: keys.Point = .{ .x = 10, .y = 10 };
    const left: keys.Press = .{ .at = at, .button = .left };
    var clicks: keys.Clicks = .{};
    try testing.expectEqual(1, clicks.up(.left));
    // Windows' clock starts again at zero after 49 days.
    const start: u32 = std.math.maxInt(u32) - 100;
    try testing.expectEqual(1, clicks.down(left, start, 500, 2, 2));
    try testing.expectEqual(2, clicks.down(.{ .at = .{ .x = 12, .y = 8 }, .button = .left }, start +% 400, 500, 2, 2));
    try testing.expectEqual(2, clicks.up(.left));
    try testing.expectEqual(1, clicks.up(.right));
    try testing.expectEqual(3, clicks.down(left, start +% 900, 500, 2, 2));
    try testing.expectEqual(1, clicks.down(left, start +% 1401, 500, 2, 2));
    try testing.expectEqual(1, clicks.down(.{ .at = .{ .x = 13, .y = 10 }, .button = .left }, start +% 1500, 500, 2, 2));
    try testing.expectEqual(1, clicks.down(.{ .at = .{ .x = 13, .y = 10 }, .button = .right }, start +% 1600, 500, 2, 2));
}

test "window messages become engine input" {
    // A window at (-100, 40) with the pointer on a monitor left of the primary.
    const at = keys.Point.fromScreen(0x0032_ffa6, -100, 40);
    try testing.expectEqualDeep(keys.Point{ .x = 10, .y = 10 }, at);
    const down = keys.translate(.{ .kind = keys.kind.down, .button_or_mods = 1, .at = at, .held = 0 }).?.pointer_down;
    try testing.expectEqualDeep(keys.Press{ .button = .left, .at = at }, down);
    try testing.expectEqual(.right, keys.translate(.{ .kind = keys.kind.up, .button_or_mods = 2, .held = 0 }).?.pointer_up.button);

    const chord = keys.translate(.{ .kind = keys.kind.key_down, .button_or_mods = 1 | 4, .vk = 9, .held = 0 }).?.key_down;
    try testing.expectEqualDeep(keys.Modifiers{ .shift = true, .alt = true }, chord.modifiers);
    try testing.expectEqualStrings("Tab", chord.name());
    // A character sent as VK_PACKET has no key of its own.
    const packet: keys.Key = .{ .vk = 0xe7, .character = .fromUtf16(0xe9) };
    try testing.expectEqualStrings("\u{e9}", packet.name());
    try testing.expectEqualStrings("Unidentified", (keys.Key{ .vk = 0xe7, .character = .fromUtf16(0xd83d) }).name());
    try testing.expectEqualStrings("Enter", (keys.Key{ .vk = 13, .character = .fromUtf16('\r') }).name());

    try testing.expectEqualStrings("\u{1f600}", keys.translate(.{ .kind = keys.kind.text, .text = "\u{1f600}", .held = 0 }).?.text.slice());
    // Tab's own character, and pasted text.
    try testing.expectEqual(null, keys.translate(.{ .kind = keys.kind.text, .text = "\t", .held = 0 }));
    try testing.expectEqual(null, keys.translate(.{ .kind = keys.kind.text, .text = "ab", .held = 0 }));
    try testing.expectEqual(null, keys.translate(.{ .kind = keys.kind.text, .button_or_mods = 2, .text = "a", .held = 0 }));
}

test "modifiers held at a window message reach the page's events" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes =
        \\<button id="b" type="button" style="display:block;width:200px;height:30px;background:#ccc">go</button><script>
        \\["mousemove", "mousedown", "mouseup", "click", "auxclick", "wheel", "keydown", "keyup"].forEach(function (type) {
        \\  document.addEventListener(type, function (ev) {
        \\    console.log(type + (ev.key ? " " + ev.key + " " + ev.code : "") + (ev.shiftKey ? " shift" : "") + (ev.ctrlKey ? " ctrl" : "") + (ev.altKey ? " alt" : "") + (ev.metaKey ? " meta" : ""));
        \\  });
        \\});
        \\</script>
    }}, "/");
    defer fixture.close();
    const at = (try fixture.press("b")).at;
    const Case = struct { keys.HostInput, []const u8 };
    for ([_]Case{
        .{ .{ .kind = keys.kind.move, .at = at, .held = 2 }, "mousemove ctrl\n" },
        .{ .{ .kind = keys.kind.down, .at = at, .button_or_mods = 1, .held = 2 }, "mousedown ctrl\n" },
        .{ .{ .kind = keys.kind.up, .at = at, .button_or_mods = 1, .held = 2 | 1 }, "mouseup shift ctrl\nclick shift ctrl\n" },
        .{ .{ .kind = keys.kind.down, .at = at, .button_or_mods = 3, .held = 4 }, "mousedown alt\n" },
        .{ .{ .kind = keys.kind.up, .at = at, .button_or_mods = 3, .held = 8 }, "mouseup meta\nauxclick meta\n" },
        .{ .{ .kind = keys.kind.wheel, .at = at, .notches = -1, .held = 1 }, "wheel shift\n" },
        .{ .{ .kind = keys.kind.down, .at = at, .button_or_mods = 1, .held = 0 }, "mousedown\n" },
        .{ .{ .kind = keys.kind.up, .at = at, .button_or_mods = 1, .held = 0 }, "mouseup\nclick\n" },
        // Windows gives no character for these.
        .{ .{ .kind = keys.kind.key_down, .vk = 'A', .button_or_mods = 2, .held = 2 }, "keydown a KeyA ctrl\n" },
        .{ .{ .kind = keys.kind.key_up, .vk = 'A', .button_or_mods = 2, .held = 2 }, "keyup a KeyA ctrl\n" },
        .{ .{ .kind = keys.kind.key_down, .vk = 'Z', .button_or_mods = 1 | 4, .held = 1 | 4 }, "keydown Z KeyZ shift alt\n" },
        .{ .{ .kind = keys.kind.key_up, .vk = 'Z', .button_or_mods = 4, .held = 4 }, "keyup z KeyZ alt\n" },
        .{ .{ .kind = keys.kind.key_down, .vk = '9', .button_or_mods = 2, .held = 2 }, "keydown 9 Digit9 ctrl\n" },
        // What Shift makes of a digit depends on the keyboard layout.
        .{ .{ .kind = keys.kind.key_down, .vk = '1', .button_or_mods = 1 | 2, .held = 1 | 2 }, "keydown Unidentified  shift ctrl\n" },
        // AltGr can type a character, which then counts.
        .{ .{ .kind = keys.kind.key_down, .vk = 'Q', .button_or_mods = 2 | 4, .held = 2 | 4, .character = .fromUtf16('@') }, "keydown @ Digit2 ctrl alt\n" },
    }) |case| {
        try fixture.now(keys.translate(case[0]).?);
        try fixture.expectConsole(case[1]);
    }
}

test "window input is labelled by its tag and never as a person's" {
    try testing.expectEqualStrings("os-injected-input", keys.originLabel(true));
    try testing.expectEqualStrings("untagged-window-input", keys.originLabel(false));
}

test "a frame has the blue, green, red and opaque bytes that Windows paints" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = "<body style=\"margin:0\"><div style=\"width:480px;height:360px;background:#123456\"></div>" }}, "/");
    defer fixture.close();
    const pixels = try fixture.render();
    defer testing.allocator.free(pixels);
    try testing.expectEqual(gate.Pixel{ 0x56, 0x34, 0x12, 0xff }, pixels[100 * 480 + 100]);
}

test "pointer, keyboard and agent leave the same document and pixels" {
    var reference: ?struct { document: [64]u8, pixels: []gate.Pixel } = null;
    defer if (reference) |kept| testing.allocator.free(kept.pixels);
    for ([_]enum { pointer, keyboard, agent }{ .pointer, .keyboard, .agent }) |route| {
        var fixture: Fixture = try .open("/start");
        defer fixture.close();
        const typed = "caf\u{e9} +1";
        switch (route) {
            .pointer, .keyboard => {
                if (route == .pointer) try fixture.click("q") else try fixture.tap(9, "", .{});
                try fixture.focused("q");
                var characters = (try std.unicode.Utf8View.init(typed)).iterator();
                while (characters.nextCodepointSlice()) |character| try fixture.tap(0xe7, character, .{});
                if (route == .pointer) try fixture.click("gift") else {
                    try fixture.tap(9, "", .{});
                    try fixture.tap(9, "", .{});
                    try fixture.focused("gift");
                    try fixture.tap(' ', " ", .{});
                }
            },
            .agent => {
                const doc = fixture.session.engine.dom();
                const plan = try fixture.session.stamp();
                const result = try fixture.agent(
                    "{{\"method\":\"act\",\"params\":{{\"documentId\":\"doc-{d}\",\"revision\":{d},\"nodeId\":{d},\"action\":\"type\",\"text\":\"{s}\"}}}}",
                    .{ plan.document, plan.revision, doc.getElementById("q").?, typed },
                    true,
                );
                try testing.expectEqual(null, result.refusal);
                try testing.expectEqual(null, (try fixture.act(try fixture.session.stamp(), doc.getElementById("gift").?)).refusal);
            },
        }
        const document = try fixture.session.documentSha256();
        const pixels = try fixture.session.render();
        if (reference) |kept| {
            defer testing.allocator.free(pixels);
            try testing.expectEqualStrings(&kept.document, &document);
            try testing.expectEqualSlices(gate.Pixel, kept.pixels, pixels);
        } else reference = .{ .document = document, .pixels = pixels };
    }
}

test "an agent action on a control that was swapped for a look-alike is refused" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const engine = fixture.session.engine;
    const plan = try fixture.session.stamp();
    const old = engine.dom().getElementById("buy1").?;
    const old_box = (try engine.elementRectById("buy1")).?;
    try fixture.click("refresh");
    const new = engine.dom().getElementById("buy2").?;
    try testing.expectEqualDeep(old_box, (try engine.elementRectById("buy2")).?);

    const before = try fixture.session.documentSha256();
    engine.clearConsole();
    try testing.expectEqualStrings("stale_revision", (try fixture.act(plan, old)).refusal orelse "none");
    try testing.expectEqualStrings("stale_revision", (try fixture.act(plan, new)).refusal orelse "none");
    try testing.expectEqual(@as(usize, 0), engine.consoleRing().len());
    try testing.expectEqualStrings(&before, &try fixture.session.documentSha256());

    const seen = try fixture.agent("{{\"method\":\"observe\"}}", .{}, true);
    defer testing.allocator.free(seen.page.?);
    try testing.expectEqual(null, (try fixture.act(try fixture.session.stamp(), new)).refusal);
    try fixture.expectText("bought", "Bought 1");
    try testing.expectEqualStrings("offer 2 got pointerdown", engine.consoleRing().get(0).?.message);
}

test "nothing is applied or observed for an agent while the frame is not visible" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const plan = try fixture.session.stamp();
    const node = fixture.session.engine.dom().getElementById("buy1").?;
    try testing.expectEqualStrings("frame_not_visible", (try fixture.agent(Fixture.act_format, .{ plan.document, plan.revision, node }, false)).refusal orelse "none");
    const hidden = try fixture.agent("{{\"method\":\"observe\"}}", .{}, false);
    try testing.expectEqualStrings("frame_not_visible", hidden.refusal orelse "none");
    try testing.expectEqual(null, hidden.page);
    try fixture.expectText("bought", "Bought 0");
    for ([_][]const u8{ "", "[]", "{\"method\":\"reload\"}", "{\"method\":\"observe\",\"x\":1}" }) |line|
        try testing.expectEqualStrings("invalid_command", (try fixture.session.agent(line, true)).refusal orelse "none");
}

test "window input for a frame that is no longer the page is refused" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const first = try fixture.session.stamp();
    const buy = try fixture.press("buy1");
    try fixture.expect("stale_frame", null, .{ .pointer_down = buy });
    try fixture.click("refresh");
    try fixture.expect("stale_frame", first, .{ .pointer_down = buy });
    try fixture.expect("not_pressed", first, .{ .pointer_up = buy });
    try fixture.expect("stale_frame", first, .{ .move = .{ .at = buy.at } });
    try fixture.expect("stale_frame", first, .{ .key_down = .{ .vk = 9 } });
    try fixture.expect("not_pressed", first, .{ .key_up = .{ .vk = 9 } });
    var resized = try fixture.session.stamp();
    resized.width += 1;
    try fixture.expect("stale_frame", resized, .{ .pointer_down = buy });
    try fixture.expectText("bought", "Bought 0");
}

test "a refused key press takes its character with it" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    try fixture.click("q");
    const seen = try fixture.session.stamp();
    const a: keys.Key = .{ .vk = 'A', .character = .fromUtf16('a') };
    try fixture.tap('A', "a", .{});
    // Made before the first letter was on screen.
    try fixture.expect("stale_frame", seen, .{ .key_down = a });
    try fixture.expect("stale_frame", seen, .{ .text = a.character });
    try fixture.expect("not_pressed", seen, .{ .key_up = a });
    const doc = fixture.session.engine.dom();
    try testing.expectEqualStrings("a", doc.get(doc.getElementById("q").?).?.form_state.value.?);
}

test "a release does nothing once the agent changed the page under the press" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const doc = fixture.session.engine.dom();
    const buy = try fixture.press("buy1");
    try fixture.now(.{ .pointer_down = buy });
    try testing.expectEqual(null, (try fixture.act(try fixture.session.stamp(), doc.getElementById("refresh").?)).refusal);
    fixture.session.engine.clearConsole();
    // Even though the new page may be on screen by now.
    try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .pointer_up = buy });
    try testing.expectEqual(@as(usize, 0), fixture.session.engine.consoleRing().len());
    try fixture.expectText("bought", "Bought 0");

    // Space held on a button is forgotten the same way.
    try fixture.tap(9, "", .{ .shift = true });
    try fixture.focused("buy2");
    const space: keys.Key = .{ .vk = ' ', .character = .fromUtf16(' ') };
    try fixture.now(.{ .key_down = space });
    try testing.expectEqual(null, (try fixture.act(try fixture.session.stamp(), doc.getElementById("note").?)).refusal);
    try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_up = space });
    try fixture.expectText("bought", "Bought 0");
    try fixture.click("buy2");
    try fixture.expectText("bought", "Bought 1");
}

test "submit, link and return load loopback pages once each" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const session = &fixture.session;
    const plan = try session.stamp();
    const loaded = try session.documentSha256();
    try fixture.click("q");
    var characters = (try std.unicode.Utf8View.init("caf\u{e9} +1")).iterator();
    while (characters.nextCodepointSlice()) |character| try fixture.tap(0xe7, character, .{});
    try fixture.tap(13, "", .{});
    try fixture.arrive();
    try testing.expectEqual(null, session.navigation_error);
    try testing.expectStringEndsWith(session.engine.currentUrl(), server_mod.results_target);
    try fixture.click("back");
    try testing.expectEqualStrings(&loaded, &try session.documentSha256());
    // The same address and layout, but a different document.
    try testing.expectEqualStrings("stale_document", (try fixture.act(plan, session.engine.dom().getElementById("buy1").?)).refusal orelse "none");
    try fixture.follow("help");
    try testing.expectStringEndsWith(session.engine.currentUrl(), server_mod.help_target);
    try fixture.tap(keys.vk.left, "", .{ .alt = true });
    try testing.expectEqualStrings(&loaded, &try session.documentSha256());
    try testing.expect(fixture.server.exact(&.{ "/start", server_mod.results_target, server_mod.help_target }));
    try testing.expect(!fixture.server.exact(&.{ "/start", server_mod.results_target }));
}

test "a page that cannot be loaded leaves the current one in place" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const session = &fixture.session;
    const doc = session.engine.dom();
    const link = doc.getElementById("help").?;
    // Nothing listens there.
    try doc.setAttribute(link, "href", "http://127.0.0.1:1/");
    const before = session.engine.documentId();
    try fixture.follow("help");
    try testing.expectEqual(error.ConnectionRefused, session.navigation_error orelse error.None);
    try testing.expectEqual(before, session.engine.documentId());
    // It is told once.
    try session.tick();
    try testing.expectEqual(null, session.navigation_error);
    // A fragment stays in the document and fetches nothing.
    try doc.setAttribute(link, "href", "#bought");
    try fixture.follow("help");
    try testing.expectEqual(null, session.navigation_error);
    try testing.expectEqual(before, session.engine.documentId());
    try testing.expect(fixture.server.exact(&.{"/start"}));
}

test "resizing keeps one client pixel per page pixel" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const before = try fixture.press("note");
    const old = try fixture.session.stamp();
    try fixture.session.resize(620, 400);
    const pixels = try fixture.session.render();
    defer testing.allocator.free(pixels);
    try testing.expectEqual(@as(usize, 620 * 400), pixels.len);
    const after = try fixture.press("note");
    try testing.expectEqual(before.at.x + 140, after.at.x);
    try fixture.expect("stale_frame", old, .{ .pointer_down = before });
    try fixture.click("note");
    try fixture.expectText("note", "Done");
    try testing.expectError(error.InvalidViewport, fixture.session.resize(0, 400));
}

test "a window larger than the largest page keeps working" {
    var fixture: Fixture = try .open("/start");
    defer fixture.close();
    const failed: ?anyerror = if (fixture.session.resize(5120, 300)) |_| null else |err| err;
    try testing.expectEqual(null, failed);
    const now = try fixture.session.stamp();
    try testing.expectEqual(4096, now.width);
    try testing.expectEqual(300, now.height);
    try fixture.click("refresh");
    try testing.expect(fixture.session.engine.dom().getElementById("buy2") != null);
}

test "page timers run on elapsed time" {
    var fixture: Fixture = try .open("/later");
    defer fixture.close();
    try fixture.click("start");
    try fixture.pass(50);
    try fixture.expectText("state", "Waiting");
    try fixture.pass(1450);
    try fixture.expectText("state", "Changed");
}

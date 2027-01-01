//! The parts of the browser that know neither pages nor windows.
const std = @import("std");
const session_mod = @import("session");
const keys = session_mod.keys;
const keymap = session_mod.keymap;
const omnibox = session_mod.omnibox;
const shortcuts = session_mod.shortcuts;
const view = session_mod.view;
const vk = keys.vk;

const testing = std.testing;

fn typed(character: u8) keys.Event {
    return .{ .text = keys.Character.from(&.{character}).? };
}

test "the queue keeps every key and click in order, however many there are" {
    var queue: session_mod.queue.Queue = .init(testing.allocator);
    defer queue.deinit();
    for (0..5000) |i| {
        const letter: u8 = 'a' + @as(u8, @intCast(i % 26));
        const key: keys.Key = .{ .vk = std.ascii.toUpper(letter), .character = keys.Character.from(&.{letter}).? };
        try queue.put(.{ .key_down = key });
        try queue.put(typed(letter));
        try queue.put(.{ .move = .{ .at = .{ .x = @intCast(i), .y = 0 } } });
        try queue.put(.{ .key_up = key });
    }
    var events = queue.take();
    defer events.deinit(testing.allocator);
    try testing.expectEqual(20_000, events.items.len);
    for (0..5000) |i| {
        const letter: u8 = 'a' + @as(u8, @intCast(i % 26));
        try testing.expectEqual(std.ascii.toUpper(letter), events.items[4 * i].key_down.vk);
        try testing.expectEqualStrings(&.{letter}, events.items[4 * i + 1].text.slice());
        try testing.expectEqual(std.ascii.toUpper(letter), events.items[4 * i + 3].key_up.vk);
    }
    try testing.expectEqual(0, queue.take().items.len);
}

test "a full queue takes in what ends a stuck page and every release, and no more" {
    const Queue = session_mod.queue.Queue;
    var queue: Queue = .init(testing.allocator);
    defer queue.deinit();
    const press: keys.Press = .{ .at = .{ .x = 1, .y = 1 }, .button = .left };
    try queue.put(.{ .pointer_down = press });
    while (queue.events.items.len < Queue.capacity) try queue.put(.{ .key_down = .{ .vk = 'A' } });
    for ([_]keys.Event{ .{ .key_down = .{ .vk = 'B' } }, .{ .key_up = .{ .vk = 'B' } }, typed('b'), .{ .pointer_down = press }, .{ .move = .{ .at = press.at } } }) |event|
        try testing.expectError(error.Full, queue.put(event));
    const escape: keys.Event = .{ .key_down = .{ .vk = vk.escape } };
    try queue.putUrgent(escape);
    for (0..Queue.max) |_| queue.putUrgent(escape) catch break else return error.NoBound;
    for ([_]keys.Event{ .{ .key_up = .{ .vk = 'A' } }, .{ .key_up = .{ .vk = vk.escape } }, .{ .pointer_up = press } }) |event| {
        try queue.put(event);
        // Once for each press.
        try testing.expectError(error.Full, queue.put(event));
    }
    try testing.expect(queue.events.items.len <= Queue.max);
    var events = queue.take();
    defer events.deinit(testing.allocator);
    try testing.expectEqual(press.button, events.items[events.items.len - 1].pointer_up.button);
    try queue.put(.{ .key_down = .{ .vk = 'B' } });
}

test "the window waits for room once and not with what is urgent" {
    const Queue = session_mod.queue.Queue;
    const Intake = session_mod.queue.Intake;
    const key: keys.Event = .{ .key_down = .{ .vk = 'A' } };
    var intake: Intake = .init(testing.allocator, testing.io);
    defer intake.deinit();
    while (intake.queue.events.items.len < Queue.capacity) intake.give(key, false);
    intake.patience_ms = 30_000;
    intake.give(.{ .key_down = .{ .vk = vk.escape } }, true);
    try testing.expectEqual(Queue.capacity + 1, intake.queue.events.items.len);
    // What the browser takes meanwhile makes room for the key that waits.
    const thread = try std.Thread.spawn(.{}, takeWhenStuck, .{&intake});
    intake.give(key, false);
    thread.join();
    try testing.expectEqual(1, intake.queue.events.items.len);

    while (intake.queue.events.items.len < Queue.capacity) intake.give(key, false);
    intake.patience_ms = 1;
    intake.give(key, false);
    // From here on nothing waits.
    intake.patience_ms = 10_000;
    const began = std.Io.Timestamp.now(testing.io, .awake);
    intake.give(key, false);
    intake.give(typed('a'), false);
    try testing.expect(began.untilNow(testing.io, .awake).toMilliseconds() < 10_000);
    var taken = intake.take();
    defer taken.events.deinit(testing.allocator);
    try testing.expectEqual(2, taken.refused);
    try testing.expectEqual(Queue.capacity, taken.events.items.len);
    try testing.expectEqual(0, intake.take().refused);
}

fn takeWhenStuck(intake: *session_mod.queue.Intake) void {
    for (0..10_000) |_| {
        intake.lock.lockUncancelable(testing.io);
        const is_stuck = intake.is_stuck;
        intake.lock.unlock(testing.io);
        if (is_stuck) break;
        std.Io.sleep(testing.io, .fromMilliseconds(1), .awake) catch return;
    }
    var taken = intake.take();
    taken.events.deinit(testing.allocator);
}

test "only moves and turns of the wheel in a row become one" {
    var queue: session_mod.queue.Queue = .init(testing.allocator);
    defer queue.deinit();
    const press: keys.Press = .{ .at = .{ .x = 5, .y = 5 }, .button = .left };
    for ([_]keys.Event{
        .{ .move = .{ .at = .{ .x = 1, .y = 1 } } },
        .{ .move = .{ .at = .{ .x = 5, .y = 5 } } },
        .{ .pointer_down = press },
        .{ .move = .{ .at = .{ .x = 9, .y = 5 } } },
        .{ .pointer_up = press },
        .{ .wheel = .{ .at = press.at, .notches = -1 } },
        .{ .wheel = .{ .at = press.at, .notches = -0.5 } },
        .{ .wheel = .{ .at = press.at, .notches = -1, .modifiers = .{ .ctrl = true } } },
        .{ .wheel = .{ .at = press.at, .exact = .{ 0, 3 } } },
        .{ .wheel = .{ .at = press.at, .exact = .{ 1, 4 } } },
    }) |event| try queue.put(event);
    var events = queue.take();
    defer events.deinit(testing.allocator);
    const items = events.items;
    try testing.expectEqual(7, items.len);
    try testing.expectEqual(5, items[0].move.at.x);
    try testing.expectEqual(9, items[2].move.at.x);
    try testing.expectEqual(-1.5, items[4].wheel.notches);
    try testing.expect(items[5].wheel.modifiers.ctrl);
    try testing.expectEqual([2]f32{ 1, 7 }, items[6].wheel.exact.?);
}

const Name = struct {
    text: []u8,

    fn of(text: []const u8) !Name {
        return .{ .text = try testing.allocator.dupe(u8, text) };
    }

    pub fn deinit(self: *Name, gpa: std.mem.Allocator) void {
        gpa.free(self.text);
    }
};
const Tabs = session_mod.tabs.Tabs(u8, Name);

fn expectTabs(tabs: *const Tabs, order: []const u8, shown: ?u8) !void {
    var got: [16]u8 = undefined;
    for (tabs.items.items, 0..) |tab, i| got[i] = tab.*;
    try testing.expectEqualStrings(order, got[0..tabs.items.items.len]);
    try testing.expectEqual(shown, if (tabs.current()) |tab| tab.* else null);
}

test "tabs open, close, come back and take turns" {
    var tabs: Tabs = .init(testing.allocator);
    defer tabs.deinit();
    var letters = "abcd".*;
    try tabs.insert(0, &letters[0], false);
    try expectTabs(&tabs, "a", 'a');
    try tabs.insert(9, &letters[1], true);
    try expectTabs(&tabs, "ab", 'b');
    // One in the background does not change what is on display.
    try tabs.insert(1, &letters[2], false);
    try expectTabs(&tabs, "acb", 'b');
    try tabs.insert(3, &letters[3], false);
    try expectTabs(&tabs, "acbd", 'b');

    try testing.expect(tabs.step(true));
    try testing.expect(tabs.step(true));
    try expectTabs(&tabs, "acbd", 'a');
    try testing.expect(tabs.step(false));
    try expectTabs(&tabs, "acbd", 'd');
    try testing.expect(!tabs.show(4));
    try testing.expect(!tabs.show(3));
    try testing.expect(tabs.show(1));

    // The next one takes the place of the one that was shown, and the last one's place the one before.
    try testing.expectEqual('c', tabs.remove(1, try .of("c")).*);
    try expectTabs(&tabs, "abd", 'b');
    try testing.expect(tabs.show(2));
    try testing.expectEqual('d', tabs.remove(2, try .of("d")).*);
    try expectTabs(&tabs, "ab", 'b');
    try testing.expectEqual('a', tabs.remove(0, null).*);
    try expectTabs(&tabs, "b", 'b');

    // The last one closed comes back first.
    for ([_]struct { usize, []const u8 }{ .{ 2, "d" }, .{ 1, "c" } }) |wanted| {
        var closed = tabs.takeClosed().?;
        defer closed.saved.deinit(testing.allocator);
        try testing.expectEqual(wanted[0], closed.index);
        try testing.expectEqualStrings(wanted[1], closed.saved.text);
    }
    try testing.expectEqual(null, tabs.takeClosed());
    _ = tabs.remove(0, null);
    try expectTabs(&tabs, "", null);
    try testing.expect(!tabs.step(true));
}

test "only so many closed tabs are kept, the last ones" {
    var tabs: Tabs = .init(testing.allocator);
    defer tabs.deinit();
    var letter: u8 = 'a';
    for (0..session_mod.tabs.max_closed + 3) |i| {
        try tabs.insert(0, &letter, true);
        var buffer: [8]u8 = undefined;
        _ = tabs.remove(0, try .of(try std.fmt.bufPrint(&buffer, "{d}", .{i})));
    }
    try testing.expectEqual(session_mod.tabs.max_closed, tabs.closed.items.len);
    try testing.expectEqualStrings("3", tabs.closed.items[0].saved.text);
}

test "what is typed is an address or a search" {
    for ([_][2][]const u8{
        .{ "example.com", "https://example.com/" },
        .{ "  Example.com/a b  ", omnibox.search_prefix ++ "Example.com%2Fa+b" },
        .{ "example.com/a?b=c#d", "https://example.com/a?b=c#d" },
        .{ "http://example.com", "http://example.com/" },
        .{ "HTTPS://example.com/", "https://example.com/" },
        .{ "xn--bcher-kva.de", "https://xn--bcher-kva.de/" },
        .{ "bücher.de", omnibox.search_prefix ++ "b%C3%BCcher.de" },
        .{ "localhost", "http://localhost/" },
        .{ "localhost:8080/x", "http://localhost:8080/x" },
        .{ "nas:8080", "http://nas:8080/" },
        .{ "127.0.0.1:3000", "http://127.0.0.1:3000/" },
        .{ "192.168.1.1", "http://192.168.1.1/" },
        .{ "[::1]:8080", "http://[::1]:8080/" },
        .{ "printer.local", "http://printer.local/" },
        .{ "about:newtab", "about:newtab" },
        .{ "data:text/plain,a", "data:text/plain,a" },
        .{ "zig", omnibox.search_prefix ++ "zig" },
        .{ "zig comptime", omnibox.search_prefix ++ "zig+comptime" },
        .{ "what is 1.5", omnibox.search_prefix ++ "what+is+1.5" },
        .{ "1.5", omnibox.search_prefix ++ "1.5" },
        .{ "build.zig?", omnibox.search_prefix ++ "build.zig%3F" },
        .{ "a+b&c=d", omnibox.search_prefix ++ "a%2Bb%26c%3Dd" },
        .{ "café", omnibox.search_prefix ++ "caf%C3%A9" },
        .{ "me@example.com", omnibox.search_prefix ++ "me%40example.com" },
        .{ "note: this", omnibox.search_prefix ++ "note%3A+this" },
        .{ "javascript:alert(1)", omnibox.search_prefix ++ "javascript%3Aalert%281%29" },
        .{ "/no/such/file", omnibox.search_prefix ++ "%2Fno%2Fsuch%2Ffile" },
        .{ "src", omnibox.search_prefix ++ "src" },
    }) |case| {
        const url = try omnibox.destination(testing.allocator, testing.io, case[0]);
        defer testing.allocator.free(url);
        testing.expectEqualStrings(case[1], url) catch |err| {
            std.debug.print("typed: {s}\n", .{case[0]});
            return err;
        };
    }
    try testing.expectError(error.InvalidUrl, omnibox.destination(testing.allocator, testing.io, " \t"));
}

test "an address shows which server it is of" {
    for ([_]struct { []const u8, omnibox.Parts }{
        .{ "https://example.com/", .{ .server = "example.com", .rest = "" } },
        .{ "https://example.com/a?b", .{ .server = "example.com", .rest = "/a?b" } },
        .{ "http://example.com:81/", .{ .note = "Not secure", .server = "example.com:81", .rest = "" } },
        // Nothing before the server may be taken for it.
        .{ "https://bank.com@evil.org/x", .{ .server = "evil.org", .rest = "/x" } },
        .{ "https://evil.org/@bank.com", .{ .server = "evil.org", .rest = "/@bank.com" } },
        .{ "https://evil.org?bank.com/", .{ .server = "evil.org", .rest = "?bank.com/" } },
        .{ "file:///tmp/a.html", .{ .note = "File", .server = "", .rest = "/tmp/a.html" } },
        .{ "data:text/html,https", .{ .server = "", .rest = "data:text/html,https" } },
        .{ omnibox.start_page, .{ .server = "", .rest = "" } },
    }) |case| try testing.expectEqualDeep(case[1], omnibox.partsOf(case[0]));
}

test "the pages of the browser itself take no markup from an address" {
    const html = try session_mod.pages.failure(testing.allocator, "https://a.example/<script>alert(1)</script>&\"\xff", error.ConnectionRefused);
    defer testing.allocator.free(html);
    try testing.expect(std.mem.indexOf(u8, html, "<script") == null);
    try testing.expect(std.mem.indexOf(u8, html, "&lt;script&gt;alert(1)&lt;/script&gt;&amp;&quot;\u{fffd}") != null);
}

test "points and sizes follow the scale of the screen and the zoom" {
    const plain: view.View = .{ .size = .{ .width = 1280, .height = 860 }, .max = 4096 };
    try testing.expectEqualDeep(view.Box{ .x = 0, .y = 78, .width = 1280, .height = 782 }, plain.page());
    try testing.expectEqualDeep(view.Size{ .width = 1280, .height = 782 }, plain.layoutSize(plain.page(), 1));
    try testing.expectEqualDeep(keys.Point{ .x = 10, .y = 0 }, plain.toPage(.{ .x = 10, .y = 78 }, 1));

    // The same window on a screen with twice the pixels has the same page.
    const sharp: view.View = .{ .size = .{ .width = 2560, .height = 1720 }, .scale = 2, .max = 4096 };
    try testing.expectEqualDeep(view.Size{ .width = 1280, .height = 782 }, sharp.layoutSize(sharp.page(), 1));
    try testing.expectEqualDeep(keys.Point{ .x = 10, .y = 0 }, sharp.toPage(.{ .x = 21, .y = 157 }, 1));
    try testing.expectEqualDeep(keys.Point{ .x = 5, .y = 20 }, sharp.toBar(.{ .x = 10, .y = 40 }));

    const fractional: view.View = .{ .size = .{ .width = 1920, .height = 1290 }, .scale = 1.5, .max = 4096 };
    try testing.expectEqualDeep(view.Size{ .width = 1280, .height = 782 }, fractional.layoutSize(fractional.page(), 1));
    // Every pixel of the page belongs to a place in the page.
    for ([_]f32{ 1, 1.25, 1.5, 1.75, 2, 3 }) |scale| for ([_]f32{ 0.25, 0.67, 1, 1.1, 5 }) |zoom| {
        const one: view.View = .{ .size = .{ .width = 1003, .height = 701 }, .scale = scale, .max = 4096 };
        const box = one.page();
        const size = one.layoutSize(box, zoom);
        const first = one.toPage(.{ .x = 0, .y = @intCast(box.y) }, zoom);
        const last = one.toPage(.{ .x = @intCast(box.width - 1), .y = @intCast(box.y + box.height - 1) }, zoom);
        try testing.expectEqualDeep(keys.Point{ .x = 0, .y = 0 }, first);
        try testing.expect(last.x < size.width and last.y < size.height);
        try testing.expect(@as(f32, @floatFromInt(size.width)) * scale * zoom >= @as(f32, @floatFromInt(box.width)) - 0.1);
    };
    // Above the page is not in it, also by less than one CSS pixel.
    try testing.expect(sharp.toPage(.{ .x = 0, .y = 155 }, 1).y < 0);

    // A window too small for the bar still has a page, and a huge one no more than the engine takes.
    const tiny: view.View = .{ .size = .{ .width = 1, .height = 1 }, .scale = 2, .max = 4096 };
    try testing.expectEqual(1, tiny.page().height);
    const huge: view.View = .{ .size = .{ .width = 7680, .height = 4320 }, .max = 4096 };
    try testing.expectEqual(4096, huge.layoutSize(huge.page(), 1).width);
    try testing.expectEqual(4096, huge.layoutSize(huge.page(), 0.25).width);
}

test "zoom goes in steps between its ends" {
    var zoom: f32 = 1;
    zoom = view.zoomed(zoom, true);
    try testing.expectEqual(1.1, zoom);
    zoom = view.zoomed(view.zoomed(zoom, false), false);
    try testing.expectEqual(0.9, zoom);
    for (0..30) |_| zoom = view.zoomed(zoom, false);
    try testing.expectEqual(view.min_zoom, zoom);
    for (0..30) |_| zoom = view.zoomed(zoom, true);
    try testing.expectEqual(view.max_zoom, zoom);
}

test "the thumb of the scroll bar is where the page is" {
    const v: view.View = .{ .size = .{ .width = 800, .height = 578 }, .max = 4096 };
    try testing.expectEqual(null, v.thumb(500, 500, 0));
    const top = v.thumb(2000, 500, 0).?;
    try testing.expectEqualDeep(view.Box{ .x = 788, .y = 78, .width = 12, .height = 125 }, top);
    const end = v.thumb(2000, 500, 1500).?;
    try testing.expectEqual(578, end.y + end.height);
    // Dragged all the way down, the page is at its end.
    try testing.expectEqual(1500, v.dragged(2000, 500, @intCast(end.y - top.y)));
}

test "every system has the same shortcuts, with Command on a Mac" {
    const Case = struct { u8, keys.Modifiers, ?shortcuts.Action };
    const ctrl: keys.Modifiers = .{ .ctrl = true };
    const cmd: keys.Modifiers = .{ .meta = true };
    for ([_]Case{
        .{ 'T', ctrl, .new_tab },
        .{ 'T', .{ .ctrl = true, .shift = true }, .reopen_tab },
        .{ 'W', ctrl, .close_tab },
        .{ 'L', ctrl, .address },
        .{ 'D', .{ .alt = true }, .address },
        .{ 'F', ctrl, .find },
        .{ 'R', ctrl, .reload },
        .{ vk.f5, .{}, .reload },
        .{ '1', ctrl, .{ .tab = 0 } },
        .{ '8', ctrl, .{ .tab = 7 } },
        .{ '9', ctrl, .last_tab },
        .{ '0', ctrl, .zoom_reset },
        .{ vk.plus, ctrl, .zoom_in },
        .{ vk.plus, .{ .ctrl = true, .shift = true }, .zoom_in },
        .{ vk.minus, ctrl, .zoom_out },
        .{ vk.numpad_add, ctrl, .zoom_in },
        .{ vk.tab, ctrl, .next_tab },
        .{ vk.tab, .{ .ctrl = true, .shift = true }, .previous_tab },
        .{ vk.left, .{ .alt = true }, .back },
        .{ vk.right, .{ .alt = true }, .forward },
        .{ vk.browser_back, .{}, .back },
        // What belongs to the page: copying, AltGr, plain keys, and the shortcuts of a Mac.
        .{ 'C', ctrl, null },
        .{ 'T', .{ .ctrl = true, .alt = true }, null },
        .{ 'T', .{}, null },
        .{ 'T', cmd, null },
        .{ vk.tab, .{}, null },
        .{ vk.left, .{}, null },
        .{ vk.bracket_left, ctrl, null },
    }) |case| try testing.expectEqualDeep(case[2], shortcuts.of(.{ .vk = case[0], .modifiers = case[1] }, false));
    for ([_]Case{
        .{ 'T', cmd, .new_tab },
        .{ 'T', .{ .meta = true, .shift = true }, .reopen_tab },
        .{ vk.bracket_left, cmd, .back },
        .{ vk.bracket_right, cmd, .forward },
        .{ '3', cmd, .{ .tab = 2 } },
        .{ vk.tab, ctrl, .next_tab },
        .{ vk.f5, .{}, .reload },
        .{ 'T', ctrl, null },
        // It moves by words in a text.
        .{ vk.left, .{ .alt = true }, null },
        .{ 'D', .{ .alt = true }, null },
    }) |case| try testing.expectEqualDeep(case[2], shortcuts.of(.{ .vk = case[0], .modifiers = case[1] }, true));
}

test "keys of Linux and of a Mac are those that Windows numbers" {
    // A symbol of the layout, and the place of the key.
    for ([_]struct { u32, u32, ?u8 }{
        .{ 'a', 30, 'A' },
        .{ 'A', 30, 'A' },
        // On a French keyboard the key at the place of Q types an a.
        .{ 'a', 16, 'A' },
        .{ '1', 2, '1' },
        .{ '&', 2, '1' },
        // A layout without Latin letters: the place counts.
        .{ 0x6c6, 30, 'A' },
        .{ 0xff0d, 28, vk.enter },
        .{ 0xff1b, 1, vk.escape },
        .{ 0xff09, 15, vk.tab },
        .{ 0xfe20, 15, vk.tab },
        .{ 0xff51, 105, vk.left },
        .{ 0xffbe, 59, vk.f1 },
        .{ 0xffe3, 29, vk.control },
        .{ '+', 13, vk.plus },
        .{ '-', 12, vk.minus },
        .{ ' ', 57, vk.space },
        // A keyboard on the screen, whose first key is where Escape is.
        .{ '1', 1, '1' },
        .{ '.', 1, vk.character },
        .{ 0x1000416, 14, vk.character },
    }) |case| try testing.expectEqual(case[2], keymap.fromLinux(case[0], case[1]));
    for ([_]struct { u32, ?u8 }{
        .{ 0, 'A' },           .{ 13, 'W' },      .{ 17, 'T' },       .{ 18, '1' },
        .{ 36, vk.enter },     .{ 48, vk.tab },   .{ 49, vk.space },  .{ 53, vk.escape },
        .{ 51, vk.backspace }, .{ 123, vk.left }, .{ 124, vk.right }, .{ 33, vk.bracket_left },
        .{ 24, vk.plus },      .{ 27, vk.minus }, .{ 9999, null },
    }) |case| try testing.expectEqual(case[1], keymap.fromMac(case[0]));
}

test "a tab row always has the tab on display" {
    const Row = session_mod.bar.Row;
    try testing.expectEqualDeep(Row{ .first = 0, .count = 3, .width = 220 }, Row.of(1280, 3, 0, false));
    for (1..120) |count| for (0..count) |shown| {
        const row: Row = .of(700, count, shown, true);
        try testing.expect(row.count > 0 and shown >= row.first and shown < row.first + row.count and row.first + row.count <= count);
        try testing.expect(row.width * row.count <= 700);
    };
}

test "a crowded row of loading tabs leaves room for their signs" {
    const bar_mod = session_mod.bar;
    // 20 tabs in 1280 pixels: the signs alone take all of the one on display.
    try testing.expectEqual(61, bar_mod.Row.of(1280, 20, 0, false).width);
    try testing.expectEqual(0, bar_mod.titleWidth(61, true, true));
    try testing.expectEqual(15, bar_mod.titleWidth(61, true, false));
    var bar: bar_mod.Bar = try .init(testing.allocator, .{});
    defer bar.deinit();
    var looks: [120]bar_mod.TabLook = undefined;
    for (&looks, 1..) |*look, number| look.* = .{ .number = number, .title = "A page with a long name", .is_loading = true };
    for ([_]u32{ 1, 300, 1280 }) |width| for ([_]bool{ false, true }) |needs_controls| {
        try bar.showControls(needs_controls);
        for ([_]usize{ 1, 2, 19, 20, 21, 40, looks.len }) |count| {
            try bar.top.engine.setViewport(width, view.bar_height);
            try bar.show(&.{
                .width = width,
                .tabs = looks[0..count],
                .shown = count - 1,
                .url = "",
                .can_back = false,
                .can_forward = false,
                .zoom = 1,
                .is_editing = false,
                .hover = .none,
                .phase = 0,
                .needs_controls = needs_controls,
            });
            var buffer: [32]u8 = undefined;
            const tab = (try bar.top.engine.elementRectById(try std.fmt.bufPrint(&buffer, "tab-{d}", .{count}))).?;
            const cross = (try bar.top.engine.elementRectById(try std.fmt.bufPrint(&buffer, "close_tab-{d}", .{count}))).?;
            // The sign of a page that loads ends 24 pixels into the tab.
            try testing.expect(cross.x >= tab.x + 24 and cross.x + cross.w <= tab.x + tab.w);
            if (width == 1280) try testing.expect(tab.x + tab.w <= @as(f32, if (needs_controls) 1280 - 132 else 1280));
        }
    };
}

test "capitals are found in small letters" {
    var text = "ÄÖÜ Straße ΑΒΓ ПРИВЕТ Ёж Łódź × ÷ \xff\xc3".*;
    session_mod.find.fold(&text);
    try testing.expectEqualStrings("äöü straße αβγ привет ёж łódź × ÷ \xff\xc3", &text);
}

test "the browser of a person says its own name and no other" {
    const user_agent = session_mod.user_agent;
    inline for (.{
        .{ .linux, .x86_64, "(X11; Linux x86_64)" },
        .{ .linux, .aarch64, "(X11; Linux aarch64)" },
        .{ .windows, .x86_64, "(Windows NT 10.0; Win64; x64)" },
        .{ .macos, .aarch64, "(Macintosh; arm64)" },
        .{ .macos, .x86_64, "(Macintosh; x86_64)" },
    }) |case| {
        const text = user_agent.of(case[0], case[1]);
        try testing.expectEqualStrings("Reticle/0.1 " ++ case[2], text);
        for ([_][]const u8{ "Mozilla", "Chrome", "Safari" }) |other| try testing.expect(std.mem.indexOf(u8, text, other) == null);
        try testing.expect(user_agent.isValid(text));
    }
    for ([_][]const u8{ "", " a", "a ", "a\r\nb: c", "caf\u{e9}" }) |text| try testing.expect(!user_agent.isValid(text));
}

test "in compat mode it looks like a desktop browser and still says its own name" {
    const user_agent = session_mod.user_agent;
    inline for (.{
        .{ .linux, .x86_64, "(X11; Linux x86_64)" },
        .{ .linux, .aarch64, "(X11; Linux aarch64)" },
        .{ .windows, .x86_64, "(Windows NT 10.0; Win64; x64)" },
        .{ .macos, .aarch64, "(Macintosh; Intel Mac OS X 10_15_7)" },
    }) |case| {
        const text = user_agent.compatOf(case[0], case[1]);
        try testing.expectEqualStrings("Mozilla/5.0 " ++ case[2] ++ " AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36 Reticle/0.1", text);
        try testing.expect(user_agent.isValid(text));
    }
}

fn answerOf(status: u16, body: []const u8) session_mod.compat.Answer {
    return .{ .url = "https://a.example/", .status = status, .location = null, .content_type = "text/html; charset=utf-8", .body = body };
}

test "an answer that turns the browser away is told from a page" {
    const isRefusal = session_mod.compat.isRefusal;
    for ([_]u16{ 403, 406 }) |status| try testing.expect(isRefusal(&answerOf(status, "")));
    for ([_]u16{ 200, 401, 404, 429, 500, 503 }) |status| try testing.expect(!isRefusal(&answerOf(status, "<p>No")));
    for ([_][]const u8{
        "<noscript><meta http-equiv=refresh content='0;url=/HttpService/retry/enablejs?sei=1'></noscript>",
        "<div>If you're having trouble accessing Google Search, please",
        "<h1>Your <b>Browser</b> is\n  not supported</h1>",
        "<script>var a = 1 < 2;</script><p>UNSUPPORTED BROWSER</p>",
        "<!-- a --><p>1 < 2. Please <a href=x>upgrade your browser</a>",
        "<p>Please update your browser.",
    }) |html| {
        errdefer std.debug.print("{s}\n", .{html});
        try testing.expect(isRefusal(&answerOf(200, html)));
    }
    for ([_][]const u8{
        "",
        "<!doctype html><title>Shop</title><p>Browsers are supported. Update your browser history.",
        "<!--[if lt IE 9]><p>You are using an old browser. Please upgrade your browser.</p><![endif]--><p>News",
        "<script>if (old) alert('Unsupported browser')</script><style>/* browser is not supported */</style><p>News",
        "<noscript>Please update your browser</noscript><p>News",
        "<p data-old='unsupported browser'>News",
        "<script>'unsupported browser'",
        "<!-- unsupported browser",
        "<",
    }) |html| {
        errdefer std.debug.print("{s}\n", .{html});
        try testing.expect(!isRefusal(&answerOf(200, html)));
    }
    var moved = answerOf(302, "");
    moved.location = "/login";
    try testing.expect(!isRefusal(&moved));
    moved.location = "https://www.google.com/httpservice/retry/enablejs?sei=1";
    try testing.expect(isRefusal(&moved));
    var script = answerOf(200, "unsupported browser");
    script.content_type = "text/plain";
    try testing.expect(!isRefusal(&script));
    // Only the start is looked at, however long a page is.
    const long = try testing.allocator.alloc(u8, 1 << 20);
    defer testing.allocator.free(long);
    @memset(long, 'x');
    const end = "<p>unsupported browser";
    @memcpy(long[long.len - end.len ..], end);
    try testing.expect(!isRefusal(&answerOf(200, long)));
}

test "compat mode is for one origin" {
    var compat: session_mod.compat.Compat = .{ .gpa = testing.allocator };
    defer compat.deinit();
    try compat.set("HTTPS://user@A.example:443/path?q#f", true);
    for ([_][]const u8{ "https://a.example", "https://a.example/other", "https://a.example:443/?x" }) |url| try testing.expectEqual(.on, compat.look(url));
    for ([_][]const u8{ "http://a.example/", "https://a.example:8443/", "https://www.a.example/", "https://b.example/?https://a.example/" }) |url| try testing.expectEqual(.off, compat.look(url));
    for ([_][]const u8{ "about:newtab", "file:///a", "data:text/html,a", "https://", "" }) |url| {
        try testing.expectEqual(.none, compat.look(url));
        try compat.set(url, true);
    }
    try testing.expectEqual(1, compat.sites.count());
    try compat.set("https://a.example/", false);
    try testing.expectEqual(.off, compat.look("https://a.example/"));
    for (0..session_mod.compat.max_sites) |i| {
        var buffer: [64]u8 = undefined;
        try compat.set(try std.fmt.bufPrint(&buffer, "https://{d}.example/", .{i}), true);
    }
    try testing.expectEqual(session_mod.compat.max_sites, compat.sites.count());
    try testing.expectEqual(.on, compat.look("https://0.example/"));
}

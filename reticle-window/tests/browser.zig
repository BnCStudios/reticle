//! The whole browser without a window, on a loopback server, driven with the events that a window gives.
const std = @import("std");
const session_mod = @import("session");
const server_mod = @import("server.zig");
const gate = session_mod.gate;
const keys = session_mod.keys;
const shell_mod = session_mod.shell;
const vk = keys.vk;

const testing = std.testing;
const Shell = shell_mod.Shell;
const patience_ms = 30_000;

/// What a window does for the browser, written down.
const Desk = struct {
    title: std.ArrayList(u8) = .empty,
    cursor: shell_mod.Cursor = .arrow,
    controls: std.ArrayList(shell_mod.Control) = .empty,
    clipboard: std.ArrayList(u8) = .empty,
    stirred: std.atomic.Value(u32) = .init(0),

    fn of(ctx: *anyopaque) *Desk {
        return @ptrCast(@alignCast(ctx));
    }
    fn stir(ctx: *anyopaque) void {
        _ = of(ctx).stirred.fetchAdd(1, .monotonic);
    }
    fn setTitle(ctx: *anyopaque, title: []const u8) void {
        of(ctx).title.clearRetainingCapacity();
        of(ctx).title.appendSlice(testing.allocator, title) catch unreachable;
    }
    fn setCursor(ctx: *anyopaque, cursor: shell_mod.Cursor) void {
        of(ctx).cursor = cursor;
    }
    fn control(ctx: *anyopaque, wanted: shell_mod.Control) void {
        of(ctx).controls.append(testing.allocator, wanted) catch unreachable;
    }
    fn isStopped(_: *anyopaque) bool {
        return false;
    }
    fn read(ctx: *anyopaque, allocator: std.mem.Allocator, _: session_mod.InputOrigin) anyerror!?[]u8 {
        return try allocator.dupe(u8, of(ctx).clipboard.items);
    }
    fn write(ctx: *anyopaque, text: []const u8, _: session_mod.InputOrigin) anyerror!void {
        of(ctx).clipboard.clearRetainingCapacity();
        try of(ctx).clipboard.appendSlice(testing.allocator, text);
    }
};

const Fixture = struct {
    server: server_mod.Server,
    desk: Desk,
    network: *session_mod.Network,
    shell: *Shell,
    queue: session_mod.queue.Queue,

    fn open(served: []const server_mod.File, options: struct { scale: f32 = 1, needs_controls: bool = false, is_mac: bool = false, downloads: ?[]const u8 = null, network: @FieldType(session_mod.Session.Options, "network") = .{}, compat: ?*session_mod.compat.Compat = null }) !*Fixture {
        const self = try testing.allocator.create(Fixture);
        errdefer testing.allocator.destroy(self);
        self.desk = .{};
        self.queue = .init(testing.allocator);
        try self.server.start(testing.io, served);
        errdefer self.server.stop();
        self.network = try .create(testing.allocator, testing.io, options.network);
        errdefer self.network.destroy();
        self.shell = try .create(testing.allocator, testing.io, self.network, .{
            .desk = .{ .ctx = &self.desk, .stir = Desk.stir, .setTitle = Desk.setTitle, .setCursor = Desk.setCursor, .control = Desk.control, .isStopped = Desk.isStopped },
            .clipboard = .{ .ctx = &self.desk, .read = Desk.read, .write = Desk.write },
            .size = .{ .width = @intFromFloat(800 * options.scale), .height = @intFromFloat(600 * options.scale) },
            .scale = options.scale,
            .needs_controls = options.needs_controls,
            .is_mac = options.is_mac,
            .downloads = options.downloads,
            .compat = options.compat,
        });
        return self;
    }

    fn close(self: *Fixture) void {
        self.shell.destroy();
        self.network.destroy();
        self.server.stop();
        self.queue.deinit();
        self.desk.title.deinit(testing.allocator);
        self.desk.controls.deinit(testing.allocator);
        self.desk.clipboard.deinit(testing.allocator);
        testing.allocator.destroy(self);
    }

    fn at(self: *Fixture, path: []const u8) ![]u8 {
        return std.fmt.allocPrint(testing.allocator, "http://127.0.0.1:{d}{s}", .{ self.server.port, path });
    }

    fn visit(self: *Fixture, path: []const u8) !void {
        const url = try self.at(path);
        defer testing.allocator.free(url);
        _ = try self.shell.open(url, true, false);
        try self.settle();
    }

    /// Until no page loads and nothing glides.
    fn settle(self: *Fixture) !void {
        const began = std.Io.Timestamp.now(testing.io, .awake);
        while (true) {
            _ = try self.shell.pump();
            var is_busy = false;
            for (self.shell.tabs.items.items) |one| is_busy = is_busy or one.isLoading() or one.glide != null or one.is_closing;
            if (!is_busy) return;
            if (began.untilNow(testing.io, .awake).toMilliseconds() > patience_ms) return error.Timeout;
            try std.Io.sleep(testing.io, .fromMilliseconds(1), .awake);
        }
    }

    fn tap(self: *Fixture, key: u8, modifiers: keys.Modifiers) !void {
        try self.shell.input(.{ .key_down = .{ .vk = key, .modifiers = modifiers } });
        try self.shell.input(.{ .key_up = .{ .vk = key, .modifiers = modifiers } });
    }

    /// What the keyboard of a fast typist does: the next key goes down before the last one is up.
    fn typeInto(target: anytype, letters: []const u8) !void {
        var last: ?keys.Key = null;
        for (letters) |c| {
            const key: keys.Key = .{ .vk = if (c == '\n') vk.enter else if (std.ascii.isAlphabetic(c)) std.ascii.toUpper(c) else if (c == ' ') vk.space else 0xba, .character = keys.Character.from(&.{c}) orelse .{} };
            try put(target, .{ .key_down = key });
            if (c != '\n') try put(target, .{ .text = key.character });
            if (last) |old| try put(target, .{ .key_up = old });
            last = key;
        }
        if (last) |old| try put(target, .{ .key_up = old });
    }

    fn put(target: anytype, event: keys.Event) !void {
        if (@TypeOf(target) == *Shell) try target.input(event) else try target.put(event);
    }

    fn tab(self: *Fixture) *shell_mod.Tab {
        return self.shell.current().?;
    }

    fn expectPath(self: *Fixture, wanted: []const u8) !void {
        const url = self.tab().url;
        try testing.expectEqualStrings(wanted, url[std.mem.indexOfScalarPos(u8, url, @min(url.len, "http://".len), '/') orelse 0 ..]);
    }

    fn text(self: *Fixture, id: []const u8) ![]u8 {
        const doc = self.tab().session.?.engine.dom();
        return doc.getTextContent(testing.allocator, doc.getElementById(id) orelse return error.NoSuchElement);
    }

    fn expectText(self: *Fixture, id: []const u8, wanted: []const u8) !void {
        const got = try self.text(id);
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(wanted, got);
    }

    fn expectValue(strip: anytype, id: []const u8, wanted: []const u8) !void {
        const got = try strip.value(id);
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(wanted, got);
    }

    /// The middle of an element of the page, as a pixel of the window.
    fn middle(self: *Fixture, id: []const u8) !keys.Point {
        const box = (try self.tab().session.?.engine.elementRectById(id)).?;
        const factor = self.shell.view.factor(self.tab().zoom);
        const page = self.shell.view.page();
        return .{ .x = @intFromFloat((box.x + box.w / 2) * factor), .y = @as(i32, @intCast(page.y)) + @as(i32, @intFromFloat((box.y + box.h / 2) * factor)) };
    }

    fn barMiddle(self: *Fixture, id: []const u8) !keys.Point {
        _ = try self.shell.draw();
        const box = (try self.shell.bar.top.engine.elementRectById(id)) orelse return error.NoSuchElement;
        const scale = self.shell.view.scale;
        return .{ .x = @intFromFloat((box.x + box.w / 2) * scale), .y = @intFromFloat((box.y + box.h / 2) * scale) };
    }

    fn click(self: *Fixture, point: keys.Point, button: keys.Button, modifiers: keys.Modifiers) !void {
        const press: keys.Press = .{ .at = point, .button = button, .modifiers = modifiers };
        try self.shell.input(.{ .move = .{ .at = point, .modifiers = modifiers } });
        try self.shell.input(.{ .pointer_down = press });
        try self.shell.input(.{ .pointer_up = press });
    }

    /// That the server was asked for these, each as a method, a target and a part of the user agent.
    fn expectAsked(self: *Fixture, wanted: []const struct { []const u8, []const u8 }) !void {
        errdefer for (self.server.requests[0..self.server.count]) |*request| std.debug.print("got: {s}\n", .{request.raw()});
        try testing.expectEqual(wanted.len, self.server.count);
        for (wanted, self.server.requests[0..self.server.count]) |one, *request| {
            try testing.expectStringStartsWith(request.raw(), one[0]);
            try testing.expectEqualStrings(one[1], request.agent());
        }
    }

    fn compatLook(self: *Fixture) ![]const u8 {
        _ = try self.shell.draw();
        const doc = self.shell.bar.top.engine.dom();
        return doc.getAttribute(doc.getElementById("compat").?, "class") orelse "";
    }

    fn expectTabs(self: *Fixture, wanted: []const []const u8, shown: usize) !void {
        try testing.expectEqual(wanted.len, self.shell.tabs.items.items.len);
        for (wanted, self.shell.tabs.items.items) |name, one| try testing.expectEqualStrings(name, one.title);
        try testing.expectEqual(shown, self.shell.tabs.shown);
    }
};

const ctrl: keys.Modifiers = .{ .ctrl = true };
const ctrl_shift: keys.Modifiers = .{ .ctrl = true, .shift = true };

const files = [_]server_mod.File{
    .{ .target = "/a", .bytes = "<!doctype html><title>A</title><body style='margin:0'><a id=next href=/b>next</a> <a id=new href=/c target=_blank>new</a><p id=p>One apple, two Apples" },
    .{ .target = "/b", .bytes = "<!doctype html><title>B</title><a id=back href=/a>back</a>" },
    .{ .target = "/c", .bytes = "<!doctype html><title>C</title><p id=opener></p><script>document.getElementById('opener').textContent = String(window.opener)</script>" },
    .{ .target = "/form", .bytes =
    \\<!doctype html><title>Form</title><input id=i><p id=log></p><script>
    \\let n = 0;
    \\const i = document.getElementById('i');
    \\i.focus();
    \\i.oninput = () => { document.getElementById('log').textContent = i.value; if (++n % 7 == 0) document.body.appendChild(document.createElement('hr')); };
    \\</script>
    },
    .{ .target = "/busy", .bytes = "<!doctype html><title>Busy</title><input id=i><script>document.getElementById('i').focus(); setInterval(() => { document.body.style.paddingTop = Math.random() * 90 + 'px' }, 1)</script>" },
    .{ .target = "/slow", .bytes = "<!doctype html><title>Slow</title><input id=i><script>document.getElementById('i').focus()</script>", .delay_ms = 150 },
    .{ .target = "/long", .bytes = "<!doctype html><title>Long</title><body style='margin:0'><div id=box style='height:100px;width:200px;overflow:auto'><div style='height:300px'></div></div><p style='margin:3000px 0 0'>needle</p><p>needle</p>" },
    .{ .target = "/keeps", .bytes = "<!doctype html><title>Keeps</title><body style='margin:0;height:4000px'><script>addEventListener('wheel', e => { e.preventDefault(); document.title = 'wheel ' + e.deltaY }, { passive: false })</script>" },
    .{ .target = "/hears", .bytes = "<!doctype html><title>Hears</title><script>addEventListener('storage', e => { document.title = e.key + ' ' + e.newValue })</script>" },
    .{ .target = "/tells", .bytes = "<!doctype html><title>Tells</title><button id=now onclick=\"localStorage.setItem('now', 1)\">now</button><button id=soon onclick=\"setTimeout(() => localStorage.setItem('soon', 2), 20)\">soon</button>" },
    .{ .target = "/follows", .bytes = "<!doctype html><title>Follows</title><p id=still>still</p><p id=lit>lit</p><script>const still = document.getElementById('still'), lit = document.getElementById('lit'); addEventListener('mousemove', e => still.setAttribute('data-at', e.clientX)); lit.onmousemove = () => { lit.style.background = 'red' }</script>" },
    .{ .target = "/agent", .bytes = "<!doctype html><title>Agent</title><p id=said></p><script>document.getElementById('said').textContent = navigator.userAgent</script>" },
    .{ .target = "/file", .bytes = "bytes", .content_type = "application/zip" },
};

test "nothing that a person types gets lost while the page changes under them" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    const text = "the quick brown fox jumps over the lazy dog, again and again and again";
    for ([_][]const u8{ "/form", "/busy" }) |path| {
        try f.visit(path);
        // The window goes on taking keys while the browser is busy, and never saw a frame of the page.
        try Fixture.typeInto(&f.queue, text);
        var events = f.queue.take();
        defer events.deinit(testing.allocator);
        for (events.items, 0..) |event, i| {
            try f.shell.input(event);
            if (i % 5 == 0) _ = try f.shell.pump();
            if (i % 11 == 0) _ = try f.shell.draw();
        }
        const session = &f.tab().session.?;
        const doc = session.engine.dom();
        const got = try session_mod.valueOf(testing.allocator, doc, doc.getElementById("i").?);
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(text, got);
    }
}

test "what is typed while another page comes goes to the page that is there" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/form");
    const url = try f.at("/slow");
    defer testing.allocator.free(url);
    try f.shell.go(f.tab(), url);
    _ = try f.shell.pump();
    try Fixture.typeInto(f.shell, "abc");
    try f.expectText("log", "abc");
    try f.settle();
    try Fixture.typeInto(f.shell, "def");
    const doc = f.tab().session.?.engine.dom();
    const got = try session_mod.valueOf(testing.allocator, doc, doc.getElementById("i").?);
    defer testing.allocator.free(got);
    try testing.expectEqualStrings("def", got);
}

test "a new tab takes an address, and tabs close, come back and switch by keys" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/a");
    _ = try f.shell.draw();
    try testing.expectEqualStrings("A — Reticle", f.desk.title.items);

    try f.tap('T', ctrl);
    _ = try f.shell.draw();
    try testing.expectEqualStrings("New tab — Reticle", f.desk.title.items);
    const typed = try std.fmt.allocPrint(testing.allocator, "127.0.0.1:{d}/b\n", .{f.server.port});
    defer testing.allocator.free(typed);
    try Fixture.typeInto(f.shell, typed);
    try f.settle();
    try f.expectTabs(&.{ "A", "B" }, 1);
    try f.expectPath("/b");
    try f.tap('L', ctrl);
    try f.tap('C', ctrl);
    try testing.expectEqualStrings(f.tab().url, f.desk.clipboard.items);
    try f.tap(vk.escape, .{});

    try f.tap(vk.tab, ctrl);
    try f.expectTabs(&.{ "A", "B" }, 0);
    try f.tap(vk.tab, ctrl_shift);
    try f.expectTabs(&.{ "A", "B" }, 1);
    try f.tap('1', ctrl);
    try f.expectTabs(&.{ "A", "B" }, 0);
    try f.tap('W', ctrl);
    try f.settle();
    try f.expectTabs(&.{"B"}, 0);
    try f.tap('T', ctrl_shift);
    try f.settle();
    try f.expectTabs(&.{ "A", "B" }, 0);
    try f.expectText("p", "One apple, two Apples");

    // The key that opens a tab opens one, however long it is held.
    for (0..5) |_| try f.shell.input(.{ .key_down = .{ .vk = 'T', .modifiers = ctrl } });
    try testing.expectEqual(3, f.shell.tabs.items.items.len);
    try testing.expect(!f.shell.is_quitting);
    for (0..3) |_| {
        try f.shell.input(.{ .key_up = .{ .vk = 'W' } });
        try f.tap('W', ctrl);
    }
    try testing.expect(f.shell.is_quitting);
}

test "a second click on a tab that is gone does nothing" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    for ([_]keys.Button{ .left, .middle }) |button| {
        try f.visit("/a");
        try f.visit("/b");
        const last = f.shell.tabs.items.items.len - 1;
        var buffer: [32]u8 = undefined;
        const cross = try f.barMiddle(try std.fmt.bufPrint(&buffer, "close_tab-{d}", .{f.tab().number}));
        // Nothing is painted in between, so the row still has the tab.
        for (0..3) |_| try f.click(cross, button, .{});
        try testing.expectEqual(last, f.shell.tabs.items.items.len);
        try f.settle();
        try testing.expectEqualStrings("A", f.tab().title);
        try testing.expect(!f.shell.is_quitting);
    }
    // Nor does it close another one that has taken its place.
    try f.shell.act(.{ .tab = 0 });
    const first = try f.barMiddle("close_tab-1");
    for (0..2) |_| try f.click(first, .left, .{});
    try f.expectTabs(&.{"A"}, 0);
}

test "20 tabs load in a window of 1280 pixels" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.shell.resize(.{ .width = 1280, .height = 600 }, 1);
    const url = try f.at("/slow");
    defer testing.allocator.free(url);
    for (0..20) |_| _ = try f.shell.add(f.shell.tabs.items.items.len, false, url, "A page with a long name");
    try f.shell.shown();
    try testing.expect(f.tab().isLoading());
    try testing.expect(try f.shell.draw() != null);
    try f.settle();
    try testing.expect(try f.shell.draw() != null);
}

test "an empty page has its own address, and one that stands for a lost page has the address of that" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/a");
    const url = try arena.allocator().dupe(u8, f.tab().url);
    try f.shell.go(f.tab(), "about:blank");
    try f.settle();
    try testing.expectEqualStrings("about:blank", f.tab().address());
    try testing.expectEqualStrings("about:blank", (try f.shell.saved(arena.allocator())).tabs[0].url);
    try f.tap(vk.left, .{ .alt = true });
    try f.settle();
    try testing.expectEqualStrings(url, f.tab().url);

    try f.shell.crashed(f.tab(), error.Unexpected);
    try f.settle();
    try testing.expectEqualStrings("about:blank", f.tab().session.?.engine.currentUrl());
    try testing.expectEqualStrings(url, f.tab().address());
    try testing.expectEqualStrings(url, (try f.shell.saved(arena.allocator())).tabs[0].url);
    // A reload tries the lost page again. The way back leads to what stood for it, and on to an empty page.
    try f.tap('R', ctrl);
    try f.settle();
    try f.expectText("p", "One apple, two Apples");
    try f.shell.go(f.tab(), "about:blank");
    try f.settle();
    try testing.expectEqualStrings("about:blank", f.tab().url);
    for (0..2) |_| {
        try f.tap(vk.left, .{ .alt = true });
        try f.settle();
        try testing.expectEqualStrings(url, f.tab().url);
    }
    try testing.expectEqualStrings("about:blank", f.tab().session.?.engine.currentUrl());
}

test "a tab at rest hears what another one stores" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/hears");
    try f.visit("/tells");
    for ([_][]const u8{ "now", "soon" }, [_][]const u8{ "now 1", "soon 2" }) |button, title| {
        while (try f.shell.pump() != null) try std.Io.sleep(testing.io, .fromMilliseconds(1), .awake);
        try f.click(try f.middle(button), .left, .{});
        const hears = f.shell.tabs.items.items[0];
        while (!std.mem.eql(u8, title, hears.title)) {
            // As the window does it: when nothing is due, nobody looks again.
            const wait_ms = try f.shell.pump() orelse {
                if (std.mem.eql(u8, title, hears.title)) break;
                return error.NobodyLooksAgain;
            };
            try std.Io.sleep(testing.io, .fromMilliseconds(@intCast(@min(wait_ms, 1000))), .awake);
        }
    }
}

test "links open tabs of their own, in front or behind" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/a");
    try f.click(try f.middle("next"), .middle, .{});
    try f.settle();
    try f.expectTabs(&.{ "A", "B" }, 0);
    try f.click(try f.middle("next"), .left, ctrl_shift);
    try f.settle();
    try f.expectTabs(&.{ "A", "B", "B" }, 1);
    try f.tap('1', ctrl);
    // One that the page itself opens is in front, and its opener is no more than it is in Chrome.
    try f.click(try f.middle("new"), .left, .{});
    try f.settle();
    try f.expectTabs(&.{ "A", "C", "B", "B" }, 1);
    try f.expectText("opener", "null");
}

test "the history goes back and forward by keys and buttons, also to the start page" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.shell.act(.new_tab);
    const url = try f.at("/a");
    defer testing.allocator.free(url);
    try f.shell.go(f.tab(), url);
    try f.tap(vk.escape, .{});
    try f.settle();
    try f.click(try f.middle("next"), .left, .{});
    try f.settle();
    try f.expectPath("/b");
    try f.tap(vk.left, .{ .alt = true });
    try f.settle();
    try f.expectPath("/a");
    try f.click(try f.barMiddle("back"), .left, .{});
    try f.settle();
    try testing.expectEqualStrings("about:newtab", f.tab().url);
    try testing.expectEqualStrings("New tab", f.tab().title);
    try f.click(try f.barMiddle("forward"), .left, .{});
    try f.settle();
    try f.expectPath("/a");
    try f.tap(vk.right, .{ .alt = true });
    try f.settle();
    try f.expectPath("/b");
    try f.tap(vk.f5, .{});
    try f.settle();
    try f.expectPath("/b");
    try testing.expectEqual(3, f.tab().session.?.engine.state.history.items.len);
}

test "an address that fails says so there, and a reload asks again" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/a");
    _ = try f.shell.open("http://127.0.0.1:1/x", true, false);
    try f.settle();
    try testing.expectEqualStrings("http://127.0.0.1:1/x", f.tab().url);
    try testing.expectEqualStrings("127.0.0.1:1", f.tab().title);
    try f.tap('R', ctrl);
    try f.settle();
    try testing.expectEqualStrings("http://127.0.0.1:1/x", f.tab().url);
    try testing.expectEqual(1, f.tab().session.?.engine.state.history.items.len);
}

test "a file goes to the folder for files and leaves the page where it is" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const folder = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(folder);
    const f: *Fixture = try .open(&files, .{ .downloads = folder });
    defer f.close();
    try f.visit("/a");
    const url = try f.at("/file");
    defer testing.allocator.free(url);
    try f.shell.go(f.tab(), url);
    try f.settle();
    try f.expectPath("/a");
    const began = std.Io.Timestamp.now(testing.io, .awake);
    while (f.shell.notice == null or !std.mem.startsWith(u8, f.shell.notice.?.text, "Saved ")) {
        if (began.untilNow(testing.io, .awake).toMilliseconds() > patience_ms) return error.Timeout;
        try std.Io.sleep(testing.io, .fromMilliseconds(1), .awake);
        _ = try f.shell.pump();
    }
    const bytes = try tmp.dir.readFileAlloc(testing.io, f.shell.notice.?.text["Saved ".len..], testing.allocator, .limited(100));
    defer testing.allocator.free(bytes);
    try testing.expectEqualStrings("bytes", bytes);
}

test "the bar shows the address, edits all of it, and copies to the system" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/a");
    try f.click(try f.barMiddle("address"), .left, .{});
    const top = &f.shell.bar.top;
    try Fixture.expectValue(top, "typed", f.tab().url);
    try f.tap('C', ctrl);
    try testing.expectEqualStrings(f.tab().url, f.desk.clipboard.items);
    try Fixture.typeInto(f.shell, "x");
    try Fixture.expectValue(top, "typed", "x");
    // Escape leaves it as it was.
    try f.tap(vk.escape, .{});
    try testing.expect(f.shell.focus == .page);
    try f.tap('L', ctrl);
    try Fixture.expectValue(top, "typed", f.tab().url);
}

test "text is found, counted and scrolled to" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/long");
    const engine = f.tab().session.?.engine;
    try f.tap('F', ctrl);
    try Fixture.typeInto(f.shell, "NEEDLE");
    try testing.expectEqual(2, f.shell.finder.?.found.places.items.len);
    try testing.expectEqual(0, f.shell.finder.?.at);
    try testing.expect(engine.state.scroll_y > 2000);
    try f.tap(vk.enter, .{});
    try testing.expectEqual(1, f.shell.finder.?.at);
    try f.tap(vk.enter, .{});
    try testing.expectEqual(0, f.shell.finder.?.at);
    try f.tap(vk.enter, .{ .shift = true });
    try testing.expectEqual(1, f.shell.finder.?.at);
    const found = f.shell.finder.?.found.marksOf(1)[0];
    try testing.expect(found.is_current and found.rect.y > 0 and found.rect.y < 522 and found.rect.w > 20);
    // The marks grow and shrink with what is typed.
    _ = try f.shell.draw();
    const marked = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(f.shell.page_pixels));
    try f.tap(vk.backspace, .{});
    _ = try f.shell.draw();
    try testing.expect(marked != std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(f.shell.page_pixels)));
    try Fixture.typeInto(f.shell, "s");
    try testing.expectEqual(0, f.shell.finder.?.found.places.items.len);
    try f.tap(vk.escape, .{});
    try testing.expect(f.shell.finder == null and f.shell.focus == .page);
}

test "the wheel moves the page over some frames, and what is in it first" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/long");
    const engine = f.tab().session.?.engine;
    const below: keys.Point = .{ .x = 400, .y = 400 };
    try f.shell.input(.{ .wheel = .{ .at = below, .notches = -3 } });
    const first = engine.state.scroll_y;
    try testing.expect(first > 0 and first < 300);
    try f.settle();
    try testing.expectEqual(300, engine.state.scroll_y);
    // Fingers move the page exactly as far as they go, and parts of pixels add up.
    for (0..4) |_| try f.shell.input(.{ .wheel = .{ .at = below, .exact = .{ 0, -0.5 } } });
    try testing.expectEqual(298, engine.state.scroll_y);
    try f.tap(vk.home, .{});
    try testing.expectEqual(0, engine.state.scroll_y);

    const inside = try f.middle("box");
    for (0..3) |_| {
        try f.shell.input(.{ .wheel = .{ .at = inside, .notches = -1 } });
        try f.settle();
    }
    // It was at its end after two, so the third moved the document.
    try testing.expectEqual(100, engine.state.scroll_y);
    try f.tap(vk.space, .{});
    try f.settle();
    try testing.expectEqual(100 + 457, engine.state.scroll_y);

    try f.visit("/keeps");
    try f.shell.input(.{ .wheel = .{ .at = below, .notches = -1 } });
    try f.settle();
    try testing.expectEqual(0, f.tab().session.?.engine.state.scroll_y);
    try testing.expectEqualStrings("wheel 100", f.tab().title);
}

test "a pointer that moves over a page makes no new picture until something looks different" {
    var f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/follows");
    const still = try f.middle("still");
    const lit = try f.middle("lit");
    try f.shell.input(.{ .move = .{ .at = still } });
    try f.settle();
    _ = try f.shell.draw();
    // The page writes down every place, which nobody sees.
    for (1..20) |i| {
        try f.shell.input(.{ .move = .{ .at = .{ .x = still.x + @as(i32, @intCast(i)), .y = still.y } } });
        try f.settle();
        try testing.expectEqual(null, try f.shell.draw());
    }
    const seen = f.tab().session.?.engine.dom().getAttribute(f.tab().session.?.engine.dom().getElementById("still").?, "data-at").?;
    const wanted = try std.fmt.allocPrint(testing.allocator, "{d}", .{still.x + 19});
    defer testing.allocator.free(wanted);
    try testing.expectEqualStrings(wanted, seen);
    try f.shell.input(.{ .move = .{ .at = lit } });
    try f.settle();
    try testing.expect(try f.shell.draw() != null);
    try testing.expectEqual(null, try f.shell.draw());
    // The bar lights up under the pointer once, and not again for each step.
    const reload = try f.barMiddle("reload");
    try f.shell.input(.{ .move = .{ .at = reload } });
    try testing.expect(try f.shell.draw() != null);
    try f.shell.input(.{ .move = .{ .at = .{ .x = reload.x + 1, .y = reload.y } } });
    try testing.expectEqual(null, try f.shell.draw());
}

test "servers and scripts are told the same user agent" {
    const user_agent = session_mod.user_agent;
    for ([_][]const u8{ user_agent.default, "Own/1" }) |wanted| {
        var f: *Fixture = try .open(&files, .{ .network = .{ .user_agent = wanted } });
        defer f.close();
        try f.visit("/agent");
        try f.expectText("said", wanted);
        const line = try std.fmt.allocPrint(testing.allocator, "User-Agent: {s}\r\n", .{wanted});
        defer testing.allocator.free(line);
        try testing.expect(std.mem.indexOf(u8, f.server.requests[0].raw(), line) != null);
    }
}

const own_name = session_mod.user_agent.default;
const compat_name = session_mod.user_agent.compat;
const Compat = session_mod.compat.Compat;
const networkOf = session_mod.compat.networkOf;

/// A server for no browser but Chrome.
const picky_files = [_]server_mod.File{
    .{ .target = "/picky", .for_agent = "Chrome/", .bytes = "<!doctype html><title>Picky</title><p id=said></p><script>document.getElementById('said').textContent = navigator.userAgent</script><script src=/said.js></script>" },
    .{ .target = "/picky", .bytes = "<!doctype html><title>Forbidden</title><script>document.cookie = 'ran=1'</script>", .status = "403 Forbidden" },
    .{ .target = "/said.js", .bytes = "", .content_type = "text/javascript" },
    .{ .target = "/words", .for_agent = "Chrome/", .bytes = "<!doctype html><title>Words</title>" },
    .{ .target = "/words", .bytes = "<!doctype html><title>Sorry</title><p>Please upgrade your browser." },
    .{ .target = "/search", .for_agent = "Chrome/", .bytes = "<!doctype html><title>Search</title>" },
    .{ .target = "/search", .bytes = "", .status = "302 Found", .location = "/httpservice/retry/enablejs?a" },
    .{ .target = "/from", .bytes = "", .status = "302 Found", .location = "/picky" },
    .{ .target = "/never", .bytes = "<!doctype html><title>Never</title>", .status = "406 Not Acceptable" },
    .{ .target = "/plain", .bytes = "<!doctype html><title>Plain</title><p id=said></p><script>document.getElementById('said').textContent = navigator.userAgent + ' ' + navigator.webdriver</script><form method=post action=/picky><button id=send>send</button></form>" },
};

test "a site that refuses the browser is asked once more in compat mode, and from then on" {
    for ([_]struct { []const u8, []const u8, []const []const u8 }{
        .{ "/picky", "Picky", &.{} },
        .{ "/words", "Words", &.{} },
        .{ "/search", "Search", &.{} },
        .{ "/from", "Picky", &.{"/picky"} },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var compat: Compat = .{ .gpa = testing.allocator };
        defer compat.deinit();
        const f: *Fixture = try .open(&picky_files, .{ .network = networkOf(&compat, null), .compat = &compat });
        defer f.close();
        try f.visit("/plain");
        try f.expectText("said", own_name ++ " false");
        try testing.expectEqualStrings("", try f.compatLook());
        const url = try f.at(case[0]);
        defer testing.allocator.free(url);
        try f.shell.go(f.tab(), url);
        try f.settle();
        try testing.expectEqualStrings(case[1], f.tab().title);
        try testing.expectEqualStrings("on", try f.compatLook());
        try testing.expect(compat.has_news);
        // The refusal never was a page: it is not in the history, and no script of it ran.
        try testing.expectEqual(2, f.tab().session.?.engine.state.history.items.len);
        try testing.expectEqual(0, f.network.context.cookies.cookies.items.len);
        try testing.expectEqualStrings(own_name, f.server.requests[1].agent());
        try testing.expectEqualStrings(compat_name, f.server.requests[f.server.count - 1].agent());
        const before = f.server.count;
        try f.shell.go(f.tab(), url);
        try f.settle();
        for (f.server.requests[before..f.server.count]) |*request| try testing.expectEqualStrings(compat_name, request.agent());
    }
}

test "pages, their scripts and their files have the name that the site gets" {
    var compat: Compat = .{ .gpa = testing.allocator };
    defer compat.deinit();
    const f: *Fixture = try .open(&picky_files, .{ .network = networkOf(&compat, null), .compat = &compat });
    defer f.close();
    try f.visit("/picky");
    try f.expectText("said", compat_name);
    try f.expectAsked(&.{ .{ "GET /picky ", own_name }, .{ "GET /picky ", compat_name }, .{ "GET /said.js ", compat_name } });
}

test "a navigation is tried again once, and never a form that was posted" {
    var compat: Compat = .{ .gpa = testing.allocator };
    defer compat.deinit();
    const f: *Fixture = try .open(&picky_files, .{ .network = networkOf(&compat, null), .compat = &compat });
    defer f.close();
    try f.visit("/plain");
    try f.click(try f.middle("send"), .left, .{});
    try f.settle();
    try testing.expectEqualStrings("Forbidden", f.tab().title);
    try testing.expectEqual(0, compat.sites.count());
    try testing.expectEqualStrings("", try f.compatLook());
    try f.visit("/never");
    try testing.expectEqualStrings("Never", f.tab().title);
    try f.expectAsked(&.{ .{ "GET /plain ", own_name }, .{ "POST /picky ", own_name }, .{ "GET /never ", own_name }, .{ "GET /never ", compat_name } });
}

test "a site that got compat mode has it the next time, unless nothing is to be kept" {
    for ([_]bool{ true, false }) |is_kept| {
        var tmp = testing.tmpDir(.{ .iterate = true });
        defer tmp.cleanup();
        const path = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
        defer testing.allocator.free(path);
        var profile: session_mod.profile.Profile = try .open(testing.allocator, testing.io, path);
        defer profile.close();
        var first: Compat = .{ .gpa = testing.allocator };
        defer first.deinit();
        const f: *Fixture = try .open(&picky_files, .{ .network = networkOf(&first, null), .compat = &first });
        defer f.close();
        try f.visit("/picky");
        // As human.zig does it, which has no profile with `--ephemeral`.
        try first.save(if (is_kept) &profile else null);
        try testing.expectEqual(.on, first.look(f.tab().url));
        var second: Compat = .{ .gpa = testing.allocator };
        defer second.deinit();
        try second.restore(&profile);
        try testing.expectEqual(is_kept, second.look(f.tab().url) == .on);
        if (!is_kept) try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "compat.json", .{}));
    }
}

test "a click on the light turns compat mode off and on, and a person has the last word" {
    var compat: Compat = .{ .gpa = testing.allocator };
    defer compat.deinit();
    const f: *Fixture = try .open(&picky_files, .{ .network = networkOf(&compat, null), .compat = &compat });
    defer f.close();
    try f.visit("/plain");
    for ([_][]const u8{ compat_name, own_name, compat_name, own_name }, 1..) |name, count| {
        try f.click(try f.barMiddle("lamp"), .left, .{});
        try f.settle();
        try f.expectText("said", if (count % 2 == 1) compat_name ++ " false" else own_name ++ " false");
        try testing.expectEqualStrings(name, f.server.requests[count].agent());
        try testing.expectEqual(count + 1, f.server.count);
        try testing.expectEqualStrings(if (count % 2 == 1) "on lit" else "lit", try f.compatLook());
    }
    try testing.expectEqual(1, f.tab().session.?.engine.state.history.items.len);
    // It was turned off, so a refusal does not turn it on again.
    try f.visit("/picky");
    try testing.expectEqualStrings("Forbidden", f.tab().title);
    try testing.expectEqual(6, f.server.count);
    // A page without a server has no light.
    try f.shell.act(.new_tab);
    try testing.expectEqualStrings("off", try f.compatLook());
}

test "a name that a person gave the browser is for all sites, and nothing is tried again" {
    var compat: Compat = .{ .gpa = testing.allocator };
    defer compat.deinit();
    const f: *Fixture = try .open(&picky_files, .{ .network = networkOf(&compat, "Own/1") });
    defer f.close();
    try f.visit("/never");
    try f.visit("/plain");
    try f.expectText("said", "Own/1 false");
    try f.expectAsked(&.{ .{ "GET /never ", "Own/1" }, .{ "GET /plain ", "Own/1" } });
    try testing.expectEqual(0, compat.sites.count());
    try testing.expectEqualStrings("off", try f.compatLook());
}

test "scripts are told whether a program or a person has the browser" {
    // As in human.zig and in agent.zig.
    var compat: Compat = .{ .gpa = testing.allocator };
    defer compat.deinit();
    for ([_]@FieldType(session_mod.Session.Options, "network"){ networkOf(&compat, null), networkOf(&compat, "Own/1"), .{} }, [_][]const u8{ " false", " false", " true" }) |network, wanted| {
        const f: *Fixture = try .open(&picky_files, .{ .network = network });
        defer f.close();
        try f.visit("/plain");
        const said = try f.text("said");
        defer testing.allocator.free(said);
        try testing.expect(std.mem.endsWith(u8, said, wanted));
    }
}

test "scale and zoom move everything together" {
    for ([_]f32{ 1, 1.5, 2 }) |scale| {
        const f: *Fixture = try .open(&files, .{ .scale = scale });
        defer f.close();
        try f.visit("/a");
        const engine = f.tab().session.?.engine;
        try testing.expectEqual(800, engine.state.options.viewport_width);
        const picture = (try f.shell.draw()).?;
        try testing.expectEqual(@as(usize, @intFromFloat(800 * scale * 600 * scale)), picture.len);
        try testing.expectEqual(null, try f.shell.draw());

        for (0..3) |_| try f.tap(vk.plus, ctrl);
        try testing.expectEqual(1.5, f.tab().zoom);
        try testing.expectEqual(534, engine.state.options.viewport_width);
        try testing.expect(try f.shell.draw() != null);
        try f.shell.input(.{ .move = .{ .at = try f.middle("next") } });
        try testing.expectEqual(.hand, f.desk.cursor);
        try f.click(try f.middle("next"), .left, .{});
        try f.settle();
        try f.expectPath("/b");
        try f.tap('0', ctrl);
        try testing.expectEqual(800, engine.state.options.viewport_width);
    }
}

/// Boxes of every kind. A length is `{d}`, in pixels of the picture.
const boxes =
    \\<!doctype html><style>*{{margin:0}} div{{position:absolute;box-sizing:border-box}}</style><body>
    \\<div style='left:{0d}px;top:{0d}px;width:{6d}px;height:{4d}px;background:#cde;border:{1d}px solid #135'></div>
    \\<div style='left:{7d}px;top:{0d}px;width:{6d}px;height:{4d}px;background:#fc8;border-radius:{2d}px;border:{1d}px solid #a40'></div>
    \\<div style='left:{0d}px;top:{5d}px;width:{6d}px;height:{4d}px;background:#8c8;box-shadow:{1d}px {2d}px {3d}px #000,inset 0 0 {2d}px #f00'></div>
    \\<div style='left:{7d}px;top:{5d}px;width:{6d}px;height:{4d}px;border-radius:50%;background:linear-gradient(90deg,#f00 {2d}px,#00f 80%)'></div>
    \\<div style='left:{0d}px;top:{8d}px;width:{6d}px;height:{4d}px;border-radius:{2d}px;overflow:hidden;background:#eee'><div style='left:{3d}px;top:{2d}px;width:{6d}px;height:{6d}px;background:#609'></div></div>
    \\<div style='left:{7d}px;top:{8d}px;width:{6d}px;height:{4d}px;background:radial-gradient(circle {3d}px at {4d}px {2d}px,#ff0,#080);outline:{1d}px solid #00f;outline-offset:{1d}px'></div>
    \\<div style='left:{0d}px;top:{9d}px;width:{4d}px;height:{4d}px;background:#07a;transform:translate({3d}px,{1d}px)'><div style='left:{1d}px;top:{1d}px;width:{2d}px;height:{2d}px;background:#fff'></div></div>
    \\<div style='left:{7d}px;top:{9d}px;width:{6d}px;height:{4d}px;opacity:.5;background:#222'><div style='left:{1d}px;top:{1d}px;width:{2d}px;height:{2d}px;background:#fff'></div></div>
    \\<div style='left:{7d}px;top:{10d}px;width:{6d}px;height:{4d}px;filter:blur({1d}px);background:#c0c'></div>
;

test "a page painted larger looks like one with larger boxes" {
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    try f.visit("/a");
    const engine = f.tab().session.?.engine;
    const size: session_mod.view.Size = .{ .width = 800, .height = 600 };
    inline for (.{ 1.5, 2, 3 }) |factor| {
        var pictures: [2][]session_mod.gate.Pixel = undefined;
        inline for (&pictures, .{ 2, 2 * factor }, .{ factor, 1 }, 0..) |*picture, unit, painted, i| {
            errdefer if (i == 1) testing.allocator.free(pictures[0]);
            const html = try std.fmt.allocPrint(testing.allocator, boxes, .{ 5 * unit, unit, 4 * unit, 6 * unit, 20 * unit, 32 * unit, 40 * unit, 55 * unit, 60 * unit, 90 * unit, 115 * unit });
            defer testing.allocator.free(html);
            try engine.navigateHtmlWithHeaders("http://a.example/", html, .{});
            picture.* = try session_mod.paint.paint(testing.allocator, engine, size, painted, &.{});
        }
        defer for (pictures) |picture| testing.allocator.free(picture);
        try testing.expectEqualSlices(u8, &.{ 0xee, 0xdd, 0xcc, 0xff }, &pictures[0][40 * 800 + 50]);
        var worst: u8 = 0;
        var at: usize = 0;
        for (pictures[0], pictures[1], 0..) |a, b, i| for (a, b) |x, y| if (@max(x, y) - @min(x, y) > worst) {
            worst = @max(x, y) - @min(x, y);
            at = i;
        };
        errdefer std.debug.print("factor {d}: {d} apart at {d},{d}: {any} {any}\n", .{ factor, worst, at % 800, at / 800, pictures[0][at], pictures[1][at] });
        try testing.expect(worst <= 2);
    }
}

test "a window without a title bar has buttons of its own" {
    const f: *Fixture = try .open(&files, .{ .needs_controls = true });
    defer f.close();
    try f.visit("/a");
    try f.click(try f.barMiddle("minimize"), .left, .{});
    try f.click(try f.barMiddle("maximize"), .left, .{});
    // Beside the tabs.
    try f.shell.input(.{ .pointer_down = .{ .at = .{ .x = 500, .y = 10 }, .button = .left } });
    try testing.expectEqualSlices(shell_mod.Control, &.{ .minimize, .maximize, .move }, f.desk.controls.items);
    try testing.expect(!f.shell.is_quitting);
    try f.click(try f.barMiddle("close_window"), .left, .{});
    try testing.expect(f.shell.is_quitting);
}

test "tabs of the last time come back and load when they are looked at" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const f: *Fixture = try .open(&files, .{});
    defer f.close();
    const a = try f.at("/a");
    defer testing.allocator.free(a);
    const b = try f.at("/b");
    defer testing.allocator.free(b);
    const last: session_mod.profile.Saved = .{ .active = 1, .tabs = &.{ .{ .url = a, .title = "Was A", .zoom = 1.5 }, .{ .url = b, .title = "Was B" } } };
    try f.shell.restore(last);
    try testing.expectEqualDeep(last, try f.shell.saved(arena.allocator()));
    try f.settle();
    try f.expectTabs(&.{ "Was A", "B" }, 1);
    try testing.expectEqual(1, f.server.count);
    try f.tap(vk.tab, ctrl);
    try f.settle();
    try f.expectTabs(&.{ "A", "B" }, 0);
    try testing.expectEqual(534, f.tab().session.?.engine.state.options.viewport_width);
}

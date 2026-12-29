const std = @import("std");
const rt = @import("dom_runtime");

test "Focus & tabindex: focusability rules, activeElement, tab order, and focus/blur events" {
    const html =
        \\<html><body>
        \\  <div id="plain">Plain</div>
        \\  <div id="neg" tabindex="-1">Programmatic</div>
        \\  <div id="zero" tabindex="0">TabZero</div>
        \\  <button id="b2" tabindex="2">Second</button>
        \\  <input id="i1" tabindex="1" type="text"/>
        \\  <input id="ihid" type="hidden"/>
        \\  <button id="dis" disabled>Disabled</button>
        \\  <div id="hidwrap" hidden><button id="hidbtn">HiddenChild</button></div>
        \\  <a id="nolink">NoHref</a>
        \\  <a id="link" href="/go">Link</a>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const plain = doc.getElementById("plain").?;
    const neg = doc.getElementById("neg").?;
    const zero = doc.getElementById("zero").?;
    const b2 = doc.getElementById("b2").?;
    const inp1 = doc.getElementById("i1").?;
    const ihid = doc.getElementById("ihid").?;
    const dis = doc.getElementById("dis").?;
    const hidbtn = doc.getElementById("hidbtn").?;
    const nolink = doc.getElementById("nolink").?;
    const link = doc.getElementById("link").?;

    // Focusability & tabbability checks.
    try std.testing.expect(!doc.isFocusable(plain));
    try std.testing.expect(!doc.isFocusable(ihid));
    try std.testing.expect(!doc.isFocusable(dis));
    try std.testing.expect(!doc.isFocusable(hidbtn));
    try std.testing.expect(!doc.isFocusable(nolink));
    try std.testing.expect(doc.isFocusable(neg));
    try std.testing.expect(!doc.isTabbable(neg));
    try std.testing.expect(doc.isFocusable(zero));
    try std.testing.expect(doc.isTabbable(zero));
    try std.testing.expect(doc.isFocusable(link));
    try std.testing.expect(doc.isTabbable(link));

    // Sequential tab order: i1 (1), b2 (2), zero (0), link (native 0).
    const order = try doc.focusableOrder(std.testing.allocator);
    defer std.testing.allocator.free(order);
    try std.testing.expectEqual(@as(usize, 4), order.len);
    try std.testing.expectEqual(inp1, order[0]);
    try std.testing.expectEqual(b2, order[1]);
    try std.testing.expectEqual(zero, order[2]);
    try std.testing.expectEqual(link, order[3]);

    // Programmatic focus on tabindex="-1" works and matches CSS :focus.
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    try std.testing.expect(!doc.focus(plain));
    try std.testing.expect(doc.focus(neg));
    try std.testing.expectEqual(@as(?rt.NodeId, neg), doc.activeElement());
    try std.testing.expectEqual(@as(?rt.NodeId, neg), try doc.querySelector(std.testing.allocator, ":focus"));

    // Event dispatch order: blur (non-bubbling) -> focusout (bubbling) -> focus (non-bubbling) -> focusin (bubbling).
    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const Trace = struct {
        buf: [32]u8 = @splat(0),
        len: usize = 0,
        last_rel_focus: rt.NodeId = rt.none,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var trace = Trace{};

    _ = try disp.addEventListener(neg, "blur", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('b');
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(doc.body_id, "blur", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('X'); // blur must not bubble
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(doc.body_id, "focusout", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('O');
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(inp1, "focus", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('f');
            t.last_rel_focus = ev.related_target;
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(doc.body_id, "focusin", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('I');
        }
    }.cb, &trace, .{});

    try std.testing.expect(try doc.focusWithEvents(inp1, &disp));
    try std.testing.expectEqual(@as(?rt.NodeId, inp1), doc.activeElement());
    try std.testing.expectEqualStrings("bOfI", trace.buf[0..trace.len]);
    try std.testing.expectEqual(neg, trace.last_rel_focus);

    // focusNext advances from i1 -> b2; disabling b2 clears activeElement.
    try std.testing.expectEqual(@as(?rt.NodeId, b2), try doc.focusNext(&disp));
    try doc.setAttribute(b2, "disabled", "");
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());

    // blurWithEvents on focused element clears focus and dispatches blur + focusout.
    try std.testing.expect(doc.focus(neg));
    trace.len = 0;
    try std.testing.expect(try doc.blurWithEvents(&disp));
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    try std.testing.expectEqualStrings("bO", trace.buf[0..trace.len]);
}

test "focus stops when a blur listener replaces the document" {
    const allocator = std.testing.allocator;
    const Page = struct {
        dispatcher: *rt.EventDispatcher,
        late_events: usize = 0,

        fn replace(ctx: ?*anyopaque, _: *rt.Event, doc: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            const next = rt.Dom.loadHtml(std.testing.allocator, "<body><input></body>", .{}) catch unreachable;
            doc.deinit();
            doc.* = next;
            self.dispatcher.clear();
            var all = doc.nodes.iterator();
            while (all.next()) |entry| {
                for ([_][]const u8{ "focus", "focusin", "focusout" }) |name| {
                    _ = self.dispatcher.addEventListener(entry.id, name, count, self, .{}) catch unreachable;
                }
            }
        }

        fn count(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.late_events += 1;
        }
    };
    for ([_]bool{ true, false }) |move| {
        var doc = try rt.Dom.loadHtml(allocator, "<body><input id=\"a\"><input id=\"b\"></body>", .{});
        defer doc.deinit();
        var dispatcher = rt.EventDispatcher.init(allocator, 64);
        defer dispatcher.deinit();
        var page = Page{ .dispatcher = &dispatcher };
        const a = doc.getElementById("a").?;
        const b = doc.getElementById("b").?;
        try std.testing.expect(doc.focus(a));
        _ = try dispatcher.addEventListener(a, "blur", Page.replace, &page, .{});
        _ = if (move) try doc.focusWithEvents(b, &dispatcher) else try doc.blurWithEvents(&dispatcher);
        try std.testing.expectEqual(@as(usize, 0), page.late_events);
        try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    }
}

test "removing the focused element or its ancestor fires no focus events" {
    for ([_][]const u8{ "name", "box" }) |removed| {
        var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><div id=\"box\"><input id=\"name\"></div></body></html>", .{});
        defer doc.deinit();
        var disp = rt.EventDispatcher.init(std.testing.allocator, 8);
        defer disp.deinit();
        const name = doc.getElementById("name").?;
        try std.testing.expect(try doc.focusWithEvents(name, &disp));
        var fired: usize = 0;
        const Counter = struct {
            fn on(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
                @as(*usize, @ptrCast(@alignCast(ctx.?))).* += 1;
            }
        };
        for ([_][]const u8{ "blur", "focusout", "change" }) |kind| _ = try disp.addEventListener(name, kind, Counter.on, &fired, .{});
        const gone = doc.getElementById(removed).?;
        _ = try doc.removeChild(doc.get(gone).?.parent, gone);
        try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
        try std.testing.expectEqual(@as(usize, 0), fired);
    }
}

test "tabbableAround splits the tab stops at a node in document order" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<html><body><button id="a" tabindex="2">a</button><div id="at"><button id="b">b</button></div><button id="c" tabindex="1">c</button></body></html>
    , .{});
    defer doc.deinit();
    const around = try doc.tabbableAround(std.testing.allocator, doc.getElementById("at").?);
    defer std.testing.allocator.free(around.ids);
    try std.testing.expectEqualSlices(rt.NodeId, &.{ doc.getElementById("a").?, doc.getElementById("b").?, doc.getElementById("c").? }, around.ids);
    try std.testing.expectEqual(@as(usize, 1), around.before);
}

test "an element that is not visible does not get the focus, also when a listener hides it" {
    const allocator = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(allocator, "<body><input id=\"a\"><input id=\"b\"></body>", .{});
    defer doc.deinit();
    var dispatcher = rt.EventDispatcher.init(allocator, 16);
    defer dispatcher.deinit();
    const Page = struct {
        visible: bool = true,
        asked: usize = 0,
        got: usize = 0,

        fn ask(ctx: *const anyopaque, _: rt.NodeId) anyerror!bool {
            const self: *@This() = @ptrCast(@alignCast(@constCast(ctx)));
            self.asked += 1;
            return self.visible;
        }
        fn hide(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            @as(*@This(), @ptrCast(@alignCast(ctx.?))).visible = false;
        }
        fn count(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            @as(*@This(), @ptrCast(@alignCast(ctx.?))).got += 1;
        }
    };
    var page = Page{};
    const visibility = rt.Dom.Visibility{ .ctx = &page, .ask = Page.ask };
    const a = doc.getElementById("a").?;
    const b = doc.getElementById("b").?;
    for ([_][]const u8{ "focus", "focusin" }) |name| _ = try dispatcher.addEventListener(b, name, Page.count, &page, .{});

    try std.testing.expect(try doc.focusVisibleWithEvents(a, &dispatcher, visibility));
    try std.testing.expectEqual(@as(usize, 1), page.asked);
    page.visible = false;
    try std.testing.expect(!try doc.focusVisibleWithEvents(b, &dispatcher, visibility));
    try std.testing.expectEqual(@as(?rt.NodeId, a), doc.activeElement());

    page.visible = true;
    _ = try dispatcher.addEventListener(a, "focusout", Page.hide, &page, .{});
    _ = try doc.focusVisibleWithEvents(b, &dispatcher, visibility);
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    try std.testing.expectEqual(@as(usize, 0), page.got);
}

test "the focus in a shadow tree is told outside only when it comes or goes" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<input id=o><div id=h><i id=l tabindex=0></i></div>", .{});
    defer doc.deinit();
    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();
    const h = doc.getElementById("h").?;
    const shadow = try doc.attachShadow(h, .open);
    var inner: [2]rt.NodeId = undefined;
    for (&inner, [_][]const u8{ "a", "b" }) |*node, id| {
        node.* = try doc.createElement("input");
        try doc.setAttribute(node.*, "id", id);
        try doc.appendChild(shadow, node.*);
    }
    try doc.appendChild(shadow, try doc.createElement("slot"));

    const Log = struct {
        text: std.ArrayList(u8) = .empty,

        fn on(ctx: ?*anyopaque, ev: *rt.Event, dom: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            const at = if (ev.current_target == dom.root) "d" else dom.getAttribute(ev.current_target, "id") orelse "R";
            const from = if (ev.related_target == rt.none) "-" else dom.getAttribute(ev.related_target, "id").?;
            self.text.print(std.testing.allocator, "{s}{s} {s} {s} {s}", .{ if (self.text.items.len > 0) ", " else "", at, ev.type_name, dom.getAttribute(ev.target, "id").?, from }) catch unreachable;
        }
    };
    var log: Log = .{};
    defer log.text.deinit(std.testing.allocator);
    for ([_]rt.NodeId{ h, shadow, doc.root }) |node| for ([_][]const u8{ "focus", "blur", "focusin", "focusout" }) |name| {
        _ = try disp.addEventListener(node, name, Log.on, &log, .{ .capture = true });
    };
    // What is focused next, or nothing, and what Chrome tells then.
    for ([_][2][]const u8{
        .{ "o", "d focus o -, d focusin o -" },
        .{ "a", "d blur o h, d focusout o h, d focus h o, h focus h o, R focus a o, d focusin h o, h focusin h o, R focusin a o" },
        .{ "b", "R blur a b, R focusout a b, R focus b a, R focusin b a" },
        .{ "l", "d blur h l, h blur h l, R blur b l, d focusout h l, h focusout h l, R focusout b l, d focus l h, h focus l h, R focus l b, d focusin l h, h focusin l h, R focusin l b" },
        .{ "a", "d blur l h, h blur l h, R blur l a, d focusout l h, h focusout l h, R focusout l a, d focus h l, h focus h l, R focus a l, d focusin h l, h focusin h l, R focusin a l" },
        .{ "o", "d blur h o, h blur h o, R blur a o, d focusout h o, h focusout h o, R focusout a o, d focus o h, d focusin o h" },
        .{ "b", "d blur o h, d focusout o h, d focus h o, h focus h o, R focus b o, d focusin h o, h focusin h o, R focusin b o" },
        .{ "", "d blur h -, h blur h -, R blur b -, d focusout h -, h focusout h -, R focusout b -" },
    }) |case| {
        log.text.clearRetainingCapacity();
        const next: ?rt.NodeId = if (case[0].len == 0) null else switch (case[0][0]) {
            'a' => inner[0],
            'b' => inner[1],
            else => doc.getElementById(case[0]).?,
        };
        if (next) |node| _ = try doc.focusWithEvents(node, &disp) else _ = try doc.blurWithEvents(&disp);
        try std.testing.expectEqualStrings(case[1], log.text.items);
    }
}

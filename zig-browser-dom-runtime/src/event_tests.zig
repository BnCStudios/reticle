const std = @import("std");
const rt = @import("dom_runtime");
const shadow_tests = @import("shadow_tests.zig");

const countEvent = shadow_tests.countEvent;

test "W3C event dispatch: capture, target, bubble, preventDefault, stopPropagation, once" {
    const html = "<html><body><div id=\"outer\"><button id=\"btn\">Go</button></div></body></html>";
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const outer = doc.getElementById("outer").?;
    const btn = doc.getElementById("btn").?;

    const Log = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var log = Log{};

    _ = try disp.addEventListener(outer, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('C');
        }
    }.cb, &log, .{ .capture = true });

    _ = try disp.addEventListener(btn, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('T');
            ev.preventDefault();
        }
    }.cb, &log, .{ .once = true });

    _ = try disp.addEventListener(outer, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('B');
        }
    }.cb, &log, .{ .capture = false });

    var ev1 = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    const not_prevented1 = try disp.dispatch(&doc, btn, &ev1);
    try std.testing.expect(!not_prevented1);
    try std.testing.expectEqualStrings("CTB", log.buf[0..log.len]);

    // Second dispatch: `once` target listener should not fire again
    log.len = 0;
    var ev2 = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    const not_prevented2 = try disp.dispatch(&doc, btn, &ev2);
    try std.testing.expect(not_prevented2);
    try std.testing.expectEqualStrings("CB", log.buf[0..log.len]);

    // stopPropagation in capture prevents target & bubble
    _ = try disp.addEventListener(outer, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('S');
            ev.stopPropagation();
        }
    }.cb, &log, .{ .capture = true });
    log.len = 0;
    var ev3 = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    _ = try disp.dispatch(&doc, btn, &ev3);
    try std.testing.expectEqualStrings("CS", log.buf[0..log.len]);
}

test "Event dispatch upgrades: passive listeners, stopImmediatePropagation, CustomEvent, re-entrancy & depth guard" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><div id=\"box\"><button id=\"btn\">OK</button></div></body></html>", .{});
    defer doc.deinit();

    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const btn = doc.getElementById("btn").?;
    const box = doc.getElementById("box").?;

    // 1. Passive listener ignores preventDefault()
    var passive_called = false;
    const passive_id = try disp.addEventListener(btn, "wheel", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const flag: *bool = @ptrCast(@alignCast(ctx.?));
            flag.* = true;
            ev.preventDefault();
        }
    }.cb, &passive_called, .{ .passive = true });

    var wheel_ev = rt.Event{ .type_name = "wheel", .bubbles = true, .cancelable = true };
    const wheel_ok = try disp.dispatch(&doc, btn, &wheel_ev);
    try std.testing.expect(passive_called);
    try std.testing.expect(wheel_ok);
    try std.testing.expect(!wheel_ev.default_prevented);
    try std.testing.expect(disp.removeEventListener(passive_id));

    // 2. stopImmediatePropagation halts remaining listeners on same target & bubble
    const Order = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var ord = Order{};
    const first_cb = struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('1');
            ev.stopImmediatePropagation();
        }
    }.cb;
    _ = try disp.addEventListener(btn, "tap", first_cb, &ord, .{});
    _ = try disp.addEventListener(btn, "tap", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('2');
        }
    }.cb, &ord, .{});
    _ = try disp.addEventListener(box, "tap", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('B');
        }
    }.cb, &ord, .{});

    var tap_ev = rt.Event{ .type_name = "tap", .bubbles = true, .cancelable = true };
    _ = try disp.dispatch(&doc, btn, &tap_ev);
    try std.testing.expectEqualStrings("1", ord.buf[0..ord.len]);

    // removeEventListenerByCallback removes first_cb; second dispatch now runs '2' and bubbles 'B'.
    try std.testing.expect(disp.removeEventListenerByCallback(btn, "tap", first_cb, false));
    ord.len = 0;
    var tap_ev2 = rt.Event{ .type_name = "tap", .bubbles = true, .cancelable = true };
    _ = try disp.dispatch(&doc, btn, &tap_ev2);
    try std.testing.expectEqualStrings("2B", ord.buf[0..ord.len]);

    // 3. Bounded CustomEvent payload
    var big_buf: [rt.max_detail_bytes + 1]u8 = undefined;
    @memset(&big_buf, 'x');
    try std.testing.expectError(
        error.DetailTooLarge,
        rt.CustomEvent.initWithBytes(std.testing.allocator, "ping", &big_buf, true, true),
    );

    var ce = try rt.CustomEvent.initWithBytes(std.testing.allocator, "ping", "{\"ok\":true}", true, true);
    defer ce.deinit();
    var saw_payload = false;
    _ = try disp.addEventListener(box, "ping", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const ok: *bool = @ptrCast(@alignCast(ctx.?));
            switch (ev.detail) {
                .bytes => |b| ok.* = std.mem.eql(u8, b, "{\"ok\":true}"),
                else => {},
            }
        }
    }.cb, &saw_payload, .{});
    _ = try disp.dispatchCustom(&doc, btn, &ce);
    try std.testing.expect(saw_payload);

    // 4. Re-entrant dispatch depth guard
    const Reenter = struct {
        disp: *rt.EventDispatcher,
        target: rt.NodeId,
        hits: usize = 0,
        hit_limit: bool = false,
        fn cb(ctx: ?*anyopaque, _: *rt.Event, d: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.hits += 1;
            var nested = rt.Event{ .type_name = "loop", .bubbles = false, .cancelable = false };
            _ = self.disp.dispatch(d, self.target, &nested) catch |err| {
                if (err == error.DispatchDepthExceeded) self.hit_limit = true;
            };
        }
    };
    var re = Reenter{ .disp = &disp, .target = btn };
    _ = try disp.addEventListener(btn, "loop", Reenter.cb, &re, .{});
    var loop_ev = rt.Event{ .type_name = "loop", .bubbles = false, .cancelable = false };
    _ = try disp.dispatch(&doc, btn, &loop_ev);
    try std.testing.expect(re.hit_limit);
    try std.testing.expectEqual(@as(usize, rt.max_dispatch_depth), re.hits);
}

test "CustomEvent composed/composedPath retargeting and AbortController/AbortSignal cancellation" {
    var doc = try rt.Dom.loadHtml(
        std.testing.allocator,
        "<html><body><div id=\"outer\"><div id=\"open-host\"></div><div id=\"closed-host\"></div></div></body></html>",
        .{},
    );
    defer doc.deinit();

    const outer = doc.getElementById("outer").?;
    const open_host = doc.getElementById("open-host").?;
    const closed_host = doc.getElementById("closed-host").?;

    const open_sr = try doc.attachShadow(open_host, .open);
    const open_btn = try doc.createElement("button");
    try doc.appendChild(open_sr, open_btn);

    const closed_sr = try doc.attachShadow(closed_host, .closed);
    const closed_btn = try doc.createElement("button");
    try doc.appendChild(closed_sr, closed_btn);

    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const Rec = struct {
        seen_outer: bool = false,
        seen_host: bool = false,
        seen_sr: bool = false,
        host_saw_target: rt.NodeId = rt.none,
        sr_saw_target: rt.NodeId = rt.none,
        host_path_len: usize = 0,
        host_saw_inner_in_path: bool = false,
        inner_node: rt.NodeId = rt.none,

        fn onOuter(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const s: *@This() = @ptrCast(@alignCast(ctx.?));
            s.seen_outer = true;
        }
        fn onHost(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const s: *@This() = @ptrCast(@alignCast(ctx.?));
            s.seen_host = true;
            s.host_saw_target = ev.target;
            const p = ev.composedPath();
            s.host_path_len = p.len;
            for (p) |nid| {
                if (nid == s.inner_node) s.host_saw_inner_in_path = true;
            }
        }
        fn onSr(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const s: *@This() = @ptrCast(@alignCast(ctx.?));
            s.seen_sr = true;
            s.sr_saw_target = ev.target;
        }
    };

    // 1. Non-composed CustomEvent stops at ShadowRoot boundary.
    var r1 = Rec{ .inner_node = open_btn };
    _ = try disp.addEventListener(outer, "ping", Rec.onOuter, &r1, .{});
    _ = try disp.addEventListener(open_host, "ping", Rec.onHost, &r1, .{});
    _ = try disp.addEventListener(open_sr, "ping", Rec.onSr, &r1, .{});

    var ce_noncomp = try rt.CustomEvent.init("ping", .{ .bubbles = true, .cancelable = true, .composed = false, .detail = .{ .integer = 7 } });
    defer ce_noncomp.deinit();
    _ = try disp.dispatchCustom(&doc, open_btn, &ce_noncomp);
    try std.testing.expect(r1.seen_sr);
    try std.testing.expectEqual(open_btn, r1.sr_saw_target);
    try std.testing.expect(!r1.seen_host);
    try std.testing.expect(!r1.seen_outer);

    // 2. Composed CustomEvent crosses open ShadowRoot, retargets event.target to host, exposes inner in composedPath().
    r1 = .{ .inner_node = open_btn };
    var ce_comp = try rt.CustomEvent.initWithBytesComposed(std.testing.allocator, "ping", "hi", true, true, true);
    defer ce_comp.deinit();
    _ = try disp.dispatchCustom(&doc, open_btn, &ce_comp);
    try std.testing.expect(r1.seen_sr);
    try std.testing.expect(r1.seen_host);
    try std.testing.expect(r1.seen_outer);
    try std.testing.expectEqual(open_btn, r1.sr_saw_target);
    try std.testing.expectEqual(open_host, r1.host_saw_target);
    try std.testing.expect(r1.host_saw_inner_in_path);
    // composedPath() is empty outside dispatch.
    try std.testing.expectEqual(@as(usize, 0), ce_comp.asEvent().composedPath().len);

    // 3. Composed event from closed ShadowRoot crosses to host & retargets, but hides closed nodes from composedPath().
    var r2 = Rec{ .inner_node = closed_btn };
    _ = try disp.addEventListener(closed_host, "cping", Rec.onHost, &r2, .{});
    _ = try disp.addEventListener(closed_sr, "cping", Rec.onSr, &r2, .{});
    var c_ev = rt.Event{ .type_name = "cping", .bubbles = true, .cancelable = true, .composed = true };
    _ = try disp.dispatch(&doc, closed_btn, &c_ev);
    try std.testing.expect(r2.seen_sr);
    try std.testing.expect(r2.seen_host);
    try std.testing.expectEqual(closed_host, r2.host_saw_target);
    try std.testing.expect(!r2.host_saw_inner_in_path);

    // 4. AbortController / AbortSignal listener cancellation (pre-aborted, normal abort, re-entrant abort).
    var ac = rt.AbortController.init();
    var abort_cb_fired = false;
    try std.testing.expect(ac.signal().addAbortCallback(struct {
        fn onAbort(ctx: ?*anyopaque, sig: *const rt.AbortSignal) void {
            const flag: *bool = @ptrCast(@alignCast(ctx.?));
            if (sig.aborted and sig.reason != null and std.mem.eql(u8, sig.reason.?, "stop")) {
                flag.* = true;
            }
        }
    }.onAbort, &abort_cb_fired));

    var hits: usize = 0;
    const lid = try disp.addEventListener(outer, "sigtest", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const h: *usize = @ptrCast(@alignCast(ctx.?));
            h.* += 1;
        }
    }.cb, &hits, .{ .signal = ac.signal() });
    try std.testing.expect(lid != 0);

    var sev = rt.Event{ .type_name = "sigtest", .bubbles = false };
    _ = try disp.dispatch(&doc, outer, &sev);
    try std.testing.expectEqual(@as(usize, 1), hits);

    ac.abort("stop");
    try std.testing.expect(abort_cb_fired);
    _ = try disp.dispatch(&doc, outer, &sev);
    try std.testing.expectEqual(@as(usize, 1), hits);

    // Adding with an already-aborted signal is a no-op returning 0.
    const skipped = try disp.addEventListener(outer, "sigtest", struct {
        fn cb(_: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {}
    }.cb, null, .{ .signal = ac.signal() });
    try std.testing.expectEqual(@as(u64, 0), skipped);
}

test "input payload, trust, and origin reach listeners; script events default to untrusted" {
    const allocator = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(allocator, "<body><input id=\"a\"><input id=\"b\"></body>", .{});
    defer doc.deinit();
    var dispatcher = rt.EventDispatcher.init(allocator, 16);
    defer dispatcher.deinit();
    const a = doc.getElementById("a").?;

    const Seen = struct {
        x: f64 = 0,
        buttons: u16 = 0,
        shift: bool = false,
        trusted: ?bool = null,
        origin: rt.EventOrigin = .none,

        fn on(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.trusted = ev.is_trusted;
            self.origin = ev.origin;
            switch (ev.payload) {
                .pointer => |p| {
                    self.x = p.client_x;
                    self.buttons = p.buttons;
                    self.shift = p.modifiers.shift;
                },
                else => {},
            }
        }
    };
    var seen = Seen{};
    for ([_][]const u8{ "mousedown", "custom", "focus" }) |name| {
        _ = try dispatcher.addEventListener(a, name, Seen.on, &seen, .{});
    }

    var press = rt.Event{
        .type_name = "mousedown",
        .payload = .{ .pointer = .{ .client_x = 12.5, .buttons = 1, .modifiers = .{ .shift = true } } },
        .is_trusted = true,
        .origin = .agent,
    };
    _ = try dispatcher.dispatch(&doc, a, &press);
    try std.testing.expectEqual(@as(f64, 12.5), seen.x);
    try std.testing.expectEqual(@as(u16, 1), seen.buttons);
    try std.testing.expect(seen.shift);
    try std.testing.expect(seen.trusted.?);
    try std.testing.expectEqual(rt.EventOrigin.agent, seen.origin);

    var custom = rt.Event{ .type_name = "custom" };
    _ = try dispatcher.dispatch(&doc, a, &custom);
    try std.testing.expect(!seen.trusted.?);
    try std.testing.expectEqual(rt.EventOrigin.none, seen.origin);

    try std.testing.expect(try doc.focusWithEvents(a, &dispatcher));
    try std.testing.expect(seen.trusted.?);

    // The bit order is the CDP `modifiers` field: Alt=1, Ctrl=2, Meta=4, Shift=8.
    try std.testing.expectEqual(rt.Modifiers{ .ctrl = true, .shift = true }, @as(rt.Modifiers, @bitCast(@as(u8, 10))));
}

test "capturing listeners on the target run before the others" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><button id=\"btn\">Go</button></body></html>", .{});
    defer doc.deinit();
    var disp = rt.EventDispatcher.init(std.testing.allocator, 8);
    defer disp.deinit();
    const btn = doc.getElementById("btn").?;
    const Log = struct {
        buf: [8]u8 = @splat(0),
        len: usize = 0,
        fn on(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *@This() = @ptrCast(@alignCast(ctx.?));
            l.buf[l.len] = if (ev.phase == .at_target) 'b' else '?';
            l.len += 1;
        }
        fn onCapture(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *@This() = @ptrCast(@alignCast(ctx.?));
            l.buf[l.len] = if (ev.phase == .at_target) 'c' else '?';
            l.len += 1;
        }
        fn stop(_: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            ev.stopPropagation();
        }
    };
    var log = Log{};
    _ = try disp.addEventListener(btn, "click", Log.on, &log, .{});
    _ = try disp.addEventListener(btn, "click", Log.onCapture, &log, .{ .capture = true });
    var ev = rt.Event{ .type_name = "click" };
    _ = try disp.dispatch(&doc, btn, &ev);
    try std.testing.expectEqualStrings("cb", log.buf[0..log.len]);

    // Stopping propagation while capturing leaves out the target's other listeners.
    _ = try disp.addEventListener(btn, "click", Log.stop, null, .{ .capture = true });
    log.len = 0;
    var stopped = rt.Event{ .type_name = "click" };
    _ = try disp.dispatch(&doc, btn, &stopped);
    try std.testing.expectEqualStrings("c", log.buf[0..log.len]);
}

test "an event path that is too long is an error and not a shorter path" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body></body>", .{});
    defer dom.deinit();
    var events = rt.EventDispatcher.init(std.testing.allocator, 8);
    defer events.deinit();
    var count: usize = 0;
    _ = try events.addEventListener(dom.root, "ping", countEvent, &count, .{});

    // Every host has a deep slot, through which an event of its child passes.
    var parent = dom.body_id;
    for (1..7) |hosts| {
        const host = try dom.createElement("div");
        try dom.appendChild(parent, host);
        var at = try dom.attachShadow(host, .open);
        for (0..199) |_| {
            const next = try dom.createElement("b");
            try dom.appendChild(at, next);
            at = next;
        }
        try dom.appendChild(at, try dom.createElement("slot"));
        parent = try dom.createElement("div");
        try dom.appendChild(host, parent);
        var event = rt.Event{ .type_name = "ping", .bubbles = true };
        // For each host: its child, the slot, 199 elements, the shadow root. The next host is one more.
        const path = 4 + hosts * 203 - 1;
        count = 0;
        if (path > rt.max_event_path) {
            try std.testing.expectError(error.EventPathLimitExceeded, events.dispatch(&dom, parent, &event));
        } else {
            _ = try events.dispatch(&dom, parent, &event);
        }
        try std.testing.expectEqual(@as(usize, @intFromBool(path <= rt.max_event_path)), count);
    }
}

test "a handler of the embedder runs at its place among the listeners" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><button id=\"btn\">Go</button></body></html>", .{});
    defer doc.deinit();
    var disp = rt.EventDispatcher.init(std.testing.allocator, 8);
    defer disp.deinit();
    const btn = doc.getElementById("btn").?;
    const Page = struct {
        log: [16]u8 = @splat(0),
        len: usize = 0,
        node: rt.NodeId,
        place: ?u64 = null,
        stops: bool = false,

        fn note(self: *@This(), c: u8) void {
            self.log[self.len] = c;
            self.len += 1;
        }
        fn onA(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            @as(*@This(), @ptrCast(@alignCast(ctx.?))).note('a');
        }
        fn onB(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            @as(*@This(), @ptrCast(@alignCast(ctx.?))).note('b');
        }
        fn find(_: *anyopaque, type_name: []const u8) ?u16 {
            return if (std.mem.eql(u8, type_name, "click")) 3 else null;
        }
        fn placeOf(ctx: *anyopaque, target: rt.NodeId, handler: u16) anyerror!?u64 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqual(3, handler);
            return if (target == self.node) self.place else null;
        }
        fn run(ctx: *anyopaque, event: *rt.Event, handler: u16, place: u64) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqual(3, handler);
            try std.testing.expectEqual(self.place, place);
            try std.testing.expectEqual(self.node, event.current_target);
            try std.testing.expect(event.composedPath().len > 0);
            self.note('h');
            if (self.stops) event.stopImmediatePropagation();
        }
    };
    var state: Page = .{ .node = btn };
    disp.handlers = .{ .ctx = &state, .find = Page.find, .place = Page.placeOf, .run = Page.run };
    _ = try disp.addEventListener(btn, "click", Page.onA, &state, .{});
    const between = disp.takeId();
    _ = try disp.addEventListener(btn, "click", Page.onB, &state, .{});
    for ([_]struct { rt.NodeId, ?u64, bool, []const u8, []const u8 }{
        .{ btn, null, false, "click", "ab" },
        .{ btn, 0, false, "click", "hab" },
        .{ btn, between, false, "click", "ahb" },
        .{ btn, disp.takeId(), false, "click", "abh" },
        .{ btn, between, true, "click", "ah" },
        .{ btn, 0, false, "other", "" },
        .{ doc.body_id, 0, false, "click", "abh" },
        .{ rt.window, 0, false, "click", "abh" },
    }) |case| {
        const node, const place, const stops, const type_name, const expected = case;
        errdefer std.debug.print("expected {s}, got {s}\n", .{ expected, state.log[0..state.len] });
        state = .{ .node = node, .place = place, .stops = stops };
        var ev = rt.Event{ .type_name = type_name, .bubbles = true };
        _ = try disp.dispatch(&doc, btn, &ev);
        try std.testing.expectEqualStrings(expected, state.log[0..state.len]);
    }
    // The document is replaced, the embedder stays.
    disp.clear();
    try std.testing.expect(disp.handlers != null);
}

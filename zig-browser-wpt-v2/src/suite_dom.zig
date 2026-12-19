//! WPT-style DOM Runtime conformance suite (selectors, events, mutations, forms, session).

const std = @import("std");
const rt = @import("dom_runtime_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectStr = runner.expectStr;

fn testSelectorMatchingAndMutations(allocator: std.mem.Allocator) !void {
    const html =
        \\<!doctype html>
        \\<html><body>
        \\  <main id="root">
        \\    <ul class="items">
        \\      <li class="row active" data-k="1">Alpha</li>
        \\      <li class="row" data-k="2">Beta</li>
        \\    </ul>
        \\  </main>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const gen0 = doc.generation;
    const rows = try doc.querySelectorAll(allocator, "#root > ul.items li.row");
    defer allocator.free(rows);
    try expectEq(usize, 2, rows.len);

    const active = (try doc.querySelector(allocator, "li.row.active[data-k=\"1\"]")) orelse return error.MissingActive;
    try expectEq(rt.NodeId, rows[0], active);

    const cl = doc.classList(rows[1]);
    try expect(try cl.add("selected"));
    try expect(cl.contains("selected"));
    try expect(doc.generation > gen0);

    const ul = (try doc.querySelector(allocator, "ul.items")).?;
    const li3 = try doc.createElement("li");
    try doc.setAttribute(li3, "class", "row");
    try doc.setTextContent(li3, "Gamma");
    try doc.appendChild(ul, li3);

    const all_rows = try doc.getElementsByClassName(allocator, "row");
    defer allocator.free(all_rows);
    try expectEq(usize, 3, all_rows.len);
}

fn testEventCaptureTargetBubbleAndStopPropagation(allocator: std.mem.Allocator) !void {
    const html = "<html><body><section id=\"sec\"><div id=\"wrap\"><button id=\"btn\">Click</button></div></section></body></html>";
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    var disp = rt.EventDispatcher.init(allocator, 64);
    defer disp.deinit();

    const sec = doc.getElementById("sec").?;
    const wrap = doc.getElementById("wrap").?;
    const btn = doc.getElementById("btn").?;

    const Trace = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var trace = Trace{};

    _ = try disp.addEventListener(sec, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('1');
        }
    }.cb, &trace, .{ .capture = true });

    _ = try disp.addEventListener(wrap, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('2');
        }
    }.cb, &trace, .{ .capture = true });

    _ = try disp.addEventListener(btn, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('T');
            ev.preventDefault();
        }
    }.cb, &trace, .{});

    _ = try disp.addEventListener(wrap, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('B');
            ev.stopPropagation();
        }
    }.cb, &trace, .{});

    // Must not fire because wrap stops propagation during bubble.
    _ = try disp.addEventListener(sec, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('X');
        }
    }.cb, &trace, .{});

    var ev = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    const not_prevented = try disp.dispatch(&doc, btn, &ev);
    try expect(!not_prevented);
    try expectStr("12TB", trace.buf[0..trace.len]);
}

fn testFormsStateAndSubmission(allocator: std.mem.Allocator) !void {
    const html =
        \\<html><body>
        \\  <form id="f" action="/settings" method="post">
        \\    <input id="user" name="username" type="text" value="alice">
        \\    <input id="opt" name="notify" type="checkbox" value="yes">
        \\    <select id="theme" name="theme">
        \\      <option value="light">Light</option>
        \\      <option value="dark">Dark</option>
        \\    </select>
        \\    <button id="save" name="action" value="save" type="submit">Save</button>
        \\  </form>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const f_id = doc.getElementById("f").?;
    const user_id = doc.getElementById("user").?;
    const opt_id = doc.getElementById("opt").?;
    const theme_id = doc.getElementById("theme").?;
    const save_id = doc.getElementById("save").?;

    try rt.forms.setValue(&doc, user_id, "bob");
    try expect(rt.forms.toggleControl(&doc, opt_id));
    try expect(rt.forms.isChecked(&doc, opt_id));
    try expect(rt.forms.setSelectedIndex(&doc, theme_id, 1));
    try expectEq(?usize, 1, rt.forms.getSelectedIndex(&doc, theme_id));

    var req = try rt.forms.buildSubmission(allocator, &doc, f_id, save_id, "https://example.test/app/", null);
    defer req.deinit(allocator);

    try expectStr("https://example.test/settings", req.url);
    try expect(std.mem.indexOf(u8, req.body, "username=bob") != null);
    try expect(std.mem.indexOf(u8, req.body, "notify=yes") != null);
    try expect(std.mem.indexOf(u8, req.body, "theme=dark") != null);
}

fn testMutationObserverApi(_: std.mem.Allocator) !void {
    if (!@hasDecl(rt, "MutationObserver")) return error.UnsupportedMutationObserver;
}

fn testFocusTabindexApi(_: std.mem.Allocator) !void {
    if (!@hasDecl(rt.Dom, "focus") or !@hasDecl(rt.Dom, "activeElement")) {
        return error.UnsupportedFocusManagement;
    }
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .dom_runtime,
        .id = "dom/selectors-and-mutations",
        .name = "querySelector/All, classList, createElement, appendChild, generation tracking",
        .run_fn = testSelectorMatchingAndMutations,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/events-capture-bubble-stop",
        .name = "W3C Event capture, target, bubble, preventDefault, and stopPropagation",
        .run_fn = testEventCaptureTargetBubbleAndStopPropagation,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/forms-state-and-submission",
        .name = "Form controls state mutation (input/checkbox/select) and POST submission",
        .run_fn = testFormsStateAndSubmission,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/mutation-observer",
        .name = "W3C MutationObserver subtree/attribute delivery",
        .expected_xfail = true,
        .xfail_reason = "zig-browser-dom-runtime-v2 tracks Dom.generation but does not yet expose MutationObserver (repro: @hasDecl(dom_runtime_v2, 'MutationObserver'))",
        .run_fn = testMutationObserverApi,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/focus-tabindex",
        .name = "Document activeElement focus and tabindex traversal",
        .expected_xfail = true,
        .xfail_reason = "zig-browser-dom-runtime-v2 does not yet expose Dom.focus/activeElement tabindex management (repro: @hasDecl(Dom, 'focus'))",
        .run_fn = testFocusTabindexApi,
    },
};

const std = @import("std");
const devtools = @import("devtools");
const dom_rt = @import("dom_runtime");

comptime {
    _ = @import("json_rpc_tests.zig");
    _ = @import("text_tests.zig");
}

fn parseJson(allocator: std.mem.Allocator, raw: []const u8) !std.json.Parsed(std.json.Value) {
    return std.json.parseFromSlice(std.json.Value, allocator, raw, .{ .allocate = .alloc_always });
}

test "full multi-command CDP session: Page, DOM, CSS, Runtime, Input, Accessibility, Screenshot" {
    const allocator = std.testing.allocator;
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    // 1. Page.enable & Runtime.enable
    {
        const r1 = try sess.handleMessage("{\"id\":1,\"method\":\"Page.enable\"}");
        defer allocator.free(r1);
        const r2 = try sess.handleMessage("{\"id\":2,\"method\":\"Runtime.enable\"}");
        defer allocator.free(r2);
        try std.testing.expect(std.mem.indexOf(u8, r1, "\"result\":{}") != null);
        try std.testing.expect(std.mem.indexOf(u8, r2, "\"result\":{}") != null);
    }

    // 2. Page.setDocumentContent
    {
        const cmd =
            \\{"id":3,"method":"Page.setDocumentContent","params":{"frameId":"main-frame","html":"<!doctype html><html><head><title>Demo App</title><style>#card { width: 200px; height: 80px; padding: 10px; border: 2px solid #000; margin: 4px; background-color: #336699; color: #ffffff; }</style></head><body><main><h1 id=\"title\">Hello CDP</h1><div id=\"card\" style=\"font-size: 18px;\">Box</div><button id=\"go\" aria-label=\"Run Action\">Go</button><input id=\"chk\" type=\"checkbox\" name=\"agree\"/><input id=\"txt\" type=\"text\" value=\"hi\"/></main></body></html>"}}
        ;
        const resp = try sess.handleMessage(cmd);
        defer allocator.free(resp);
        try std.testing.expect(std.mem.indexOf(u8, resp, "\"result\":{}") != null);

        // Expect DOM.documentUpdated and Page.loadEventFired queued
        try std.testing.expectEqual(@as(usize, 2), sess.events.len());
        const ev1 = sess.events.popFront().?;
        defer allocator.free(ev1);
        const ev2 = sess.events.popFront().?;
        defer allocator.free(ev2);
        try std.testing.expect(std.mem.indexOf(u8, ev1, "DOM.documentUpdated") != null);
        try std.testing.expect(std.mem.indexOf(u8, ev2, "Page.loadEventFired") != null);
    }

    // 3. Page.getFrameTree & DOM.getDocument
    {
        const ft = try sess.handleMessage("{\"id\":4,\"method\":\"Page.getFrameTree\"}");
        defer allocator.free(ft);
        try std.testing.expect(std.mem.indexOf(u8, ft, "\"main-frame\"") != null);

        const doc_resp = try sess.handleMessage("{\"id\":5,\"method\":\"DOM.getDocument\",\"params\":{\"depth\":3}}");
        defer allocator.free(doc_resp);
        try std.testing.expect(std.mem.indexOf(u8, doc_resp, "\"#document\"") != null);
    }

    // 4. DOM.querySelector, DOM.querySelectorAll, DOM.setAttributeValue, DOM.getOuterHTML
    var card_node_id: i64 = 0;
    var chk_node_id: i64 = 0;
    var txt_node_id: i64 = 0;
    {
        const q1 = try sess.handleMessage("{\"id\":6,\"method\":\"DOM.querySelector\",\"params\":{\"selector\":\"#card\"}}");
        defer allocator.free(q1);
        var p1 = try parseJson(allocator, q1);
        defer p1.deinit();
        card_node_id = p1.value.object.get("result").?.object.get("nodeId").?.integer;
        try std.testing.expect(card_node_id > 0);

        const q_all = try sess.handleMessage("{\"id\":7,\"method\":\"DOM.querySelectorAll\",\"params\":{\"selector\":\"input\"}}");
        defer allocator.free(q_all);
        var p_all = try parseJson(allocator, q_all);
        defer p_all.deinit();
        const ids = p_all.value.object.get("result").?.object.get("nodeIds").?.array;
        try std.testing.expectEqual(@as(usize, 2), ids.items.len);
        chk_node_id = ids.items[0].integer;
        txt_node_id = ids.items[1].integer;

        const set_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":8,\"method\":\"DOM.setAttributeValue\",\"params\":{{\"nodeId\":{d},\"name\":\"data-state\",\"value\":\"ready\"}}}}",
            .{card_node_id},
        );
        defer allocator.free(set_cmd);
        const set_resp = try sess.handleMessage(set_cmd);
        defer allocator.free(set_resp);
        try std.testing.expect(std.mem.indexOf(u8, set_resp, "\"result\":{}") != null);
        sess.events.clear();

        const outer_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":9,\"method\":\"DOM.getOuterHTML\",\"params\":{{\"nodeId\":{d}}}}}",
            .{card_node_id},
        );
        defer allocator.free(outer_cmd);
        const outer_resp = try sess.handleMessage(outer_cmd);
        defer allocator.free(outer_resp);
        try std.testing.expect(std.mem.indexOf(u8, outer_resp, "data-state=\\\"ready\\\"") != null);
    }

    // 5. DOM.getBoxModel
    var chk_center_x: f64 = 0;
    var chk_center_y: f64 = 0;
    {
        const bm_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":10,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}",
            .{card_node_id},
        );
        defer allocator.free(bm_cmd);
        const bm_resp = try sess.handleMessage(bm_cmd);
        defer allocator.free(bm_resp);
        var p = try parseJson(allocator, bm_resp);
        defer p.deinit();
        const model = p.value.object.get("result").?.object.get("model").?.object;
        try std.testing.expectEqual(@as(usize, 8), model.get("content").?.array.items.len);
        try std.testing.expectEqual(@as(usize, 8), model.get("padding").?.array.items.len);
        try std.testing.expectEqual(@as(usize, 8), model.get("border").?.array.items.len);
        try std.testing.expectEqual(@as(usize, 8), model.get("margin").?.array.items.len);
        try std.testing.expect(model.get("width").?.integer >= 200);
        try std.testing.expect(model.get("height").?.integer >= 80);

        // Also locate checkbox center for mouse click test
        const chk_bm_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":11,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}",
            .{chk_node_id},
        );
        defer allocator.free(chk_bm_cmd);
        const chk_bm_resp = try sess.handleMessage(chk_bm_cmd);
        defer allocator.free(chk_bm_resp);
        var cp = try parseJson(allocator, chk_bm_resp);
        defer cp.deinit();
        const border = cp.value.object.get("result").?.object.get("model").?.object.get("border").?.array.items;
        const x0 = switch (border[0]) {
            .float => |f| f,
            .integer => |i| @as(f64, @floatFromInt(i)),
            else => 0,
        };
        const y0 = switch (border[1]) {
            .float => |f| f,
            .integer => |i| @as(f64, @floatFromInt(i)),
            else => 0,
        };
        const x1 = switch (border[4]) {
            .float => |f| f,
            .integer => |i| @as(f64, @floatFromInt(i)),
            else => 0,
        };
        const y1 = switch (border[5]) {
            .float => |f| f,
            .integer => |i| @as(f64, @floatFromInt(i)),
            else => 0,
        };
        chk_center_x = (x0 + x1) * 0.5;
        chk_center_y = (y0 + y1) * 0.5;
    }

    // 6. CSS.getComputedStyleForNode & CSS.getMatchedStylesForNode
    {
        const cs_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":12,\"method\":\"CSS.getComputedStyleForNode\",\"params\":{{\"nodeId\":{d}}}}}",
            .{card_node_id},
        );
        defer allocator.free(cs_cmd);
        const cs_resp = try sess.handleMessage(cs_cmd);
        defer allocator.free(cs_resp);
        try std.testing.expect(std.mem.indexOf(u8, cs_resp, "\"font-size\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, cs_resp, "\"18px\"") != null);

        const ms_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":13,\"method\":\"CSS.getMatchedStylesForNode\",\"params\":{{\"nodeId\":{d}}}}}",
            .{card_node_id},
        );
        defer allocator.free(ms_cmd);
        const ms_resp = try sess.handleMessage(ms_cmd);
        defer allocator.free(ms_resp);
        try std.testing.expect(std.mem.indexOf(u8, ms_resp, "\"#card\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, ms_resp, "\"inlineStyle\"") != null);
    }

    // 7. Runtime.evaluate (value + console event + exceptionDetails)
    {
        const r_ok = try sess.handleMessage("{\"id\":14,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"console.log('ping'); 6 * 7\"}}");
        defer allocator.free(r_ok);
        var p = try parseJson(allocator, r_ok);
        defer p.deinit();
        const res = p.value.object.get("result").?.object.get("result").?.object;
        try std.testing.expectEqualStrings("number", res.get("type").?.string);
        try std.testing.expectEqual(@as(i64, 42), res.get("value").?.integer);

        // Console.messageAdded emitted
        const cev = sess.events.popFront().?;
        defer allocator.free(cev);
        try std.testing.expect(std.mem.indexOf(u8, cev, "Console.messageAdded") != null);
        try std.testing.expect(std.mem.indexOf(u8, cev, "ping") != null);

        const r_err = try sess.handleMessage("{\"id\":15,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"throw new Error('boom')\"}}");
        defer allocator.free(r_err);
        try std.testing.expect(std.mem.indexOf(u8, r_err, "\"exceptionDetails\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, r_err, "boom") != null);

        // Every other failure is named, also in a microtask and after an exception.
        for ([_][2][]const u8{
            .{ "1 +", "exceptionDetails" },
            .{ "while (true) {}", "InstructionLimitExceeded" },
            .{ "Promise.resolve().then(function() { while (true) {} }); 1", "InstructionLimitExceeded" },
        }) |case| {
            const request = try std.fmt.allocPrint(allocator, "{{\"id\":16,\"method\":\"Runtime.evaluate\",\"params\":{{\"expression\":\"{s}\"}}}}", .{case[0]});
            defer allocator.free(request);
            const failed = try sess.handleMessage(request);
            defer allocator.free(failed);
            try std.testing.expect(std.mem.indexOf(u8, failed, "\"exceptionDetails\"") != null);
            try std.testing.expect(std.mem.indexOf(u8, failed, case[1]) != null);
            try std.testing.expectEqual(null, std.mem.indexOf(u8, failed, "boom"));
        }
    }

    // 8. Input.dispatchMouseEvent (hit-test + DOM listener + checkbox toggle) & Input.dispatchKeyEvent
    {
        var clicked: bool = false;
        _ = try sess.dispatcher.addEventListener(@intCast(chk_node_id), "click", struct {
            fn onClick(ctx: ?*anyopaque, _: *dom_rt.Event, _: *dom_rt.Dom) void {
                const flag: *bool = @ptrCast(@alignCast(ctx.?));
                flag.* = true;
            }
        }.onClick, &clicked, .{});

        const press_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":16,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mousePressed\",\"button\":\"left\",\"x\":{d:.2},\"y\":{d:.2}}}}}",
            .{ chk_center_x, chk_center_y },
        );
        defer allocator.free(press_cmd);
        const r_press = try sess.handleMessage(press_cmd);
        defer allocator.free(r_press);

        const rel_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":17,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mouseReleased\",\"button\":\"left\",\"x\":{d:.2},\"y\":{d:.2}}}}}",
            .{ chk_center_x, chk_center_y },
        );
        defer allocator.free(rel_cmd);
        const r_rel = try sess.handleMessage(rel_cmd);
        defer allocator.free(r_rel);

        try std.testing.expect(clicked);
        try std.testing.expect(dom_rt.forms.isChecked(&sess.doc, @intCast(chk_node_id)));

        // Focus alone leaves the caret at the start.
        sess.focused_node = @intCast(txt_node_id);
        const key_resp = try sess.handleMessage("{\"id\":18,\"method\":\"Input.dispatchKeyEvent\",\"params\":{\"type\":\"keyDown\",\"key\":\"!\",\"text\":\"!\"}}");
        defer allocator.free(key_resp);
        const typed_val = try dom_rt.forms.getValue(&sess.doc, allocator, @intCast(txt_node_id));
        defer allocator.free(typed_val);
        try std.testing.expectEqualStrings("!hi", typed_val);
    }

    // 9. Accessibility.getFullAXTree
    {
        const ax_resp = try sess.handleMessage("{\"id\":19,\"method\":\"Accessibility.getFullAXTree\"}");
        defer allocator.free(ax_resp);
        try std.testing.expect(std.mem.indexOf(u8, ax_resp, "\"RootWebArea\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, ax_resp, "\"Demo App\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, ax_resp, "\"Run Action\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, ax_resp, "\"checkbox\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, ax_resp, "\"boundingBox\"") != null);
    }

    // 10. Emulation.setDeviceMetricsOverride + Page.captureScreenshot (verify base64 PNG decode & IHDR)
    {
        const vp_resp = try sess.handleMessage("{\"id\":20,\"method\":\"Emulation.setDeviceMetricsOverride\",\"params\":{\"width\":320,\"height\":200,\"deviceScaleFactor\":1,\"mobile\":false}}");
        defer allocator.free(vp_resp);
        try std.testing.expect(std.mem.indexOf(u8, vp_resp, "\"result\":{}") != null);

        const shot_resp = try sess.handleMessage("{\"id\":21,\"method\":\"Page.captureScreenshot\"}");
        defer allocator.free(shot_resp);
        var p = try parseJson(allocator, shot_resp);
        defer p.deinit();
        const b64 = p.value.object.get("result").?.object.get("data").?.string;
        const dec_len = try std.base64.standard.Decoder.calcSizeForSlice(b64);
        const png = try allocator.alloc(u8, dec_len);
        defer allocator.free(png);
        try std.base64.standard.Decoder.decode(png, b64);

        try std.testing.expect(png.len >= 24);
        try std.testing.expectEqualSlices(u8, "\x89PNG\r\n\x1a\n", png[0..8]);
        const png_w = std.mem.readInt(u32, png[16..20], .big);
        const png_h = std.mem.readInt(u32, png[20..24], .big);
        try std.testing.expectEqual(@as(u32, 320), png_w);
        try std.testing.expectEqual(@as(u32, 200), png_h);
    }
}

test "Page.navigate supports data URLs, about:blank, and virtual routes" {
    const allocator = std.testing.allocator;
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();
    try sess.addVirtualRoute("https://app.local/dash", "<html><body><h1 id=\"h\">Dashboard</h1></body></html>");

    const r1 = try sess.handleMessage("{\"id\":1,\"method\":\"Page.navigate\",\"params\":{\"url\":\"data:text/html,%3Cp%20id%3D%22p1%22%3EHi%3C%2Fp%3E\"}}");
    defer allocator.free(r1);
    try std.testing.expect(std.mem.indexOf(u8, r1, "\"frameId\":\"main-frame\"") != null);
    try std.testing.expect(sess.doc.getElementById("p1") != null);

    const r2 = try sess.handleMessage("{\"id\":2,\"method\":\"Page.navigate\",\"params\":{\"url\":\"https://app.local/dash\"}}");
    defer allocator.free(r2);
    try std.testing.expect(sess.doc.getElementById("h") != null);

    const r3 = try sess.handleMessage("{\"id\":3,\"method\":\"Page.navigate\",\"params\":{\"url\":\"about:blank\"}}");
    defer allocator.free(r3);
    try std.testing.expect(sess.doc.getElementById("h") == null);
}

test "negative cases: malformed JSON, unknown method, invalid params, viewport bounds" {
    const allocator = std.testing.allocator;
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    const r_parse = try sess.handleMessage("{not valid json");
    defer allocator.free(r_parse);
    try std.testing.expect(std.mem.indexOf(u8, r_parse, "-32700") != null);

    const r_unknown = try sess.handleMessage("{\"id\":2,\"method\":\"Foo.bar\"}");
    defer allocator.free(r_unknown);
    try std.testing.expect(std.mem.indexOf(u8, r_unknown, "-32601") != null);

    const r_vp = try sess.handleMessage("{\"id\":3,\"method\":\"Page.setViewportSize\",\"params\":{\"width\":99999,\"height\":100}}");
    defer allocator.free(r_vp);
    try std.testing.expect(std.mem.indexOf(u8, r_vp, "-32602") != null);
}

test "FailingAllocator OOM sweep produces zero leaks" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var sess = try devtools.DevToolsSession.init(allocator, .{});
            defer sess.deinit();

            const r1 = try sess.handleMessage("{\"id\":1,\"method\":\"Page.setDocumentContent\",\"params\":{\"html\":\"<html><body><div id=\\\"a\\\">Hi</div></body></html>\"}}");
            allocator.free(r1);
            const r2 = try sess.handleMessage("{\"id\":2,\"method\":\"DOM.querySelector\",\"params\":{\"selector\":\"#a\"}}");
            allocator.free(r2);
            const r3 = try sess.handleMessage("{\"id\":3,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"1 + 2\"}}");
            allocator.free(r3);
        }
    }.run, .{});
}

const EventLog = struct {
    buf: [512]u8 = undefined,
    len: usize = 0,
    cancel: []const u8 = "",

    fn on(ctx: ?*anyopaque, ev: *dom_rt.Event, _: *dom_rt.Dom) void {
        const self: *EventLog = @ptrCast(@alignCast(ctx.?));
        if (std.mem.eql(u8, ev.type_name, self.cancel)) ev.preventDefault();
        const part = std.fmt.bufPrint(self.buf[self.len..], "{s} ", .{ev.type_name}) catch return;
        self.len += part.len;
    }

    fn listen(self: *EventLog, sess: *devtools.DevToolsSession, node: dom_rt.NodeId) !void {
        const types = [_][]const u8{ "pointerdown", "mousedown", "focus", "pointerup", "mouseup", "click", "keydown", "keypress", "beforeinput", "input", "change", "keyup" };
        for (types) |name| _ = try sess.dispatcher.addEventListener(node, name, on, self, .{});
    }

    fn take(self: *EventLog) []const u8 {
        defer self.len = 0;
        return std.mem.trimEnd(u8, self.buf[0..self.len], " ");
    }
};

fn sendOk(sess: *devtools.DevToolsSession, comptime fmt: []const u8, args: anytype) !void {
    const allocator = std.testing.allocator;
    const request = try std.fmt.allocPrint(allocator, fmt, args);
    defer allocator.free(request);
    const response = try sess.handleMessage(request);
    defer allocator.free(response);
    try std.testing.expect(std.mem.indexOf(u8, response, "\"result\":{}") != null);
}

fn expectFieldValue(sess: *devtools.DevToolsSession, node: dom_rt.NodeId, expected: []const u8) !void {
    const value = try dom_rt.forms.getValue(&sess.doc, std.testing.allocator, node);
    defer std.testing.allocator.free(value);
    try std.testing.expectEqualStrings(expected, value);
}

test "session input uses the shared translator: order, DOM.focus, insertText, and cancelled keydown" {
    const allocator = std.testing.allocator;
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();
    try sendOk(&sess, "{{\"id\":1,\"method\":\"Page.setDocumentContent\",\"params\":{{\"html\":\"<body><input id='t'><input id='c' type='checkbox'><p id='p'>x</p></body>\"}}}}", .{});
    const field = sess.doc.getElementById("t").?;
    const check = sess.doc.getElementById("c").?;
    var log = EventLog{};
    try log.listen(&sess, field);
    try log.listen(&sess, check);

    const page_box = try std.fmt.allocPrint(allocator, "{{\"id\":2,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}", .{check});
    defer allocator.free(page_box);
    const box_resp = try sess.handleMessage(page_box);
    defer allocator.free(box_resp);
    var parsed = try parseJson(allocator, box_resp);
    defer parsed.deinit();
    const border = parsed.value.object.get("result").?.object.get("model").?.object.get("border").?.array.items;
    const num = struct {
        fn of(v: std.json.Value) f64 {
            return switch (v) {
                .integer => |i| @floatFromInt(i),
                .float => |f| f,
                else => 0,
            };
        }
    }.of;
    const x = (num(border[0]) + num(border[4])) / 2;
    const y = (num(border[1]) + num(border[5])) / 2;
    for ([_][]const u8{ "mousePressed", "mouseReleased" }) |kind| {
        try sendOk(&sess, "{{\"id\":3,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"{s}\",\"button\":\"left\",\"x\":{d:.2},\"y\":{d:.2}}}}}", .{ kind, x, y });
    }
    try std.testing.expectEqualStrings("pointerdown mousedown focus pointerup mouseup click input change", log.take());
    try std.testing.expect(dom_rt.forms.isChecked(&sess.doc, check));

    try sendOk(&sess, "{{\"id\":4,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}", .{field});
    try std.testing.expectEqualStrings("focus", log.take());
    try std.testing.expectEqual(field, sess.focused_node.?);
    try sendOk(&sess, "{{\"id\":5,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"key\":\"a\",\"text\":\"a\"}}}}", .{});
    try sendOk(&sess, "{{\"id\":6,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyUp\",\"key\":\"a\"}}}}", .{});
    try std.testing.expectEqualStrings("keydown keypress beforeinput input keyup", log.take());
    try sendOk(&sess, "{{\"id\":7,\"method\":\"Input.insertText\",\"params\":{{\"text\":\"bc\"}}}}", .{});
    try std.testing.expectEqualStrings("beforeinput input", log.take());
    try expectFieldValue(&sess, field, "abc");

    for ([_][]const u8{ "a", "x", "v" }, [_][]const u8{ "abc", "", "abc" }) |key, value| {
        try sendOk(&sess, "{{\"id\":10,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"rawKeyDown\",\"key\":\"{s}\",\"modifiers\":2}}}}", .{key});
        try expectFieldValue(&sess, field, value);
    }
    _ = log.take();

    log.cancel = "keydown";
    try sendOk(&sess, "{{\"id\":8,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"key\":\"d\",\"text\":\"d\"}}}}", .{});
    try std.testing.expectEqualStrings("keydown", log.take());
    try expectFieldValue(&sess, field, "abc");

    const bad = try std.fmt.allocPrint(allocator, "{{\"id\":9,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}", .{sess.doc.getElementById("p").?});
    defer allocator.free(bad);
    const refused = try sess.handleMessage(bad);
    defer allocator.free(refused);
    try std.testing.expect(std.mem.indexOf(u8, refused, "not focusable") != null);
}

test "key translation fills in key and code from whichever field the client sends" {
    const Case = struct { json: []const u8, key: []const u8, code: []const u8 };
    const cases = [_]Case{
        .{ .json = "{\"type\":\"keyDown\",\"code\":\"Space\"}", .key = " ", .code = "Space" },
        .{ .json = "{\"type\":\"keyDown\",\"key\":\"Space\"}", .key = " ", .code = "Space" },
        .{ .json = "{\"type\":\"char\",\"text\":\"\\r\"}", .key = "Enter", .code = "Enter" },
        .{ .json = "{\"type\":\"keyDown\",\"text\":\"Z\"}", .key = "Z", .code = "KeyZ" },
        .{ .json = "{\"type\":\"keyUp\",\"key\":\"7\"}", .key = "7", .code = "Digit7" },
        .{ .json = "{\"type\":\"keyDown\"}", .key = "Unidentified", .code = "" },
    };
    for (cases) |case| {
        var parsed = try parseJson(std.testing.allocator, case.json);
        defer parsed.deinit();
        const key = devtools.input.parseKey(parsed.value.object).ok;
        try std.testing.expectEqualStrings(case.key, key.key);
        try std.testing.expectEqualStrings(case.code, key.code);
    }
    try std.testing.expect(devtools.input.keyDownFor("ab") == null);
    try std.testing.expect(devtools.input.keyDownFor("\x01") == null);
    try std.testing.expect(devtools.input.keyDownFor("Q").?.modifiers.shift);
}

test "typed text never becomes a key name, neither for listeners nor for logs" {
    const Case = struct { json: []const u8, key: []const u8, logged: []const u8 };
    const cases = [_]Case{
        .{ .json = "{\"type\":\"char\",\"text\":\"Hunter2\"}", .key = "Unidentified", .logged = "character" },
        .{ .json = "{\"type\":\"char\",\"text\":\"Enter\"}", .key = "Unidentified", .logged = "character" },
        .{ .json = "{\"type\":\"keyDown\",\"key\":\"Hunter2\"}", .key = "Hunter2", .logged = "character" },
        .{ .json = "{\"type\":\"keyDown\",\"key\":\"Tab\",\"text\":\"Tab\"}", .key = "Tab", .logged = "character" },
        .{ .json = "{\"type\":\"char\",\"text\":\"\\u00e9\"}", .key = "\u{00e9}", .logged = "character" },
        .{ .json = "{\"type\":\"keyDown\",\"key\":\"Enter\",\"text\":\"\\r\"}", .key = "Enter", .logged = "Enter" },
        .{ .json = "{\"type\":\"rawKeyDown\",\"key\":\"ArrowLeft\"}", .key = "ArrowLeft", .logged = "ArrowLeft" },
    };
    for (cases) |case| {
        var parsed = try parseJson(std.testing.allocator, case.json);
        defer parsed.deinit();
        const key = devtools.input.parseKey(parsed.value.object).ok;
        try std.testing.expectEqualStrings(case.key, key.key);
        try std.testing.expectEqualStrings(case.logged, devtools.input.loggedKeyName(key));
    }
}

test "Backspace removes one code point, but whole emoji, flags and keycaps" {
    const cases = [_][2][]const u8{
        .{ "", "" },
        .{ "a", "" },
        .{ "a\u{e9}", "a" },
        .{ "\u{20ac}\u{20ac}", "\u{20ac}" },
        .{ "xe\u{301}", "xe" },
        .{ "a\r\n", "a" },
        .{ "a\n", "a" },
        .{ "x\u{1f600}", "x" },
        .{ "x\u{1f468}\u{200d}\u{1f469}\u{200d}\u{1f467}", "x" },
        .{ "x\u{1f3f3}\u{fe0f}\u{200d}\u{1f308}", "x" },
        .{ "x\u{1f44d}\u{1f3fd}", "x" },
        .{ "x\u{2764}\u{fe0f}", "x" },
        .{ "x\u{e9}\u{fe0f}", "x" },
        .{ "x1\u{fe0f}\u{20e3}", "x" },
        .{ "x\u{1f1e9}\u{1f1ea}", "x" },
        .{ "x\u{1f1e9}\u{1f1ea}\u{1f1eb}", "x\u{1f1e9}\u{1f1ea}" },
        .{ "a\u{200d}\u{1f600}", "a\u{200d}" },
        // Tags go together, with the emoji that they follow. Without the cancel tag they are alone.
        .{ "x\u{1f3f4}\u{e0067}\u{e0062}\u{e0065}\u{e006e}\u{e0067}\u{e007f}", "x" },
        .{ "\u{1f3f4}\u{e0067}\u{e007f}\u{1f3f4}\u{e0067}\u{e007f}", "\u{1f3f4}\u{e0067}\u{e007f}" },
        .{ "x\u{1f44d}\u{1f3fd}\u{e0067}\u{e007f}", "x" },
        .{ "x\u{1f468}\u{200d}\u{1f3f4}\u{e0067}\u{e007f}", "x\u{1f468}\u{200d}" },
        .{ "a\u{e0067}\u{e0062}\u{e007f}", "a" },
        .{ "x\u{1f3f4}\u{e0067}\u{e0062}", "x\u{1f3f4}\u{e0067}" },
        .{ "x\u{1f3f4}\u{e007f}", "x\u{1f3f4}" },
        // Bytes that are not UTF-8 go one at a time.
        .{ "a\x80", "a" },
        .{ "a\xe2\x82", "a" },
        .{ "\x80\x80\x80\x80\x80", "\x80\x80\x80\x80" },
    };
    for (cases) |case| {
        errdefer std.debug.print("text: {f}\n", .{std.ascii.hexEscape(case[0], .lower)});
        try std.testing.expectEqualStrings(case[1], case[0][0..devtools.input.backspaceEnd(case[0])]);
    }
}

test "Backspace and select-all work in a session, and the accessibility tree hides a password" {
    var sess = try devtools.DevToolsSession.init(std.testing.allocator, .{});
    defer sess.deinit();
    try sendOk(&sess, "{{\"id\":1,\"method\":\"Page.setDocumentContent\",\"params\":{{\"html\":\"<body><input id='t' type='password'></body>\"}}}}", .{});
    const field = sess.doc.getElementById("t").?;
    try sendOk(&sess, "{{\"id\":2,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}", .{field});
    try sendOk(&sess, "{{\"id\":3,\"method\":\"Input.insertText\",\"params\":{{\"text\":\"abc\\ud83d\\ude00\"}}}}", .{});
    const tree = try sess.handleMessage("{\"id\":4,\"method\":\"Accessibility.getFullAXTree\"}");
    defer std.testing.allocator.free(tree);
    try std.testing.expect(std.mem.indexOf(u8, tree, "abc") == null);
    // Chrome shows five here as well: one for each UTF-16 unit.
    try std.testing.expectEqual(@as(usize, 5), std.mem.count(u8, tree, "\u{2022}") + std.mem.count(u8, tree, "\\u2022"));

    try sendOk(&sess, "{{\"id\":5,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"rawKeyDown\",\"code\":\"Backspace\"}}}}", .{});
    try expectFieldValue(&sess, field, "abc");
    try sendOk(&sess, "{{\"id\":6,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"rawKeyDown\",\"key\":\"\\u0444\",\"code\":\"KeyA\",\"modifiers\":2}}}}", .{});
    try sendOk(&sess, "{{\"id\":7,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"key\":\"d\",\"text\":\"d\"}}}}", .{});
    try expectFieldValue(&sess, field, "d");
}

test "a session does not focus an element that is hidden, also when a listener hides it" {
    var sess = try devtools.DevToolsSession.init(std.testing.allocator, .{});
    defer sess.deinit();
    try sendOk(&sess, "{{\"id\":1,\"method\":\"Page.setDocumentContent\",\"params\":{{\"html\":\"<body><input id='a'><input id='b'><input id='c' style='visibility: hidden'></body>\"}}}}", .{});
    const a = sess.doc.getElementById("a").?;
    const Hide = struct {
        fn on(_: ?*anyopaque, _: *dom_rt.Event, doc: *dom_rt.Dom) void {
            doc.setAttribute(doc.getElementById("b").?, "style", "display: none") catch unreachable;
        }
    };
    const focus = "{{\"id\":2,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}";
    try sendOk(&sess, focus, .{a});
    var buf: [128]u8 = undefined;
    const refused = try sess.handleMessage(try std.fmt.bufPrint(&buf, focus, .{sess.doc.getElementById("c").?}));
    defer std.testing.allocator.free(refused);
    try std.testing.expect(std.mem.indexOf(u8, refused, "not focusable") != null);
    try std.testing.expectEqual(@as(?dom_rt.NodeId, a), sess.doc.activeElement());

    _ = try sess.dispatcher.addEventListener(a, "blur", Hide.on, null, .{});
    try sendOk(&sess, focus, .{sess.doc.getElementById("b").?});
    try std.testing.expectEqual(@as(?dom_rt.NodeId, null), sess.doc.activeElement());
}

test "a box larger than any screen has a box model, and no node has a number beyond the largest" {
    const allocator = std.testing.allocator;
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();
    try sendOk(&sess, "{{\"id\":1,\"method\":\"Page.setDocumentContent\",\"params\":{{\"html\":\"<body><div id='a' style='width:3e38px;height:3e38px;padding:3e38px'>x</div></body>\"}}}}", .{});
    const node = sess.doc.getElementById("a").?;
    const request = try std.fmt.allocPrint(allocator, "{{\"id\":2,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}", .{node});
    defer allocator.free(request);
    const response = try sess.handleMessage(request);
    defer allocator.free(response);
    var parsed = try parseJson(allocator, response);
    defer parsed.deinit();
    const model = parsed.value.object.get("result").?.object.get("model").?.object;
    try std.testing.expectEqual(std.math.maxInt(i64), model.get("width").?.integer);

    for ([_][]const u8{ "DOM.getBoxModel", "CSS.getComputedStyleForNode", "CSS.getMatchedStylesForNode", "DOM.getOuterHTML" }) |method| {
        const beyond = try std.fmt.allocPrint(allocator, "{{\"id\":3,\"method\":\"{s}\",\"params\":{{\"nodeId\":4294967296}}}}", .{method});
        defer allocator.free(beyond);
        const answer = try sess.handleMessage(beyond);
        defer allocator.free(answer);
        try std.testing.expect(std.mem.indexOf(u8, answer, "\"error\"") != null);
    }
}

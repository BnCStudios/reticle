const std = @import("std");
const devtools = @import("devtools_v2");
const dom_rt = @import("dom_runtime_v2");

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
            "{{\"id\":16,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mousePressed\",\"x\":{d:.2},\"y\":{d:.2}}}}}",
            .{ chk_center_x, chk_center_y },
        );
        defer allocator.free(press_cmd);
        const r_press = try sess.handleMessage(press_cmd);
        defer allocator.free(r_press);

        const rel_cmd = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":17,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mouseReleased\",\"x\":{d:.2},\"y\":{d:.2}}}}}",
            .{ chk_center_x, chk_center_y },
        );
        defer allocator.free(rel_cmd);
        const r_rel = try sess.handleMessage(rel_cmd);
        defer allocator.free(r_rel);

        try std.testing.expect(clicked);
        try std.testing.expect(dom_rt.forms.isChecked(&sess.doc, @intCast(chk_node_id)));

        // Focus text input and type "!"
        sess.focused_node = @intCast(txt_node_id);
        const key_resp = try sess.handleMessage("{\"id\":18,\"method\":\"Input.dispatchKeyEvent\",\"params\":{\"type\":\"keyDown\",\"key\":\"!\",\"text\":\"!\"}}");
        defer allocator.free(key_resp);
        const typed_val = try dom_rt.forms.getValue(&sess.doc, allocator, @intCast(txt_node_id));
        defer allocator.free(typed_val);
        try std.testing.expectEqualStrings("hi!", typed_val);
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

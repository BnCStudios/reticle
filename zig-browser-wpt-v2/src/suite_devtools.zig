//! Chrome DevTools Protocol (CDP) conformance suite covering Page, DOM, CSS,
//! Runtime, Console, Input, Accessibility, Emulation, and fail-closed error handling.

const std = @import("std");
const devtools = @import("devtools_v2");
const dom_rt = @import("dom_runtime_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectStr = runner.expectStr;

fn parseJson(allocator: std.mem.Allocator, raw: []const u8) !std.json.Parsed(std.json.Value) {
    return std.json.parseFromSlice(std.json.Value, allocator, raw, .{ .allocate = .alloc_always });
}

fn jsonNum(val: std.json.Value) f64 {
    return switch (val) {
        .float => |f| f,
        .integer => |i| @as(f64, @floatFromInt(i)),
        else => 0.0,
    };
}

const sample_doc_cmd =
    \\{"id":3,"method":"Page.setDocumentContent","params":{"frameId":"main-frame","html":"<!doctype html><html><head><title>WPT CDP</title><style>#card { width: 180px; height: 64px; padding: 8px; border: 2px solid #000; margin: 4px; background-color: #224466; color: #ffffff; }</style></head><body><main><h1 id=\"title\">CDP Ready</h1><div id=\"card\" style=\"font-size: 16px;\">Card</div><button id=\"go\" aria-label=\"Launch\">Go</button><input id=\"chk\" type=\"checkbox\" name=\"agree\"/><input id=\"txt\" type=\"text\" value=\"ab\"/></main></body></html>"}}
;

fn testCdpFramingAndPageLifecycle(allocator: std.mem.Allocator) !void {
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    const r1 = try sess.handleMessage("{\"id\":1,\"method\":\"Page.enable\"}");
    defer allocator.free(r1);
    const r2 = try sess.handleMessage("{\"id\":2,\"method\":\"Runtime.enable\"}");
    defer allocator.free(r2);
    try expect(std.mem.indexOf(u8, r1, "\"result\":{}") != null);
    try expect(std.mem.indexOf(u8, r2, "\"result\":{}") != null);

    const set_resp = try sess.handleMessage(sample_doc_cmd);
    defer allocator.free(set_resp);
    try expect(std.mem.indexOf(u8, set_resp, "\"result\":{}") != null);

    try expectEq(usize, 2, sess.events.len());
    const ev1 = sess.events.popFront().?;
    defer allocator.free(ev1);
    const ev2 = sess.events.popFront().?;
    defer allocator.free(ev2);
    try expect(std.mem.indexOf(u8, ev1, "DOM.documentUpdated") != null);
    try expect(std.mem.indexOf(u8, ev2, "Page.loadEventFired") != null);

    const ft = try sess.handleMessage("{\"id\":4,\"method\":\"Page.getFrameTree\"}");
    defer allocator.free(ft);
    try expect(std.mem.indexOf(u8, ft, "\"main-frame\"") != null);

    try sess.addVirtualRoute("https://wpt.test/page", "<html><head><title>Virtual</title></head><body><p id=\"v\">ok</p></body></html>");
    const nav_virtual = try sess.handleMessage("{\"id\":5,\"method\":\"Page.navigate\",\"params\":{\"url\":\"https://wpt.test/page\"}}");
    defer allocator.free(nav_virtual);
    try expect(std.mem.indexOf(u8, nav_virtual, "\"frameId\":\"main-frame\"") != null);
    sess.events.clear();

    const nav_data = try sess.handleMessage("{\"id\":6,\"method\":\"Page.navigate\",\"params\":{\"url\":\"data:text/html,<h1>Inline</h1>\"}}");
    defer allocator.free(nav_data);
    try expect(std.mem.indexOf(u8, nav_data, "\"frameId\":\"main-frame\"") != null);
    try expectEq(usize, 2, sess.events.len());
    sess.events.clear();

    const nav_blank = try sess.handleMessage("{\"id\":7,\"method\":\"Page.navigate\",\"params\":{\"url\":\"about:blank\"}}");
    defer allocator.free(nav_blank);
    try expect(std.mem.indexOf(u8, nav_blank, "\"frameId\":\"main-frame\"") != null);
}

fn testCdpDomQueryMutateAndBoxModel(allocator: std.mem.Allocator) !void {
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    const set_resp = try sess.handleMessage(sample_doc_cmd);
    defer allocator.free(set_resp);
    sess.events.clear();

    const doc_resp = try sess.handleMessage("{\"id\":4,\"method\":\"DOM.getDocument\",\"params\":{\"depth\":3}}");
    defer allocator.free(doc_resp);
    try expect(std.mem.indexOf(u8, doc_resp, "\"#document\"") != null);

    const q1 = try sess.handleMessage("{\"id\":5,\"method\":\"DOM.querySelector\",\"params\":{\"selector\":\"#card\"}}");
    defer allocator.free(q1);
    var p1 = try parseJson(allocator, q1);
    defer p1.deinit();
    const card_id = p1.value.object.get("result").?.object.get("nodeId").?.integer;
    try expect(card_id > 0);

    const q_all = try sess.handleMessage("{\"id\":6,\"method\":\"DOM.querySelectorAll\",\"params\":{\"selector\":\"input\"}}");
    defer allocator.free(q_all);
    var p_all = try parseJson(allocator, q_all);
    defer p_all.deinit();
    const ids = p_all.value.object.get("result").?.object.get("nodeIds").?.array;
    try expectEq(usize, 2, ids.items.len);

    const set_attr_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":7,\"method\":\"DOM.setAttributeValue\",\"params\":{{\"nodeId\":{d},\"name\":\"data-wpt\",\"value\":\"pass\"}}}}",
        .{card_id},
    );
    defer allocator.free(set_attr_cmd);
    const set_attr_resp = try sess.handleMessage(set_attr_cmd);
    defer allocator.free(set_attr_resp);
    try expect(std.mem.indexOf(u8, set_attr_resp, "\"result\":{}") != null);

    const outer_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":8,\"method\":\"DOM.getOuterHTML\",\"params\":{{\"nodeId\":{d}}}}}",
        .{card_id},
    );
    defer allocator.free(outer_cmd);
    const outer_resp = try sess.handleMessage(outer_cmd);
    defer allocator.free(outer_resp);
    try expect(std.mem.indexOf(u8, outer_resp, "data-wpt=\\\"pass\\\"") != null);

    const bm_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":9,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}",
        .{card_id},
    );
    defer allocator.free(bm_cmd);
    const bm_resp = try sess.handleMessage(bm_cmd);
    defer allocator.free(bm_resp);
    var p_bm = try parseJson(allocator, bm_resp);
    defer p_bm.deinit();
    const model = p_bm.value.object.get("result").?.object.get("model").?.object;
    try expectEq(usize, 8, model.get("content").?.array.items.len);
    try expectEq(usize, 8, model.get("padding").?.array.items.len);
    try expectEq(usize, 8, model.get("border").?.array.items.len);
    try expectEq(usize, 8, model.get("margin").?.array.items.len);
    try expect(model.get("width").?.integer >= 180);
    try expect(model.get("height").?.integer >= 64);
}

fn testCdpCssComputedAndMatchedStyles(allocator: std.mem.Allocator) !void {
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    const set_resp = try sess.handleMessage(sample_doc_cmd);
    defer allocator.free(set_resp);
    sess.events.clear();

    const q1 = try sess.handleMessage("{\"id\":4,\"method\":\"DOM.querySelector\",\"params\":{\"selector\":\"#card\"}}");
    defer allocator.free(q1);
    var p1 = try parseJson(allocator, q1);
    defer p1.deinit();
    const card_id = p1.value.object.get("result").?.object.get("nodeId").?.integer;

    const cs_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":5,\"method\":\"CSS.getComputedStyleForNode\",\"params\":{{\"nodeId\":{d}}}}}",
        .{card_id},
    );
    defer allocator.free(cs_cmd);
    const cs_resp = try sess.handleMessage(cs_cmd);
    defer allocator.free(cs_resp);
    try expect(std.mem.indexOf(u8, cs_resp, "\"font-size\"") != null);
    try expect(std.mem.indexOf(u8, cs_resp, "\"16px\"") != null);

    const ms_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":6,\"method\":\"CSS.getMatchedStylesForNode\",\"params\":{{\"nodeId\":{d}}}}}",
        .{card_id},
    );
    defer allocator.free(ms_cmd);
    const ms_resp = try sess.handleMessage(ms_cmd);
    defer allocator.free(ms_resp);
    try expect(std.mem.indexOf(u8, ms_resp, "\"#card\"") != null);
    try expect(std.mem.indexOf(u8, ms_resp, "\"inlineStyle\"") != null);
}

fn testCdpRuntimeEvalConsoleAndExceptions(allocator: std.mem.Allocator) !void {
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    const en = try sess.handleMessage("{\"id\":1,\"method\":\"Runtime.enable\"}");
    defer allocator.free(en);

    const ok_resp = try sess.handleMessage("{\"id\":2,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"console.log('cdp-ping'); 7 * 9\"}}");
    defer allocator.free(ok_resp);
    var p = try parseJson(allocator, ok_resp);
    defer p.deinit();
    const res = p.value.object.get("result").?.object.get("result").?.object;
    try expectStr("number", res.get("type").?.string);
    try expectEq(i64, 63, res.get("value").?.integer);

    const cev = sess.events.popFront().?;
    defer allocator.free(cev);
    try expect(std.mem.indexOf(u8, cev, "Console.messageAdded") != null);
    try expect(std.mem.indexOf(u8, cev, "cdp-ping") != null);

    const err_resp = try sess.handleMessage("{\"id\":3,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"throw new Error('cdp-boom')\"}}");
    defer allocator.free(err_resp);
    try expect(std.mem.indexOf(u8, err_resp, "\"exceptionDetails\"") != null);
    try expect(std.mem.indexOf(u8, err_resp, "cdp-boom") != null);
}

fn testCdpInputA11yAndScreenshot(allocator: std.mem.Allocator) !void {
    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    const set_resp = try sess.handleMessage(sample_doc_cmd);
    defer allocator.free(set_resp);
    sess.events.clear();

    const q_all = try sess.handleMessage("{\"id\":4,\"method\":\"DOM.querySelectorAll\",\"params\":{\"selector\":\"input\"}}");
    defer allocator.free(q_all);
    var p_all = try parseJson(allocator, q_all);
    defer p_all.deinit();
    const ids = p_all.value.object.get("result").?.object.get("nodeIds").?.array;
    const chk_id = ids.items[0].integer;
    const txt_id = ids.items[1].integer;

    // Locate checkbox center via DOM.getBoxModel and click it
    const bm_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":5,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}",
        .{chk_id},
    );
    defer allocator.free(bm_cmd);
    const bm_resp = try sess.handleMessage(bm_cmd);
    defer allocator.free(bm_resp);
    var p_bm = try parseJson(allocator, bm_resp);
    defer p_bm.deinit();
    const border = p_bm.value.object.get("result").?.object.get("model").?.object.get("border").?.array.items;
    const cx = (jsonNum(border[0]) + jsonNum(border[4])) * 0.5;
    const cy = (jsonNum(border[1]) + jsonNum(border[5])) * 0.5;

    const press_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":6,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mousePressed\",\"x\":{d:.2},\"y\":{d:.2}}}}}",
        .{ cx, cy },
    );
    defer allocator.free(press_cmd);
    const r_press = try sess.handleMessage(press_cmd);
    defer allocator.free(r_press);

    const rel_cmd = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":7,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mouseReleased\",\"x\":{d:.2},\"y\":{d:.2}}}}}",
        .{ cx, cy },
    );
    defer allocator.free(rel_cmd);
    const r_rel = try sess.handleMessage(rel_cmd);
    defer allocator.free(r_rel);

    try expect(dom_rt.forms.isChecked(&sess.doc, @intCast(chk_id)));

    // Type into focused text input
    sess.focused_node = @intCast(txt_id);
    const key_resp = try sess.handleMessage("{\"id\":8,\"method\":\"Input.dispatchKeyEvent\",\"params\":{\"type\":\"keyDown\",\"key\":\"c\",\"text\":\"c\"}}");
    defer allocator.free(key_resp);
    const typed = try dom_rt.forms.getValue(&sess.doc, allocator, @intCast(txt_id));
    defer allocator.free(typed);
    try expectStr("abc", typed);

    // Accessibility tree check
    const ax_resp = try sess.handleMessage("{\"id\":9,\"method\":\"Accessibility.getFullAXTree\"}");
    defer allocator.free(ax_resp);
    try expect(std.mem.indexOf(u8, ax_resp, "\"RootWebArea\"") != null);
    try expect(std.mem.indexOf(u8, ax_resp, "\"WPT CDP\"") != null);
    try expect(std.mem.indexOf(u8, ax_resp, "\"Launch\"") != null);
    try expect(std.mem.indexOf(u8, ax_resp, "\"checkbox\"") != null);

    // Viewport override + screenshot PNG verification
    const emu = try sess.handleMessage("{\"id\":10,\"method\":\"Emulation.setDeviceMetricsOverride\",\"params\":{\"width\":240,\"height\":120}}");
    defer allocator.free(emu);
    try expect(std.mem.indexOf(u8, emu, "\"result\":{}") != null);

    const shot = try sess.handleMessage("{\"id\":11,\"method\":\"Page.captureScreenshot\"}");
    defer allocator.free(shot);
    var p_shot = try parseJson(allocator, shot);
    defer p_shot.deinit();
    const b64 = p_shot.value.object.get("result").?.object.get("data").?.string;
    const dec_len = try std.base64.standard.Decoder.calcSizeForSlice(b64);
    const png = try allocator.alloc(u8, dec_len);
    defer allocator.free(png);
    try std.base64.standard.Decoder.decode(png, b64);
    try expect(png.len >= 24);
    try expect(std.mem.eql(u8, png[0..8], "\x89PNG\r\n\x1a\n"));
    const png_w = std.mem.readInt(u32, png[16..20], .big);
    const png_h = std.mem.readInt(u32, png[20..24], .big);
    try expectEq(u32, 240, png_w);
    try expectEq(u32, 120, png_h);
}

fn testCdpMalformedAndBoundsFailClosed(allocator: std.mem.Allocator) !void {
    var sess = try devtools.DevToolsSession.init(allocator, .{ .max_events = 2 });
    defer sess.deinit();

    // Malformed JSON -> -32700 parse error
    const bad_json = try sess.handleMessage("{not-valid-json");
    defer allocator.free(bad_json);
    try expect(std.mem.indexOf(u8, bad_json, "-32700") != null);

    // Unknown method -> -32601 method not found
    const unknown = try sess.handleMessage("{\"id\":2,\"method\":\"Network.doesNotExist\"}");
    defer allocator.free(unknown);
    try expect(std.mem.indexOf(u8, unknown, "-32601") != null);

    // Invalid viewport dimensions -> -32602 invalid params
    const bad_vp = try sess.handleMessage("{\"id\":3,\"method\":\"Emulation.setDeviceMetricsOverride\",\"params\":{\"width\":0,\"height\":99999}}");
    defer allocator.free(bad_vp);
    try expect(std.mem.indexOf(u8, bad_vp, "-32602") != null);

    // EventQueue respects max_events capacity bound
    try sess.events.push("Test.one", "{}");
    try sess.events.push("Test.two", "{}");
    try sess.events.push("Test.three", "{}");
    try expectEq(usize, 2, sess.events.len());
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .devtools,
        .id = "devtools/cdp-framing-and-page-lifecycle",
        .upstream_path = "cdp/Page/navigate-and-lifecycle-events",
        .source_suite = .cdp,
        .name = "CDP Page/Runtime enable, setDocumentContent, frame tree, navigate, and event queue",
        .run_fn = testCdpFramingAndPageLifecycle,
    },
    .{
        .subsystem = .devtools,
        .id = "devtools/cdp-dom-query-mutate-box-model",
        .upstream_path = "cdp/DOM/getDocument-querySelector-getBoxModel",
        .source_suite = .cdp,
        .name = "CDP DOM.getDocument, querySelector(All), setAttributeValue, getOuterHTML, and getBoxModel",
        .run_fn = testCdpDomQueryMutateAndBoxModel,
    },
    .{
        .subsystem = .devtools,
        .id = "devtools/cdp-css-computed-and-matched-styles",
        .upstream_path = "cdp/CSS/getComputedStyleForNode-getMatchedStylesForNode",
        .source_suite = .cdp,
        .name = "CDP CSS.getComputedStyleForNode and CSS.getMatchedStylesForNode",
        .run_fn = testCdpCssComputedAndMatchedStyles,
    },
    .{
        .subsystem = .devtools,
        .id = "devtools/cdp-runtime-eval-console-and-exceptions",
        .upstream_path = "cdp/Runtime/evaluate-consoleAPICalled-exceptionThrown",
        .source_suite = .cdp,
        .name = "CDP Runtime.evaluate return values, Console.messageAdded, and exceptionDetails",
        .run_fn = testCdpRuntimeEvalConsoleAndExceptions,
    },
    .{
        .subsystem = .devtools,
        .id = "devtools/cdp-input-a11y-and-screenshot",
        .upstream_path = "cdp/Accessibility/getFullAXTree-Page.captureScreenshot",
        .source_suite = .cdp,
        .name = "CDP Input mouse/key dispatch, Accessibility.getFullAXTree, Emulation, and PNG screenshot",
        .run_fn = testCdpInputA11yAndScreenshot,
    },
    .{
        .subsystem = .devtools,
        .id = "devtools/cdp-malformed-and-bounds-fail-closed",
        .upstream_path = "cdp/Protocol/malformed-json-and-size-bounds",
        .source_suite = .cdp,
        .name = "CDP malformed JSON, unknown method, invalid params, and EventQueue bounds fail closed",
        .run_fn = testCdpMalformedAndBoundsFailClosed,
    },
};

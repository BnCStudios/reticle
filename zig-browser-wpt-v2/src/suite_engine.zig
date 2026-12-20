//! WPT & CDP conformance suite for zig-browser-engine-v2:
//! Fetch API, Headers/Request/Response, AbortController/AbortSignal,
//! FormData & HTML form constraint validation, History/Location,
//! document lifecycle (DOMContentLoaded/load), and CDP Network.* events.

const std = @import("std");
const engine_v2 = @import("engine_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectStr = runner.expectStr;

fn testFetchHeadersRequestResponseJson(allocator: std.mem.Allocator) !void {
    var eng = try engine_v2.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example.test/api/items",
        .method = "POST",
        .status = 201,
        .status_text = "Created",
        .body = "{\"id\":42,\"ok\":true}",
        .headers = &.{
            .{ .name = "Content-Type", .value = "application/json" },
            .{ .name = "X-Trace-Id", .value = "tr-9001" },
        },
    });
    try eng.navigateHtml("https://app.example.test/index.html", "<!doctype html><html><body><p>App</p></body></html>");

    _ = try eng.evalJs(
        \\var fetchStatus = 0;
        \\var fetchTrace = "";
        \\var fetchId = 0;
        \\var fetchOk = false;
        \\const h = new Headers([["Accept", "application/json"], ["X-Client", "wpt"]]);
        \\const req = new Request("https://app.example.test/api/items", {
        \\  method: "POST",
        \\  headers: h,
        \\  body: JSON.stringify({ name: "widget" })
        \\});
        \\fetch(req).then((resp) => {
        \\  fetchStatus = resp.status;
        \\  fetchOk = resp.ok;
        \\  fetchTrace = resp.headers.get("x-trace-id") || "";
        \\  return resp.json();
        \\}).then((data) => {
        \\  fetchId = data.id;
        \\});
    );
    _ = try eng.tickTimers(10);

    const ok = try eng.evalJs(
        \\fetchStatus === 201 && fetchOk === true && fetchTrace === "tr-9001" && fetchId === 42
    );
    try expect(ok == .bool_val and ok.bool_val);
    try expect(eng.fetchLogs().len >= 1);
}

fn testAbortControllerPreAndInFlight(allocator: std.mem.Allocator) !void {
    var eng = try engine_v2.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example.test/slow",
        .status = 200,
        .body = "done",
        .delay_ms = 50,
    });
    try eng.navigateHtml("https://app.example.test/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\var preAbortedReason = "";
        \\var preResolved = false;
        \\var inFlightAbortedName = "";
        \\var inFlightSettled = false;
        \\var inFlightResolved = false;
        \\var abortEventFired = false;
        \\const c1 = new AbortController();
        \\c1.signal.addEventListener("abort", () => { abortEventFired = true; });
        \\c1.abort("manual-cancel");
        \\fetch("https://app.example.test/slow", { signal: c1.signal }).then(() => {
        \\  preResolved = true;
        \\}, (e) => {
        \\  preAbortedReason = String(e);
        \\});
        \\const c2 = new AbortController();
        \\fetch("https://app.example.test/slow", { signal: c2.signal }).then(() => {
        \\  inFlightSettled = true;
        \\  inFlightResolved = true;
        \\}, (e) => {
        \\  inFlightSettled = true;
        \\  inFlightAbortedName = e && e.name ? e.name : String(e);
        \\});
    );
    // Advance less than delay_ms (50ms) to confirm c2's request is genuinely pending in-flight.
    _ = try eng.tickTimers(10);
    const pending_ok = try eng.evalJs(
        \\abortEventFired === true &&
        \\c1.signal.aborted === true &&
        \\c1.signal.reason === "manual-cancel" &&
        \\preResolved === false &&
        \\preAbortedReason === "manual-cancel" &&
        \\c2.signal.aborted === false &&
        \\inFlightSettled === false
    );
    try expect(pending_ok == .bool_val and pending_ok.bool_val);

    // Abort the pending in-flight fetch and confirm it rejects specifically with AbortError.
    _ = try eng.evalJs("c2.abort();");
    _ = try eng.tickTimers(100);

    const ok = try eng.evalJs(
        \\c2.signal.aborted === true &&
        \\inFlightSettled === true &&
        \\inFlightResolved === false &&
        \\inFlightAbortedName === "AbortError"
    );
    try expect(ok == .bool_val and ok.bool_val);
}

fn testFormDataAndConstraintValidation(allocator: std.mem.Allocator) !void {
    var eng = try engine_v2.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://app.example.test/signup",
        \\<!doctype html><html><body>
        \\<form id="f" action="/submit" method="post" enctype="multipart/form-data">
        \\  <input id="email" name="email" type="email" required pattern="^[^@]+@[^@]+$" value="not-an-email">
        \\  <input id="user" name="user" type="text" required minlength="3" value="alice">
        \\</form>
        \\</body></html>
    );

    const form_id = eng.dom().getElementById("f") orelse return error.MissingForm;
    const bad = try engine_v2.forms.validateForm(allocator, eng.dom(), null, form_id, false);
    try expect(!bad.valid);

    const email_id = eng.dom().getElementById("email") orelse return error.MissingEmail;
    try eng.dom().setAttribute(email_id, "value", "alice@example.test");
    const good = try engine_v2.forms.validateForm(allocator, eng.dom(), null, form_id, false);
    try expect(good.valid);

    var prepared = try engine_v2.forms.prepareSubmission(allocator, eng.dom(), form_id, null, "https://app.test/");
    defer prepared.deinit(allocator);
    try expect(std.mem.indexOf(u8, prepared.body, "name=\"email\"") != null);
    try expect(std.mem.indexOf(u8, prepared.body, "alice@example.test") != null);

    const js_ok = try eng.evalJs(
        \\const fd = new FormData();
        \\fd.append("k", "v1");
        \\fd.append("k", "v2");
        \\fd.set("solo", "only");
        \\const hasBefore = fd.has("k") && fd.get("k") === "v1" && fd.getAll("k").join(",") === "v1,v2";
        \\fd.delete("k");
        \\hasBefore && !fd.has("k") && fd.get("solo") === "only"
    );
    try expect(js_ok == .bool_val and js_ok.bool_val);
}

fn testHistoryPushReplaceBackForwardLocation(allocator: std.mem.Allocator) !void {
    var eng = try engine_v2.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://app.example.test/home?tab=1#top", "<!doctype html><html><body><p>Home</p></body></html>");

    const ok = try eng.evalJs(
        \\const initOk = location.pathname === "/home" && location.search === "?tab=1" && location.hash === "#top";
        \\history.pushState({ step: 2 }, "", "/step2?x=9#s2");
        \\const pushOk = location.pathname === "/step2" && location.search === "?x=9" && location.hash === "#s2" && history.length === 2;
        \\history.replaceState({ step: 2, edited: true }, "", "/step2b");
        \\const replaceOk = location.pathname === "/step2b" && history.length === 2;
        \\initOk && pushOk && replaceOk
    );
    try expect(ok == .bool_val and ok.bool_val);

    try expect(try eng.back());
    try expectStr("https://app.example.test/home?tab=1#top", eng.currentUrl());
    try expect(try eng.forward());
    try expectStr("https://app.example.test/step2b", eng.currentUrl());
}

fn testDocumentLifecycleDomContentLoadedAndLoad(allocator: std.mem.Allocator) !void {
    var eng = try engine_v2.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://app.example.test/life",
        \\<!doctype html><html><body>
        \\<script>
        \\  window.__events = [];
        \\  document.addEventListener("DOMContentLoaded", () => window.__events.push("dcl:" + document.readyState));
        \\  window.addEventListener("load", () => window.__events.push("load:" + document.readyState));
        \\</script>
        \\<p>Ready</p>
        \\</body></html>
    );
    _ = try eng.tickTimers(10);

    const ready = try eng.evalJs("document.readyState === 'complete'");
    try expect(ready == .bool_val and ready.bool_val);
    const ev = try eng.evalJs("window.__events.join('|')");
    try expect(ev == .string);
    try expect(std.mem.indexOf(u8, ev.string.bytes, "dcl:") != null);
    try expect(std.mem.indexOf(u8, ev.string.bytes, "load:") != null);
}

fn testCdpNetworkEventsAndPageLifecycle(allocator: std.mem.Allocator) !void {
    var eng = try engine_v2.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example.test/data.json",
        .status = 200,
        .body = "{\"ok\":true}",
        .headers = &.{.{ .name = "Content-Type", .value = "application/json" }},
    });

    const r1 = try eng.devtoolsDispatch(allocator, "{\"id\":1,\"method\":\"Network.enable\"}");
    defer allocator.free(r1);
    const r2 = try eng.devtoolsDispatch(allocator, "{\"id\":2,\"method\":\"Page.enable\"}");
    defer allocator.free(r2);

    try eng.navigateHtml("https://app.example.test/cdp", "<!doctype html><html><body><p>CDP</p></body></html>");
    _ = try eng.evalJs("fetch('https://app.example.test/data.json').then(r => r.text());");
    _ = try eng.tickTimers(10);

    var saw_req = false;
    var saw_resp = false;
    var saw_finished = false;
    var saw_dcl = false;
    while (eng.popDevToolsEvent()) |ev_json| {
        defer allocator.free(ev_json);
        if (std.mem.indexOf(u8, ev_json, "Network.requestWillBeSent") != null) saw_req = true;
        if (std.mem.indexOf(u8, ev_json, "Network.responseReceived") != null) saw_resp = true;
        if (std.mem.indexOf(u8, ev_json, "Network.loadingFinished") != null) saw_finished = true;
        if (std.mem.indexOf(u8, ev_json, "Page.domContentEventFired") != null) saw_dcl = true;
    }

    try expect(saw_req);
    try expect(saw_resp);
    try expect(saw_finished);
    try expect(saw_dcl);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .engine,
        .id = "engine/fetch-headers-request-response-json",
        .upstream_path = "wpt/fetch/api/basic/request-headers.any.js",
        .source_suite = .wpt,
        .name = "Fetch API Headers, Request, Response.status/headers/json over deterministic route",
        .run_fn = testFetchHeadersRequestResponseJson,
    },
    .{
        .subsystem = .engine,
        .id = "engine/abort-controller-pre-and-inflight",
        .upstream_path = "wpt/fetch/api/abort/general.any.js",
        .source_suite = .wpt,
        .name = "AbortController and AbortSignal pre-aborted and in-flight fetch cancellation",
        .run_fn = testAbortControllerPreAndInFlight,
    },
    .{
        .subsystem = .engine,
        .id = "engine/formdata-and-constraint-validation",
        .upstream_path = "wpt/xhr/formdata/append.any.js",
        .source_suite = .wpt,
        .name = "FormData CRUD, HTML form constraint validation, and multipart/form-data encoding",
        .run_fn = testFormDataAndConstraintValidation,
    },
    .{
        .subsystem = .engine,
        .id = "engine/history-pushstate-popstate-location",
        .upstream_path = "wpt/html/browsers/history/the-history-interface/001.html",
        .source_suite = .wpt,
        .name = "History pushState/replaceState/back/forward and Location URL components",
        .run_fn = testHistoryPushReplaceBackForwardLocation,
    },
    .{
        .subsystem = .engine,
        .id = "engine/document-lifecycle-domcontentloaded-load",
        .upstream_path = "wpt/html/syntax/parsing/DOMContentLoaded-defer.html",
        .source_suite = .wpt,
        .name = "Document lifecycle DOMContentLoaded, load events, and readyState complete",
        .run_fn = testDocumentLifecycleDomContentLoadedAndLoad,
    },
    .{
        .subsystem = .engine,
        .id = "engine/cdp-network-events-and-page-lifecycle",
        .upstream_path = "cdp/Network/request-response-loading-events",
        .source_suite = .cdp,
        .name = "CDP Network.requestWillBeSent/responseReceived/loadingFinished and Page.domContentEventFired",
        .run_fn = testCdpNetworkEventsAndPageLifecycle,
    },
};

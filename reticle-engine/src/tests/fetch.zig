const std = @import("std");
const engine_mod = @import("engine");
const storage_mod = @import("storage");

const BrowserEngine = engine_mod.BrowserEngine;

test "header lists that script changes while they are read" {
    var eng = try BrowserEngine.init(std.testing.allocator, .{});
    defer eng.deinit();
    try eng.navigateHtml("https://app.example/index.html", "<!doctype html><html><body></body></html>");
    const res = try eng.evalJs(
        \\var pair = [{ toString() { pair.length = 0; list.pop(); return "x-a"; } }, "b"];
        \\var list = [pair, ["x-c", "d"]];
        \\var h = new Headers(list);
        \\h.get("x-a") + h.has("x-c") + pair.length;
    );
    try std.testing.expectEqualStrings("bfalse0", res.string.bytes);
}

test "headers and form data that script changes while they are read" {
    var eng = try BrowserEngine.init(std.testing.allocator, .{});
    defer eng.deinit();
    try eng.navigateHtml("https://app.example/index.html", "<!doctype html><html><body></body></html>");
    const cases = [_]struct { script: []const u8, expected: []const u8 }{
        .{ .expected = "a1,b2,", .script =
        \\var o = { a: { toString() { for (var i = 0; i < 40; i++) o["x" + i] = "9"; return "1"; } }, b: "2" };
        \\new Headers(o).forEach(function(v, k) { out += k + v + ","; });
        },
        .{ .expected = "a1,", .script =
        \\var o = { a: { toString() { delete o.b; return "1"; } }, b: "2" };
        \\new Headers(o).forEach(function(v, k) { out += k + v + ","; });
        },
        .{ .expected = "41", .script =
        \\var h = new Headers({ a: "1" }), n = 0;
        \\h.forEach(function(v, k) { n++; if (k === "a") for (var i = 0; i < 40; i++) h.append("x" + i, "9"); });
        \\out += n;
        },
        .{ .expected = "41", .script =
        \\var f = new FormData(), n = 0; f.append("a", "1");
        \\f.forEach(function(v, k) { n++; if (k === "a") for (var i = 0; i < 40; i++) f.append("x" + i, "9"); });
        \\out += n;
        },
        .{ .expected = "1", .script =
        \\var f = new FormData(), n = 0; f.append("a", "1"); f.append("b", "2");
        \\f.forEach(function() { n++; f.delete("a"); f.delete("b"); });
        \\out += n;
        },
    };
    for (cases) |case| {
        errdefer std.debug.print("script: {s}\n", .{case.script});
        const script = try std.fmt.allocPrint(std.testing.allocator, "var out = '';\n{s}\nout;", .{case.script});
        defer std.testing.allocator.free(script);
        const res = try eng.evalJs(script);
        try std.testing.expectEqualStrings(case.expected, res.string.bytes);
    }
}

test "fetch API: Headers, Request, Response text/json/arrayBuffer/clone and FormData body" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example/api/echo",
        .method = "POST",
        .status = 201,
        .status_text = "Created",
        .body = "{\"ok\":true,\"items\":[1,2,3]}",
        .headers = &.{
            .{ .name = "Content-Type", .value = "application/json" },
            .{ .name = "X-Trace", .value = "t-42" },
        },
    });
    try eng.addFetchRoute(.{
        .url = "https://app.example/api/bytes",
        .method = "GET",
        .status = 200,
        .status_text = "OK",
        .body = "ABC",
        .headers = &.{.{ .name = "Content-Type", .value = "application/octet-stream" }},
    });

    try eng.addFetchRoute(.{ .url = "https://app.example/api/binary", .method = "GET", .status = 200, .status_text = "OK", .body = "\xFF\x00\xE9", .headers = &.{} });
    try eng.navigateHtml("https://app.example/index.html", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\var h = new Headers({ "X-Custom": "alpha" });
        \\h.append("x-custom", "beta");
        \\console.log("hdr:" + h.get("X-CUSTOM") + ":" + h.has("x-custom"));
        \\h.delete("X-Custom");
        \\console.log("hdr_del:" + h.has("x-custom"));
        \\
        \\var fd = new FormData();
        \\fd.append("user", "alice");
        \\fd.append("role", "eng");
        \\var req = new Request("/api/echo", { method: "post", body: fd, headers: { "X-Req": "1" } });
        \\fetch(req).then(function(resp) {
        \\  var cloned = resp.clone();
        \\  console.log("resp:" + resp.ok + ":" + resp.status + ":" + resp.statusText + ":" + resp.headers.get("x-trace"));
        \\  resp.json().then(function(data) {
        \\    console.log("json:" + data.ok + ":" + data.items.length);
        \\  });
        \\  cloned.text().then(function(txt) {
        \\    console.log("clone_len:" + txt.length);
        \\  });
        \\  resp.text().catch(function(e) {
        \\    console.log("double_read:" + e.name);
        \\  });
        \\});
        \\
        \\fetch("/api/bytes").then(function(r) {
        \\  return r.arrayBuffer();
        \\}).then(function(ab) {
        \\  console.log("ab:" + ab.byteLength + ":" + new Uint8Array(ab).join());
        \\});
    );
    _ = try eng.evalJs(
        \\fetch("/api/binary").then(function(r) {
        \\  r.clone().text().then(function(t) { console.log(escapeUnits(t)); });
        \\  return r.arrayBuffer();
        \\}).then(function(ab) { console.log(new Uint8Array(ab).join()); });
        \\function escapeUnits(t) { return t.split("").map(function(c) { return c.charCodeAt(0); }).join(); }
        \\fetch("/api/echo", { method: "POST", body: "a\ud83d" });
    );

    try std.testing.expectEqual(@as(usize, 9), eng.consoleRing().len());
    try std.testing.expectEqualStrings("65533,0,65533", eng.consoleRing().get(7).?.message);
    try std.testing.expectEqualStrings("255,0,233", eng.consoleRing().get(8).?.message);
    try std.testing.expectEqualStrings("hdr:alpha, beta:true", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("hdr_del:false", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("resp:true:201:Created:t-42", eng.consoleRing().get(2).?.message);
    try std.testing.expectEqualStrings("json:true:3", eng.consoleRing().get(3).?.message);
    try std.testing.expectEqualStrings("clone_len:27", eng.consoleRing().get(4).?.message);
    try std.testing.expectEqualStrings("double_read:TypeError", eng.consoleRing().get(5).?.message);
    try std.testing.expectEqualStrings("ab:3:65,66,67", eng.consoleRing().get(6).?.message);

    // Verify FormData multipart serialization was sent to /api/echo
    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 4), logs.len);
    try std.testing.expectEqualStrings("a\u{FFFD}", logs[3].body);
    try std.testing.expectEqualStrings("POST", logs[0].method);
    try std.testing.expect(std.mem.indexOf(u8, logs[0].content_type, "multipart/form-data; boundary=") != null);
    try std.testing.expect(std.mem.indexOf(u8, logs[0].body, "name=\"user\"\r\n\r\nalice") != null);
    try std.testing.expect(std.mem.indexOf(u8, logs[0].body, "name=\"role\"\r\n\r\neng") != null);
}

test "fetch security: CSP connect-src enforcement blocks disallowed origins" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example/api/ok",
        .body = "allowed",
    });
    try eng.addFetchRoute(.{
        .url = "https://evil.example/exfil",
        .body = "secret",
        .headers = &.{.{ .name = "Access-Control-Allow-Origin", .value = "*" }},
    });

    const sec_enable = try eng.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Security.enable\"}");
    alloc.free(sec_enable);

    try eng.navigateHtmlWithHeaders(
        "https://app.example/page",
        "<!doctype html><html><body></body></html>",
        .{ .content_security_policy = "default-src 'self'; connect-src 'self'" },
    );

    _ = try eng.evalJs(
        \\fetch("/api/ok").then(function(r) { return r.text(); }).then(function(t) { console.log("ok:" + t); });
        \\fetch("https://evil.example/exfil").then(function() {
        \\  console.log("unexpected");
        \\}).catch(function(e) {
        \\  console.log("csp_err:" + e.name);
        \\});
    );

    try std.testing.expectEqual(@as(usize, 2), eng.consoleRing().len());
    try std.testing.expectEqualStrings("csp_err:TypeError", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("ok:allowed", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqual(@as(usize, 1), eng.cspViolations().len);
    try std.testing.expectEqual(storage_mod.policy.Directive.connect_src, eng.cspViolations()[0].directive);

    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 2), logs.len);
    try std.testing.expectEqual(engine_mod.FetchOutcome.ok, logs[0].outcome);
    try std.testing.expectEqual(engine_mod.FetchOutcome.csp_blocked, logs[1].outcome);
}

test "fetch security: CORS preflight OPTIONS, actual validation, and wildcard+credentials block" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    // 1. Cross-origin route missing ACAO -> blocked
    try eng.addFetchRoute(.{
        .url = "https://api.other/no-cors-hdr",
        .body = "private",
    });

    // 2. Wildcard ACAO with credentials: "include" -> blocked
    try eng.addFetchRoute(.{
        .url = "https://api.other/wildcard",
        .body = "wild",
        .headers = &.{.{ .name = "Access-Control-Allow-Origin", .value = "*" }},
    });

    // 3. Cross-origin PUT with custom header -> triggers OPTIONS preflight
    try eng.addFetchRoute(.{
        .url = "https://api.other/secure",
        .method = "OPTIONS",
        .status = 204,
        .status_text = "No Content",
        .headers = &.{
            .{ .name = "Access-Control-Allow-Origin", .value = "https://app.example" },
            .{ .name = "Access-Control-Allow-Credentials", .value = "true" },
            .{ .name = "Access-Control-Allow-Methods", .value = "PUT, DELETE" },
            .{ .name = "Access-Control-Allow-Headers", .value = "X-Token" },
        },
    });
    try eng.addFetchRoute(.{
        .url = "https://api.other/secure",
        .method = "PUT",
        .status = 200,
        .body = "updated",
        .headers = &.{
            .{ .name = "Access-Control-Allow-Origin", .value = "https://app.example" },
            .{ .name = "Access-Control-Allow-Credentials", .value = "true" },
        },
        .set_cookies = &.{"api_sid=xyz; Path=/"},
    });

    try eng.navigateHtml("https://app.example/", "<!doctype html><html><body></body></html>");
    _ = try eng.setCookieHeader("https://api.other/", "api_auth=tok99; Path=/; SameSite=None; Secure", true);

    _ = try eng.evalJs(
        \\fetch("https://api.other/no-cors-hdr").catch(function() { console.log("blocked_no_acao"); });
        \\fetch("https://api.other/wildcard", { credentials: "include" }).catch(function() { console.log("blocked_wildcard_cred"); });
        \\fetch("https://api.other/secure", {
        \\  method: "PUT",
        \\  credentials: "include",
        \\  headers: { "X-Token": "abc" },
        \\  body: "payload"
        \\}).then(function(r) { return r.text(); }).then(function(t) { console.log("cors_ok:" + t); });
    );

    try std.testing.expectEqual(@as(usize, 3), eng.consoleRing().len());
    try std.testing.expectEqualStrings("blocked_no_acao", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("blocked_wildcard_cred", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("cors_ok:updated", eng.consoleRing().get(2).?.message);

    // Verify preflight OPTIONS was logged before the actual PUT, and Cookie was attached on PUT
    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 4), logs.len);
    try std.testing.expectEqual(engine_mod.FetchOutcome.cors_blocked, logs[0].outcome);
    try std.testing.expectEqual(engine_mod.FetchOutcome.cors_blocked, logs[1].outcome);
    try std.testing.expect(logs[2].is_preflight);
    try std.testing.expectEqualStrings("OPTIONS", logs[2].method);
    try std.testing.expectEqual(engine_mod.FetchOutcome.ok, logs[2].outcome);
    try std.testing.expect(!logs[3].is_preflight);
    try std.testing.expectEqualStrings("PUT", logs[3].method);
    try std.testing.expect(std.mem.indexOf(u8, logs[3].cookie_header, "api_auth=tok99") != null);
}

test "fetch security: SSRF blocks private IPs, metadata endpoints, loopback IPv6, and file://" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{ .ssrf_mode = .public_web });
    defer eng.deinit();

    try eng.navigateHtml("https://public.example/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\var targets = [
        \\  "http://127.0.0.1/admin",
        \\  "http://169.254.169.254/latest/meta-data/",
        \\  "http://10.0.0.1/internal",
        \\  "http://[::1]/secret",
        \\  "file:///etc/passwd"
        \\];
        \\for (var i = 0; i < targets.length; i++) {
        \\  fetch(targets[i]).catch(function(e) { console.log("ssrf_blocked:" + e.name); });
        \\}
    );

    try std.testing.expectEqual(@as(usize, 5), eng.consoleRing().len());
    for (0..5) |i| {
        try std.testing.expectEqualStrings("ssrf_blocked:TypeError", eng.consoleRing().get(i).?.message);
    }
    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 5), logs.len);
    for (logs) |entry| {
        try std.testing.expectEqual(engine_mod.FetchOutcome.ssrf_blocked, entry.outcome);
    }
}

test "public web fetch sends and stores cookies with a 12 KiB query" {
    var eng = try BrowserEngine.init(std.testing.allocator, .{ .ssrf_mode = .public_web });
    defer eng.deinit();

    const target = "https://shop.example/me?q=" ++ @as([12 * 1024]u8, @splat('x'));
    try eng.checkUrlAllowed(target);
    try eng.addFetchRoute(.{
        .url = target,
        .body = "ok",
        .set_cookies = &.{"fresh=yes; Path=/"},
    });
    try eng.navigateHtml("https://shop.example/home", "<!doctype html>");
    _ = try eng.evalJs("document.cookie = 'sid=orig; Path=/'; fetch('" ++ target ++ "');");

    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 1), logs.len);
    try std.testing.expectEqualStrings("sid=orig", logs[0].cookie_header);
    const cookies = try eng.evalJs("document.cookie");
    try std.testing.expect(std.mem.indexOf(u8, cookies.string.bytes, "fresh=yes") != null);
}

test "fetch credentials modes: omit vs same-origin vs include with document.cookie" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://shop.example/me",
        .body = "ok",
        .set_cookies = &.{"fresh=yes; Path=/"},
    });

    try eng.navigateHtml("https://shop.example/home", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\document.cookie = "sid=orig123; Path=/";
        \\fetch("/me", { credentials: "omit" });
        \\fetch("/me", { credentials: "same-origin" });
    );

    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 2), logs.len);
    try std.testing.expectEqualStrings("", logs[0].cookie_header);
    try std.testing.expect(std.mem.indexOf(u8, logs[1].cookie_header, "sid=orig123") != null);

    // Set-Cookie from same-origin fetch updated document.cookie
    const ck = try eng.evalJs("document.cookie");
    try std.testing.expect(std.mem.indexOf(u8, ck.string.bytes, "fresh=yes") != null);
}

test "AbortController and AbortSignal.timeout cancel in-flight fetches on virtual clock" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example/slow",
        .body = "slow-data",
        .delay_ms = 100,
    });
    try eng.addFetchRoute(.{
        .url = "https://app.example/fast",
        .body = "fast-data",
        .delay_ms = 20,
    });

    const net_enable = try eng.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Network.enable\"}");
    alloc.free(net_enable);

    try eng.navigateHtml("https://app.example/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\// 1. Pre-aborted signal
        \\var pre = AbortSignal.abort("already-stopped");
        \\try { pre.throwIfAborted(); } catch (e) { console.log("threw:" + e); }
        \\fetch("/fast", { signal: pre }).catch(function(r) { console.log("pre:" + r); });
        \\
        \\// 2. Manual AbortController cancelling in-flight fetch + listeners
        \\var ctrl = new AbortController();
        \\var removedCalled = false;
        \\function removable() { removedCalled = true; }
        \\ctrl.signal.addEventListener("abort", removable);
        \\ctrl.signal.removeEventListener("abort", removable);
        \\ctrl.signal.onabort = function() { console.log("onabort:" + ctrl.signal.aborted); };
        \\ctrl.signal.addEventListener("abort", function(ev) { console.log("listener:" + ev.type + ":" + removedCalled); });
        \\fetch("/slow", { signal: ctrl.signal }).catch(function(e) { console.log("manual_abort:" + e.name); });
        \\setTimeout(function() { ctrl.abort(); }, 10);
        \\
        \\// 3. AbortSignal.timeout(30) racing a 100ms fetch
        \\var tsig = AbortSignal.timeout(30);
        \\fetch("/slow", { signal: tsig }).catch(function(e) { console.log("timeout:" + e.name); });
        \\
        \\// 4. Non-aborted 20ms fetch completes normally
        \\fetch("/fast").then(function(r) { return r.text(); }).then(function(t) { console.log("fast:" + t); });
    );

    _ = try eng.tickTimers(150);

    try std.testing.expectEqual(@as(usize, 7), eng.consoleRing().len());
    try std.testing.expectEqualStrings("threw:already-stopped", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("pre:already-stopped", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("onabort:true", eng.consoleRing().get(2).?.message);
    try std.testing.expectEqualStrings("listener:abort:false", eng.consoleRing().get(3).?.message);
    try std.testing.expectEqualStrings("manual_abort:AbortError", eng.consoleRing().get(4).?.message);
    try std.testing.expectEqualStrings("fast:fast-data", eng.consoleRing().get(5).?.message);
    try std.testing.expectEqualStrings("timeout:TimeoutError", eng.consoleRing().get(6).?.message);

    // Verify CDP Network.loadingFailed with canceled:true was emitted
    var saw_canceled = false;
    while (eng.popDevToolsEvent()) |ev_json| {
        defer alloc.free(ev_json);
        if (std.mem.indexOf(u8, ev_json, "\"Network.loadingFailed\"") != null and
            std.mem.indexOf(u8, ev_json, "\"canceled\":true") != null)
        {
            saw_canceled = true;
        }
    }
    try std.testing.expect(saw_canceled);
}

test "FormData and HTML form submission: GET query, POST urlencoded/multipart, validation, preventDefault" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    const html =
        \\<!doctype html><html><body>
        \\<form id="f-get" action="/search" method="get">
        \\  <input id="q" name="q" required minlength="3" pattern="[a-z]+" value="">
        \\  <input id="age" name="age" type="number" min="18" max="99" value="25">
        \\  <input name="skip" value="nope" disabled>
        \\</form>
        \\<form id="f-multi" action="/upload" method="post" enctype="multipart/form-data">
        \\  <input name="title" value="hello">
        \\  <input name="agree" type="checkbox" checked>
        \\</form>
        \\<form id="f-cancel" action="/cancel" method="post">
        \\  <input name="x" value="1">
        \\</form>
        \\</body></html>
    ;
    try eng.navigateHtml("https://forms.example/start", html);

    // 1. Constraint validation fails on empty required field and fires "invalid" event
    _ = try eng.evalJs(
        \\var q = document.getElementById("q");
        \\q.addEventListener("invalid", function() { console.log("invalid_fired"); });
        \\console.log("valid_empty:" + document.getElementById("f-get").checkValidity());
    );
    try std.testing.expectEqualStrings("invalid_fired", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("valid_empty:false", eng.consoleRing().get(1).?.message);
    try std.testing.expect(!(try eng.submitForm("#f-get")));

    // 2. Pattern mismatch fails ("1234" does not match [a-z]+)
    _ = try eng.evalJs("document.getElementById('q').value = '1234';");
    try std.testing.expect(!(try eng.submitForm("#f-get")));

    // 3. Range underflow fails (age = 10 < min 18)
    _ = try eng.evalJs("document.getElementById('q').value = 'ziglang'; document.getElementById('age').value = '10';");
    try std.testing.expect(!(try eng.submitForm("#f-get")));

    // 4. Valid GET submission serializes query string and skips disabled field
    _ = try eng.evalJs("document.getElementById('age').value = '30';");
    try std.testing.expect(try eng.submitForm("#f-get"));
    const sub_get = eng.lastSubmission().?;
    try std.testing.expectEqual(.GET, sub_get.method);
    try std.testing.expectEqualStrings("https://forms.example/search?q=ziglang&age=30", sub_get.url);

    // 5. FormData(formElement) reads live DOM controls
    _ = try eng.evalJs(
        \\var fd = new FormData(document.getElementById("f-get"));
        \\console.log("fd:" + fd.get("q") + ":" + fd.get("age") + ":" + fd.has("skip"));
    );
    try std.testing.expectEqualStrings("fd:ziglang:30:false", eng.consoleRing().get(eng.consoleRing().len() - 1).?.message);

    // 6. POST multipart/form-data submission
    try std.testing.expect(try eng.submitForm("#f-multi"));
    const sub_mp = eng.lastSubmission().?;
    try std.testing.expectEqual(.POST, sub_mp.method);
    try std.testing.expectEqualStrings("https://forms.example/upload", sub_mp.url);
    try std.testing.expect(sub_mp.content_type != null);
    try std.testing.expect(std.mem.startsWith(u8, sub_mp.content_type.?, "multipart/form-data; boundary="));
    try std.testing.expect(std.mem.indexOf(u8, sub_mp.body, "name=\"title\"\r\n\r\nhello") != null);
    try std.testing.expect(std.mem.indexOf(u8, sub_mp.body, "name=\"agree\"\r\n\r\non") != null);

    // 7. submit event preventDefault cancels submission
    _ = try eng.evalJs(
        \\document.getElementById("f-cancel").addEventListener("submit", function(e) {
        \\  e.preventDefault();
        \\  console.log("prevented:" + e.defaultPrevented);
        \\});
    );
    try std.testing.expect(!(try eng.submitForm("#f-cancel")));
    try std.testing.expectEqualStrings("prevented:true", eng.consoleRing().get(eng.consoleRing().len() - 1).?.message);
    // lastSubmission still points to /upload because /cancel was prevented
    try std.testing.expectEqualStrings("https://forms.example/upload", eng.lastSubmission().?.url);
}

test "every line break in a form is sent as CR LF" {
    var eng = try BrowserEngine.init(std.testing.allocator, .{});
    defer eng.deinit();
    try eng.navigateHtml("https://forms.example/",
        \\<form id="f" action="/to" method="post"><textarea name="t"></textarea><input type="hidden" name="n"></form>
        \\<script>document.querySelector("textarea").value = "1\n2\r\n3"; document.querySelector("input").name = "x\ny";</script>
    );
    for ([_][2][]const u8{
        .{ "application/x-www-form-urlencoded", "t=1%0D%0A2%0D%0A3&x%0D%0Ay=" },
        .{ "text/plain", "t=1\r\n2\r\n3\r\nx\r\ny=\r\n" },
        .{ "multipart/form-data", "name=\"t\"\r\n\r\n1\r\n2\r\n3\r\n--" },
        .{ "multipart/form-data", "name=\"x%0D%0Ay\"\r\n\r\n\r\n--" },
    }) |case| {
        var script: [128]u8 = undefined;
        _ = try eng.evalJs(try std.fmt.bufPrint(&script, "document.getElementById('f').setAttribute('enctype', '{s}')", .{case[0]}));
        try std.testing.expect(try eng.submitForm("#f"));
        const body = eng.lastSubmission().?.body;
        if (std.mem.indexOf(u8, body, case[1]) == null) try std.testing.expectEqualStrings(case[1], body);
    }
}

test "OOM sweep: FailingAllocator across fetch, AbortController, FormData, history, and CDP Network" {
    const scenario = struct {
        fn run(alloc: std.mem.Allocator) !void {
            var eng = try BrowserEngine.init(alloc, .{});
            defer eng.deinit();

            const n_en = try eng.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Network.enable\"}");
            alloc.free(n_en);

            try eng.addFetchRoute(.{
                .url = "https://oom.example/api",
                .body = "{\"v\":1}",
                .headers = &.{.{ .name = "Content-Type", .value = "application/json" }},
            });

            try eng.navigateHtml(
                "https://oom.example/",
                "<!doctype html><html><body><form id='f' method='post' action='/go'><input name='a' required value='ok'></form></body></html>",
            );

            _ = try eng.evalJs(
                \\var ctrl = new AbortController();
                \\var fd = new FormData(document.getElementById("f"));
                \\fetch("/api", { method: "POST", body: fd, signal: ctrl.signal });
                \\history.pushState({ n: 1 }, "", "/step1");
            );
            _ = try eng.back();
            _ = try eng.submitForm("#f");
        }
    }.run;

    try std.testing.checkAllAllocationFailures(std.testing.allocator, scenario, .{});
}

fn expectLines(source: []const u8, lines: []const []const u8) !void {
    var eng = try BrowserEngine.init(std.testing.allocator, .{});
    defer eng.deinit();
    try eng.addFetchRoute(.{ .url = "https://app.example/half", .method = "GET", .status = 200, .status_text = "OK", .body = "\xED\xA0\xBD\xED\xB8\x80", .headers = &.{} });
    try eng.navigateHtml("https://app.example/index.html", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs(source);
    try std.testing.expectEqual(lines.len, eng.consoleRing().len());
    for (lines, 0..) |line, i| try std.testing.expectEqualStrings(line, eng.consoleRing().get(i).?.message);
}

test "a body is decoded as UTF-8, which has no halves of pairs" {
    try expectLines(
        \\fetch("/half").then(function(r) {
        \\  r.clone().text().then(function(t) { console.log(t === "\ufffd".repeat(6)); });
        \\  return r.arrayBuffer();
        \\}).then(function(ab) { console.log(new Uint8Array(ab).join()); });
    , &.{ "true", "237,160,189,237,184,128" });
}

test "a request and its clone keep the bytes that they were given" {
    try expectLines(
        \\var view = new Uint8Array([65]);
        \\var req = new Request("/x", { method: "POST", body: view.buffer });
        \\var copy = req.clone();
        \\view[0] = 66;
        \\Promise.all([req.arrayBuffer(), copy.arrayBuffer()]).then(function(r) { console.log(r.map(function(b) { return new Uint8Array(b).join(); }).join(":")); });
    , &.{"65:65"});
}

test "the bytes of a body are a real ArrayBuffer or Uint8Array of their own" {
    try expectLines(
        \\(async function() {
        \\  var given = new Uint8Array([0, 200, 10]), r = new Response(given), buffer = await r.clone().arrayBuffer(), view = await r.clone().bytes();
        \\  console.log(buffer instanceof ArrayBuffer, buffer.byteLength, new DataView(buffer).getUint8(1), buffer.slice(1).byteLength);
        \\  console.log(view instanceof Uint8Array, view.join(), view.byteLength, (await new Request("/x", { method: "POST", body: "h\u00e9" }).bytes()).join());
        \\  view[0] = 9; new Uint8Array(buffer)[0] = 9;
        \\  console.log((await r.bytes()).join(), r.bodyUsed, (await new Response().arrayBuffer()).byteLength);
        \\  await r.bytes().catch(function(e) { console.log(e.name); });
        \\})();
    , &.{ "true 3 200 2", "true 0,200,10 3 104,195,169", "0,200,10 true 0", "TypeError" });
}

test "a response takes the bytes of a buffer or a view" {
    try expectLines(
        \\var bytes = new Uint8Array([7, 255, 0, 65]);
        \\var all = [bytes.buffer, bytes.subarray(1, 3), new DataView(bytes.buffer, 3)].map(function(b) { return new Response(b); });
        \\all.push(all[1].clone());
        \\bytes.fill(1);
        \\Promise.all(all.map(function(r) { return r.arrayBuffer(); })).then(function(r) {
        \\  console.log(r.map(function(b) { return new Uint8Array(b).join(); }).join(" "));
        \\});
        \\var view = new Uint16Array([0x4241]);
        \\new Request("/x", { method: "POST", body: view }).text().then(function(t) { console.log(t); });
    , &.{ "AB", "7,255,0,65 255,0 65 255,0" });
}

test "script cannot get at the data of requests, responses, headers and forms" {
    try expectLines(
        \\var bytes = new Uint8Array([255, 1]);
        \\var form = new FormData(); form.append("a", "1");
        \\var objects = [new Response(bytes, { headers: { a: "b" } }), new Request("/x", { method: "POST", body: bytes, headers: { a: "b" } }), new Headers({ a: "b" }), form];
        \\objects.push(objects[0].clone(), objects[1].clone());
        \\console.log(objects.map(function(o) { return Reflect.ownKeys(o).filter(function(k) { return k.startsWith("__"); }).length; }).join());
        \\objects.forEach(function(o) {
        \\  if (o.__zbe_body) new Uint8Array(o.__zbe_body)[0] = 0;
        \\  o.__zbe_body = "forged"; o.__zbe_headers = { a: "forged" }; o.__zbe_fd_entries = [["a", "forged"]];
        \\});
        \\console.log(objects[2].get("a"), form.get("a"), objects[4].headers.get("a"));
        \\objects[0].headers.set("a", "c");
        \\console.log(objects[4].headers.get("a"));
        \\Promise.all([0, 1, 4, 5].map(function(i) { return objects[i].arrayBuffer(); })).then(function(r) { console.log(r.map(function(b) { return new Uint8Array(b).join(); }).join(" ")); });
        \\Response.prototype.text.call({ __zbe_body: "forged" }).catch(function(e) { console.log(e.name); });
    , &.{ "0,0,0,0,0,0", "b 1 b", "b", "TypeError", "255,1 255,1 255,1 255,1" });
}

test "a cached response keeps its data to itself, and its headers are cached" {
    try expectLines(
        \\var cache;
        \\caches.open("a").then(function(c) {
        \\  cache = c;
        \\  return cache.put("/x", new Response(new Uint8Array([255, 65]), { headers: { a: "b" } }));
        \\}).then(function() { return cache.match("/x"); }).then(function(r) {
        \\  var copy = r.clone();
        \\  console.log([r, copy, r.headers].map(function(o) { return Reflect.ownKeys(o).filter(function(k) { return k.startsWith("__"); }).length; }).join());
        \\  console.log(r.headers.get("A"), copy.headers.get("a"), copy.headers === r.headers);
        \\  r.__zbe_body = "forged"; r.headers.__zbe_hdrs = { a: "forged" };
        \\  return Promise.all([r.text(), copy.text(), r.headers.get("a")]);
        \\}).then(function(t) { console.log(t.join()); });
    , &.{ "0,0,0", "b b false", "\u{fffd}A,\u{fffd}A,b" });
}

test "methods refuse a receiver of another kind" {
    try expectLines(
        \\var failed = [], count = 0, waiting = [];
        \\function check(kind, own, args, others) {
        \\  var proto = Object.getPrototypeOf(own), source = proto === Object.prototype ? own : proto;
        \\  Object.getOwnPropertyNames(source).forEach(function(name) {
        \\    var method = Object.getOwnPropertyDescriptor(source, name).value;
        \\    if (typeof method !== "function" || name === "constructor") return;
        \\    [undefined, null, 1, "s", [], function() {}, {}, proto === Object.prototype ? {} : proto].concat(others).forEach(function(receiver, i) {
        \\      var label = kind + "." + name + " " + i;
        \\      count++;
        \\      try {
        \\        var res = method.apply(receiver, args);
        \\        if (!(res instanceof Promise)) return void failed.push(label);
        \\        waiting.push(res.then(function() { failed.push(label); }, function(e) { if (e.name !== "TypeError") failed.push(label + e); }));
        \\      } catch (e) { if (e.name !== "TypeError") failed.push(label + e); }
        \\    });
        \\  });
        \\}
        \\var headers = new Headers(), form = new FormData(), request = new Request("/x"), response = new Response("x"), cache;
        \\caches.open("a").then(function(c) { cache = c; return c.put("/x", response); }).then(function() { return cache.match("/x"); }).then(function(cached) {
        \\  var call = [function() {}, "b"], pair = ["a", "b"];
        \\  check("Headers", headers, pair, [form, request, response, cache, caches]);
        \\  check("Headers", headers, call, [form]);
        \\  check("FormData", form, pair, [headers, request, response, cache, caches]);
        \\  check("FormData", form, call, [headers]);
        \\  check("Request", request, [], [headers, form, response, cached, cache, caches]);
        \\  check("Response", response, [], [headers, form, request, cache, caches]);
        \\  check("cached Response", cached, [], [headers, form, request, cache, caches]);
        \\  check("cached Headers", cached.headers, pair, [form, request, response, cache, caches]);
        \\  check("Cache", cache, ["/x", response], [headers, form, request, response, caches]);
        \\  check("CacheStorage", caches, pair, [headers, form, request, response, cache]);
        \\  return Promise.all(waiting);
        \\}).then(function() { console.log(count, failed.join()); });
    , &.{"748 "});
}

test "a form is not taken from a number that is no node" {
    try expectLines(
        \\console.log([1e300, -1, NaN, 4294967295, "0"].map(function(id) { try { new FormData({ __zbe_nid: id }); } catch (e) { return e.name; } }).join());
    , &.{"TypeError,TypeError,TypeError,TypeError,TypeError"});
}

test "a cache takes only responses" {
    try expectLines(
        \\var cache;
        \\caches.open("a").then(function(c) {
        \\  cache = c;
        \\  return c.put("/x", new Response("original"));
        \\}).then(function() {
        \\  return Promise.all([new Request("/y", { method: "POST", body: "replacement" }), { status: 200, body: "replacement" }, "replacement", null].map(function(other) {
        \\    return cache.put("/x", other).then(function() { return "taken"; }, function(e) { return e.name; });
        \\  }));
        \\}).then(function(names) {
        \\  console.log(names.join());
        \\  return cache.match("/x");
        \\}).then(function(r) { return cache.put("/z", r); }).then(function() {
        \\  return Promise.all(["/x", "/z"].map(function(url) { return cache.match(url).then(function(r) { return r.text(); }); }));
        \\}).then(function(texts) { console.log(texts.join()); });
    , &.{ "TypeError,TypeError,TypeError,TypeError", "original,original" });
}

test "text that is read from a body is not counted twice" {
    try expectLines(
        \\new Response("x".repeat(3 << 20)).text().then(function(t) { console.log(t.length); });
    , &.{"3145728"});
}

/// Leaves zeros in freed memory until the end. What other allocators leave there looks like an
/// entry of a list that is not due.
const ZeroingAllocator = struct {
    arena: std.heap.ArenaAllocator,

    fn allocator(self: *ZeroingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = std.mem.Allocator.noResize, .remap = std.mem.Allocator.noRemap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *ZeroingAllocator = @ptrCast(@alignCast(ctx));
        return self.arena.allocator().rawAlloc(len, alignment, ret_addr);
    }

    fn free(_: *anyopaque, memory: []u8, _: std.mem.Alignment, _: usize) void {
        @memset(memory, 0);
    }
};

/// Runs `script` and then the clock, also with a collection wherever one is possible.
fn expectLater(script: []const u8, ms: u64, expected: []const u8) !void {
    for ([_]bool{ false, true }) |stress| {
        var memory: ZeroingAllocator = .{ .arena = .init(std.testing.allocator) };
        defer memory.arena.deinit();
        var eng = try BrowserEngine.init(memory.allocator(), .{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        defer eng.deinit();
        for ([_][]const u8{ "a", "b", "c", "more" }) |name| {
            var url: [32]u8 = undefined;
            try eng.addFetchRoute(.{ .url = try std.fmt.bufPrint(&url, "https://app.example/{s}", .{name}), .body = name, .delay_ms = 10 });
        }
        try eng.navigateHtml("https://app.example/", "<!doctype html><html><body><script>var log = [];</script></body></html>");
        _ = try eng.evalJs(script);
        _ = try eng.tickTimers(ms);
        const res = try eng.evalJs("log.join()");
        try std.testing.expectEqualStrings(expected, res.string.bytes);
    }
}

test "an abort handler can make many signals" {
    try expectLater(
        \\var made = [], ctrl = new AbortController();
        \\ctrl.signal.onabort = function() { for (var i = 0; i < 60; i++) made.push(new AbortController()); log.push("on"); };
        \\ctrl.signal.addEventListener("abort", function(ev) { for (var i = 0; i < 40; i++) made.push(new AbortController()); log.push("first", ev.target === ctrl.signal); });
        \\ctrl.signal.addEventListener("abort", function(ev) { log.push("second", ev.target.reason, made.length); });
        \\ctrl.abort("why");
    , 0, "on,first,true,second,why,100");
}

test "signals that time out together can each make others" {
    try expectLater(
        \\var made = [];
        \\[1, 2, 3].forEach(function(n) {
        \\  AbortSignal.timeout(5).addEventListener("abort", function() {
        \\    for (var i = 0; i < 30; i++) made.push(new AbortController());
        \\    AbortSignal.timeout(0).onabort = function() { log.push("late" + n); };
        \\    log.push(n);
        \\  });
        \\});
    , 5, "1,2,3,late1,late2,late3");
}

test "a getter for then can start fetches while others are answered" {
    try expectLater(
        \\var left = 40;
        \\Object.defineProperty(Response.prototype, "then", { get() {
        \\  for (var i = 0; i < 20 && left > 0; i++, left--) fetch("/more").then(function(r) { return r.text(); }).then(function(t) { if (t === "more") more++; });
        \\} });
        \\var more = 0;
        \\["a", "b", "c"].forEach(function(n) { fetch("/" + n).then(function(r) { return r.text(); }).then(function(t) { log.push(t); }); });
        \\setTimeout(function() { log.push(left, more); }, 30);
    , 30, "a,b,c,0,40");
}

test "disturbed response cannot be reset or cloned" {
    try expectLines(
        \\(async function() {
        \\  const r = new Response("data"), copy = r.clone();
        \\  const readUsed = Object.getOwnPropertyDescriptor(Response.prototype, "bodyUsed").get;
        \\  try { readUsed.call({}) } catch (e) { console.log(e.name) }
        \\  const reading = r.text();
        \\  r.bodyUsed = false;
        \\  console.log(r.bodyUsed, copy.bodyUsed);
        \\  Object.defineProperty(r, "bodyUsed", { value: false });
        \\  try { r.clone() } catch (e) { console.log(e.name) }
        \\  await r.bytes().catch(e => console.log(e.name));
        \\  console.log(await reading, await copy.text());
        \\})();
    , &.{ "TypeError", "true false", "TypeError", "TypeError", "data data" });
}

test "a null response body remains undisturbed while an empty string is consumed" {
    try expectLines(
        \\(async function() {
        \\  const empty = new Response(""), absent = new Response(null);
        \\  await empty.text();
        \\  await absent.text();
        \\  console.log(empty.bodyUsed, absent.bodyUsed, (await absent.clone().bytes()).length);
        \\})();
    , &.{"true false 0"});
}

test "response clone keeps the original status and body after a shadowing write" {
    try expectLines(
        \\(async function() {
        \\  const r = new Response("kept", {status:201});
        \\  Object.defineProperty(r, "status", {value:204});
        \\  const copy = r.clone();
        \\  console.log(copy.status, await copy.text(), r.bodyUsed);
        \\  const blank = new Response(null, {status:204});
        \\  Object.defineProperty(blank, "status", {value:200});
        \\  const other = blank.clone();
        \\  console.log(other.status, other.body === null);
        \\})();
    , &.{ "201 kept false", "204 true" });
}

test "GET form loads the matching document with a 12 KiB field" {
    var eng = try BrowserEngine.init(std.testing.allocator, .{});
    defer eng.deinit();
    const value = @as([12 * 1024]u8, @splat('x'));
    const target = "https://forms.example/search?q=" ++ value;
    try eng.addRoute(target, "<p id=loaded>done</p>");
    try eng.navigateHtml("https://forms.example/start", "<form action=/search method=get><input name=q value='" ++ value ++ "'></form>");
    try std.testing.expect(try eng.submitForm("form"));
    try std.testing.expectEqualStrings(target, eng.currentUrl());
    try std.testing.expect((try eng.elementRectById("loaded")) != null);
}

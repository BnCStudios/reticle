const std = @import("std");
const js = @import("js_v2");
const suite_js_language = @import("suite_js_language.zig");
const runner = @import("runner.zig");

const evalBool = suite_js_language.evalBool;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectApproxF64 = runner.expectApproxF64;

pub fn testUrlParseNormalizeAndRelative(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\const u = new URL("https://Example.COM:443/a/b/../c?x=1&y=hello+world#sec");
        \\const rel = new URL("../api/v2?q=test#top", "http://localhost:8080/app/page.html");
        \\(u instanceof URL) &&
        \\u.protocol === "https:" &&
        \\u.hostname === "example.com" &&
        \\u.port === "" &&
        \\u.host === "example.com" &&
        \\u.origin === "https://example.com" &&
        \\u.pathname === "/a/c" &&
        \\u.search === "?x=1&y=hello+world" &&
        \\u.hash === "#sec" &&
        \\u.href === "https://example.com/a/c?x=1&y=hello+world#sec" &&
        \\u.toString() === u.href &&
        \\JSON.stringify(u) === '"' + u.href + '"' &&
        \\rel.origin === "http://localhost:8080" &&
        \\rel.host === "localhost:8080" &&
        \\rel.port === "8080" &&
        \\rel.pathname === "/api/v2" &&
        \\rel.search === "?q=test" &&
        \\rel.hash === "#top" &&
        \\catches("TypeError", () => new URL("not a valid url")) &&
        \\catches("TypeError", () => new URL("/rel", "also-invalid"))
    );
    try expect(ok);
}

pub fn testUrlSearchParamsLiveSync(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const u = new URL("https://example.com/a/c?x=1&y=hello+world#sec");
        \\const sp = u.searchParams;
        \\const beforeOk = (sp instanceof URLSearchParams) && sp.get("y") === "hello world" && sp.size === 2;
        \\sp.append("x", "2");
        \\sp.set("z", "a b");
        \\const mutOk =
        \\  sp.getAll("x").join(",") === "1,2" &&
        \\  u.search === "?x=1&y=hello+world&x=2&z=a+b" &&
        \\  u.href === "https://example.com/a/c?x=1&y=hello+world&x=2&z=a+b#sec";
        \\u.search = "?fresh=yes";
        \\u.hash = "newfrag";
        \\u.pathname = "docs/index.html";
        \\const setOk =
        \\  sp.get("fresh") === "yes" &&
        \\  sp.size === 1 &&
        \\  u.hash === "#newfrag" &&
        \\  u.pathname === "/docs/index.html";
        \\beforeOk && mutOk && setOk
    );
    try expect(ok);
}

pub fn testUrlSearchParamsConstructorsAndIteration(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const p1 = new URLSearchParams([["b", "2"], ["a", "1"], ["b", "3"]]);
        \\p1.sort();
        \\const pairs = [];
        \\for (const kv of p1) {
        \\  pairs.push(kv[0] + "=" + kv[1]);
        \\}
        \\const visited = [];
        \\p1.forEach((v, k) => visited.push(k + ":" + v));
        \\p1.delete("b", "2");
        \\const pObj = new URLSearchParams({ k1: "v1", k2: "v 2" });
        \\pairs.join("&") === "a=1&b=2&b=3" &&
        \\visited.join(",") === "a:1,b:2,b:3" &&
        \\p1.has("b", "3") === true &&
        \\p1.has("b", "2") === false &&
        \\p1.toString() === "a=1&b=3" &&
        \\pObj.toString() === "k1=v1&k2=v+2" &&
        \\pObj.keys().join(",") === "k1,k2" &&
        \\pObj.values().join(",") === "v1,v 2" &&
        \\pObj.entries().length === 2
    );
    try expect(ok);
}

pub fn testDateNowDeterministicClock(allocator: std.mem.Allocator) !void {
    var eng = try js.Engine.init(allocator, .{
        .initial_now_ms = 1_700_000_000_000,
    });
    defer eng.deinit();

    try expectEq(i64, 1_700_000_000_000, eng.nowMs());
    const t0 = try eng.eval("Date.now()");
    if (t0 != .number) return error.ExpectedNumber;
    try expectApproxF64(1_700_000_000_000.0, t0.number, 0.0);

    eng.advanceNowMs(5_500);
    try expectEq(i64, 1_700_000_005_500, eng.nowMs());
    const t1 = try eng.eval("Date.now()");
    if (t1 != .number) return error.ExpectedNumber;
    try expectApproxF64(1_700_000_005_500.0, t1.number, 0.0);

    eng.setNowMs(42);
    try expectEq(i64, 42, eng.nowMs());
    const t2 = try eng.eval("Date.now()");
    if (t2 != .number) return error.ExpectedNumber;
    try expectApproxF64(42.0, t2.number, 0.0);
}

pub fn testTypedArrayArrayBufferDataView(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const buf = new ArrayBuffer(8);
        \\const view = new DataView(buf);
        \\view.setUint32(0, 0x12345678, false);
        \\view.setUint32(4, 0x9abcdef0, true);
        \\const bytes = new Uint8Array(buf);
        \\bytes[0] === 0x12 &&
        \\bytes[3] === 0x78 &&
        \\view.getUint32(0, false) === 0x12345678 &&
        \\view.getUint32(4, true) === 0x9abcdef0
    );
    try expect(ok);
}

pub fn testTextEncoderDecoderUtf8(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const enc = new TextEncoder();
        \\const dec = new TextDecoder();
        \\const bytes = enc.encode("zig-web");
        \\bytes.length === 7 && bytes[0] === 122 && dec.decode(bytes) === "zig-web"
    );
    try expect(ok);
}

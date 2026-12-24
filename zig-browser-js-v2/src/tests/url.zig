const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

test "URL and URLSearchParams parsing, relative resolution, live sync, and iteration" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\function catches(name, fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === name; }
        \\}
        \\
        \\const u = new URL("https://Example.COM:443/a/b/../c?x=1&y=hello+world#sec");
        \\const basicOk =
        \\  (u instanceof URL) &&
        \\  u.protocol === "https:" &&
        \\  u.hostname === "example.com" &&
        \\  u.port === "" &&
        \\  u.host === "example.com" &&
        \\  u.origin === "https://example.com" &&
        \\  u.pathname === "/a/c" &&
        \\  u.search === "?x=1&y=hello+world" &&
        \\  u.hash === "#sec" &&
        \\  u.href === "https://example.com/a/c?x=1&y=hello+world#sec" &&
        \\  u.toString() === u.href &&
        \\  JSON.stringify(u) === '"' + u.href + '"';
        \\
        \\// Relative resolution & non-default port
        \\const rel = new URL("../api/v2?q=test#top", "http://localhost:8080/app/page.html");
        \\const relOk =
        \\  rel.origin === "http://localhost:8080" &&
        \\  rel.host === "localhost:8080" &&
        \\  rel.port === "8080" &&
        \\  rel.pathname === "/api/v2" &&
        \\  rel.search === "?q=test" &&
        \\  rel.hash === "#top";
        \\
        \\// Live searchParams <-> URL synchronization
        \\const sp = u.searchParams;
        \\const liveBefore = (sp instanceof URLSearchParams) && sp.get("y") === "hello world" && sp.size === 2;
        \\sp.append("x", "2");
        \\sp.set("z", "a b");
        \\const liveAfterMut =
        \\  sp.getAll("x").join(",") === "1,2" &&
        \\  u.search === "?x=1&y=hello+world&x=2&z=a+b" &&
        \\  u.href === "https://example.com/a/c?x=1&y=hello+world&x=2&z=a+b#sec";
        \\u.search = "?fresh=yes";
        \\u.hash = "newfrag";
        \\u.pathname = "docs/index.html";
        \\const liveAfterSet =
        \\  sp.get("fresh") === "yes" &&
        \\  sp.size === 1 &&
        \\  u.hash === "#newfrag" &&
        \\  u.pathname === "/docs/index.html";
        \\
        \\// Standalone URLSearchParams constructors & methods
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
        \\const paramsOk =
        \\  pairs.join("&") === "a=1&b=2&b=3" &&
        \\  visited.join(",") === "a:1,b:2,b:3" &&
        \\  p1.has("b", "3") === true &&
        \\  p1.has("b", "2") === false &&
        \\  p1.toString() === "a=1&b=3" &&
        \\  pObj.toString() === "k1=v1&k2=v+2" &&
        \\  pObj.keys().join(",") === "k1,k2" &&
        \\  pObj.values().join(",") === "v1,v 2" &&
        \\  pObj.entries().length === 2;
        \\
        \\const invalidOk =
        \\  catches("TypeError", () => new URL("not a valid url")) &&
        \\  catches("TypeError", () => new URL("/rel", "also-invalid"));
        \\
        \\basicOk && relOk && liveBefore && liveAfterMut && liveAfterSet && paramsOk && invalidOk;
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

fn stdlibUrlOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const u = new URL("../x?a=1&b=hi+there#h", "https://example.com/dir/page");
        \\u.searchParams.append("c", "3");
        \\u.searchParams.sort();
        \\u.href;
    );
    try testing.expect(res == .string);
    try testing.expectEqualStrings("https://example.com/x?a=1&b=hi+there&c=3#h", res.string.bytes);
}

test "URL and URLSearchParams FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, stdlibUrlOomWorkload, .{});
}

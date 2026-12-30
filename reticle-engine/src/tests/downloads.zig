const std = @import("std");
const engine_mod = @import("engine");
const support = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const click_all = "for (const a of document.querySelectorAll('a')) a.click(); 'done'";

test "links with a download attribute are for the host, those to another origin are not" {
    var engine: BrowserEngine = try .init(testing.allocator, .{ .saves_downloads = true });
    defer engine.deinit();
    try engine.navigateHtml("https://a.b/dir/page#x",
        \\<a href="file.txt#part" download="../n.txt"></a><a href="data:text/plain,abc" download></a>
        \\<a href="javascript:1" download></a><a download="none"></a>
    );
    try support.expectJs(&engine, click_all, "done");
    for ([_][2][]const u8{ .{ "https://a.b/dir/file.txt", "../n.txt" }, .{ "data:text/plain,abc", "" } }) |expected| {
        var wanted = engine.takeDownload().?;
        defer wanted.deinit(testing.allocator);
        try testing.expectEqualStrings(expected[0], wanted.url);
        try testing.expectEqualStrings(expected[1], wanted.name);
        try testing.expectEqualStrings("https://a.b/dir/page#x", wanted.from);
        try testing.expectEqual(0, wanted.frame);
    }
    try testing.expect(engine.takeDownload() == null);
    try testing.expect(engine.takeUnloadedNavigation() == null);

    try support.expectJs(&engine, "document.body.innerHTML = '<a href=https://c.d/x download>x</a>'; " ++ click_all, "done");
    try testing.expect(engine.takeDownload() == null);
    var next = engine.takeUnloadedNavigation().?;
    defer next.deinit(testing.allocator);
    try testing.expectEqualStrings("https://c.d/x", next.url);
}

test "a page cannot ask for downloads without end, and a sandbox forbids them" {
    var engine: BrowserEngine = try .init(testing.allocator, .{ .saves_downloads = true });
    defer engine.deinit();
    const links = "document.body.innerHTML = '<a href=/x download>x</a>'.repeat(100); ";
    try engine.navigateHtml("https://a.b/", "<body>");
    try support.expectJs(&engine, links ++ click_all, "done");
    var count: usize = 0;
    while (engine.takeDownload()) |taken| : (count += 1) {
        var wanted = taken;
        wanted.deinit(testing.allocator);
    }
    try testing.expectEqual(32, count);
    try engine.navigateHtmlWithHeaders("https://a.b/", "<body>", .{ .content_security_policy = "sandbox allow-scripts allow-same-origin" });
    try support.expectJs(&engine, links ++ click_all, "done");
    try testing.expect(engine.takeDownload() == null and engine.takeUnloadedNavigation() == null);
}

test "without a host for downloads the link is followed" {
    var engine: BrowserEngine = try .init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://a.b/", "<a href=/x download>x</a>");
    try support.expectJs(&engine, click_all, "done");
    var next = engine.takeUnloadedNavigation().?;
    defer next.deinit(testing.allocator);
    try testing.expectEqualStrings("https://a.b/x", next.url);
}

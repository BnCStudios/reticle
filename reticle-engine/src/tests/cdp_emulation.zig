//! What a client makes of the page's surroundings.

const std = @import("std");

const Client = @import("cdp_client.zig").Client;
const testing = std.testing;

const done = "\"result\":{}";
const address = "https://site.example/";

test "a page is printed for as long as a client says so" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(address, "<style>p { color: rgb(1, 1, 1) } @media print { p { color: rgb(2, 2, 2) } } @media not print { p { width: 7px } }</style><p>");
    const shown = "[matchMedia('print').matches, matchMedia('screen').matches, matchMedia('all').matches, getComputedStyle(document.querySelector('p')).color, getComputedStyle(document.querySelector('p')).width === '7px'].join()";
    try c.value(shown, "false,true,true,rgb(1, 1, 1),true");
    try c.expect("Emulation.setEmulatedMedia {\"media\":\"print\",\"features\":[]}", done);
    try c.value(shown, "true,false,true,rgb(2, 2, 2),false");
    try c.expect("Emulation.setEmulatedMedia {\"media\":\"\"}", done);
    try c.value(shown, "false,true,true,rgb(1, 1, 1),true");
    try c.expect("Emulation.setEmulatedMedia {\"media\":\"tv\"}", "\"error\":{\"code\":-32000,\"message\":\"Only the media screen and print are supported\"}");
}

test "scripts of pages do not run while they are off, those of a client do" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const page = "<script>document.title = 'ran'</script><noscript><b>none</b></noscript><iframe srcdoc=\"<script>parent.document.title = 'framed'</script>\"></iframe><i onclick=\"document.title = 'clicked'\">";
    const state = "[document.title, document.querySelectorAll('b').length].join()";
    try c.expect("Emulation.setScriptExecutionDisabled {\"value\":true}", done);
    try c.engine.navigateHtml(address, page);
    try c.value("document.querySelector('i').click(); " ++ state, ",1");
    try c.expect("Emulation.setScriptExecutionDisabled {\"value\":false}", done);
    try c.value("document.querySelector('i').click(); " ++ state, "clicked,1");
    try c.engine.navigateHtml(address, page);
    try c.value(state, "framed,0");
}

test "documents that begin while a client bypasses policies have none" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const page = "<meta http-equiv=content-security-policy content=\"script-src 'none'\"><script>document.title = 'ran'</script>";
    for ([_][2][]const u8{ .{ "false", "" }, .{ "true", "ran" } }) |case| {
        try c.expect(try c.arena.allocator().print("Page.setBypassCSP {{\"enabled\":{s}}}", .{case[0]}), done);
        try c.engine.navigateHtml(address, page);
        try c.value("document.title", case[1]);
        try c.engine.navigateHtmlWithHeaders(address, page, .{ .content_security_policy = "default-src 'none'" });
        try c.value("document.title", case[1]);
    }
}

test "pages hear that a client takes the network away" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(address, "<script>var told = ''; onoffline = ononline = e => told += e.type + navigator.onLine + ' '</script><iframe srcdoc='<script>onoffline = () => parent.told += \"framed \"</script>'></iframe>");
    const conditions = "\"latency\":0,\"downloadThroughput\":-1,\"uploadThroughput\":-1}";
    try c.expect("Network.emulateNetworkConditions {\"offline\":true," ++ conditions, done);
    try c.expect("Network.overrideNetworkState {\"offline\":true," ++ conditions, done);
    try c.value("told", "offlinefalse framed ");
    try c.expect("Network.emulateNetworkConditionsByRule {\"matchedNetworkConditions\":[{\"urlPattern\":\"\",\"offline\":false," ++ conditions ++ "]}", "\"result\":{\"ruleIds\":[\"1\"]}");
    try c.value("told + navigator.onLine", "offlinefalse framed onlinetrue true");
    try c.expect("Network.emulateNetworkConditionsByRule {\"matchedNetworkConditions\":[{\"urlPattern\":\"a\",\"offline\":true," ++ conditions ++ "]}", "\"error\":{\"code\":-32000,\"message\":\"Only one rule for every address is supported\"}");
    try c.expect("Network.emulateNetworkConditions {\"offline\":true}", "\"error\":{\"code\":-32602,\"message\":\"offline, latency, downloadThroughput and uploadThroughput are required\"}");
}

test "a client names what is behind a page" {
    var c: Client = try .init(.{ .viewport_width = 1, .viewport_height = 1 });
    defer c.deinit();
    try c.engine.navigateHtml(address, "");
    const plain = try c.send("Page.captureScreenshot {}");
    try c.expect("Emulation.setDefaultBackgroundColorOverride {\"color\":{\"r\":0,\"g\":0,\"b\":0,\"a\":0}}", done);
    try testing.expect(!std.mem.eql(u8, plain, try c.send("Page.captureScreenshot {}")));
    try testing.expectEqual(0, c.engine.state.options.background.a);
    try c.expect("Emulation.setDefaultBackgroundColorOverride {\"color\":{\"r\":300,\"g\":0,\"b\":0}}", done);
    try testing.expectEqual(255, c.engine.state.options.background.r);
    try c.expect("Emulation.setDefaultBackgroundColorOverride", done);
    try testing.expectEqualStrings(plain, try c.send("Page.captureScreenshot {}"));
}

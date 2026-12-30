//! A client makes the network of a page worse than it is.

const std = @import("std");
const interception = @import("interception.zig");
const World = @import("client.zig").World;

const io = std.testing.io;
const testing = std.testing;

fn conditions(comptime is_offline: []const u8, comptime latency: []const u8, comptime download: []const u8) []const u8 {
    return "{\"offline\":" ++ is_offline ++ ",\"latency\":" ++ latency ++ ",\"downloadThroughput\":" ++ download ++ ",\"uploadThroughput\":-1}";
}

test "nothing comes without a network but what a client answers" {
    var world: World = undefined;
    try world.start(&interception.routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const url = try world.url("/two");
    defer testing.allocator.free(url);
    _ = try page.call("Network.emulateNetworkConditions", conditions("true", "0", "-1"));
    try testing.expectEqualStrings("net::ERR_INTERNET_DISCONNECTED", (try page.go(url)).get("errorText").?.string);

    _ = try page.call("Fetch.enable", "{}");
    const going = try client.send(page.session, "Page.navigate", try client.arena.allocator().print("{{\"url\":\"{s}\"}}", .{url}));
    const paused = try client.event(page.session, "Fetch.requestPaused");
    _ = try page.call("Fetch.fulfillRequest", try client.arena.allocator().print("{{\"requestId\":\"{s}\",\"responseCode\":200,\"responseHeaders\":[{{\"name\":\"content-type\",\"value\":\"text/html\"}}],\"body\":\"PHRpdGxlPm1pbmU8L3RpdGxlPg==\"}}", .{paused.string("requestId")}));
    _ = try client.answer(going);
    try page.expect("document.title + navigator.onLine", "minefalse");

    _ = try page.call("Fetch.disable", "{}");
    _ = try page.call("Network.emulateNetworkConditions", conditions("false", "0", "-1"));
    try testing.expect(!(try page.go(url)).contains("errorText"));
    try page.expect("document.title + navigator.onLine", "secondtrue");
}

test "a slow network keeps answers back, but not the client's" {
    var world: World = undefined;
    try world.start(&interception.routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const url = try world.url("/two");
    defer testing.allocator.free(url);
    _ = try page.go(url);
    // The answer has 21 bytes: 300 ms for the way and 420 ms for those.
    _ = try page.call("Network.emulateNetworkConditions", conditions("false", "300", "50"));
    const began = std.Io.Clock.awake.now(io);
    _ = try page.value("globalThis.got = ''; fetch('/two').then(r => r.text()).then(t => got = t), 1");
    try page.expect("got", "");
    while (std.mem.eql(u8, (try page.value("got")).string, "")) try std.Io.sleep(io, .fromMilliseconds(5), .awake);
    try testing.expect(began.untilNow(io, .awake).toMilliseconds() >= 700);
}

//! Dialogs, and pages that go on while the script of another one waits.

const std = @import("std");
const client_mod = @import("client.zig");
const interception = @import("interception.zig");
const max_waiting = @import("../worker.zig").max_waiting;

const Client = client_mod.Client;
const Page = client_mod.Page;
const World = client_mod.World;
const testing = std.testing;
const io = testing.io;

fn evaluation(client: *Client, script: []const u8) ![]const u8 {
    return std.fmt.allocPrint(client.arena.allocator(), "{{\"expression\":{f},\"returnByValue\":true,\"userGesture\":true}}", .{std.json.fmt(script, .{})});
}

/// Begins a script that has to wait.
fn begin(page: Page, script: []const u8) !i64 {
    return page.client.send(page.session, "Runtime.evaluate", try evaluation(page.client, script));
}

fn expectEnd(page: Page, begun: i64, expected: []const u8) !void {
    const answer = try page.client.answer(begun);
    errdefer std.debug.print("{f}\n", .{std.json.fmt(answer, .{})});
    try testing.expectEqualStrings(expected, answer.object.get("result").?.object.get("result").?.object.get("value").?.string);
}

/// Another page of the same context.
fn openBeside(page: Page) !Page {
    const client = page.client;
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"url\":\"about:blank\",\"browserContextId\":\"{s}\"}}", .{page.context});
    const target = (try client.call(null, "Target.createTarget", params)).object.get("targetId").?.string;
    while (true) {
        const attached = try client.event(null, "Target.attachedToTarget");
        if (!std.mem.eql(u8, attached.params.object.get("targetInfo").?.object.get("targetId").?.string, target)) continue;
        return .{ .client = client, .context = page.context, .target = target, .session = attached.string("sessionId") };
    }
}

fn expectDialog(page: Page, kind: []const u8, message: []const u8) !void {
    const event = try page.client.event(page.session, "Page.javascriptDialogOpening");
    try testing.expectEqualStrings(kind, event.string("type"));
    try testing.expectEqualStrings(message, event.string("message"));
    try testing.expectEqualStrings(page.target, event.string("frameId"));
}

const accept = "{\"accept\":true}";
const dismiss = "{\"accept\":false}";

fn handle(page: Page, params: []const u8) !void {
    _ = try page.call("Page.handleJavaScriptDialog", params);
}

test "a client answers dialogs" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    // Nobody hears of them yet.
    try page.expect("String([alert('a'), confirm('b'), prompt('c', 'd')])", ",false,");
    try testing.expectEqualStrings("No dialog is showing", try client.refusal(page.session, "Page.handleJavaScriptDialog", accept));
    _ = try page.call("Page.enable", "{}");

    const script = try begin(page, "String([alert(), confirm('sure?'), confirm({}), prompt('name\\ud800', 'anon'), prompt(), prompt('x')])");
    try expectDialog(page, "alert", "");
    try handle(page, dismiss);
    try testing.expect(!(try client.event(page.session, "Page.javascriptDialogClosed")).params.object.get("result").?.bool);
    try expectDialog(page, "confirm", "sure?");
    try testing.expectEqualStrings("accept: a boolean is required", try client.refusal(page.session, "Page.handleJavaScriptDialog", "{}"));
    try handle(page, accept);
    try testing.expect((try client.event(page.session, "Page.javascriptDialogClosed")).params.object.get("result").?.bool);
    try expectDialog(page, "confirm", "[object Object]");
    try handle(page, dismiss);
    const asked = try client.event(page.session, "Page.javascriptDialogOpening");
    try testing.expectEqualStrings("name\u{fffd}", asked.string("message"));
    try testing.expectEqualStrings("anon", asked.string("defaultPrompt"));
    try handle(page, "{\"accept\":true,\"promptText\":\"J\u{f6}\"}");
    try expectDialog(page, "prompt", "");
    try handle(page, accept);
    try expectDialog(page, "prompt", "x");
    try handle(page, dismiss);
    try expectEnd(page, script, ",true,false,J\u{f6},,");
    try testing.expectEqualStrings("No dialog is showing", try client.refusal(page.session, "Page.handleJavaScriptDialog", accept));
}

test "a dialog ends when nobody hears of it any more" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const second = try world.client();
    const page = try client.openPage();
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"targetId\":\"{s}\",\"flatten\":true}}", .{page.target});
    const other = (try second.call(null, "Target.attachToTarget", params)).object.get("sessionId").?.string;
    _ = try second.call(other, "Page.enable", "{}");
    const script = try begin(page, "String([confirm('a'), confirm('b')])");
    _ = try second.event(other, "Page.javascriptDialogOpening");
    try testing.expectEqual(null, client.seen(page.session, "Page.javascriptDialogOpening"));
    // The connection ends.
    second.close();
    try expectEnd(page, script, "false,false");
}

test "the other pages go on while scripts wait, whichever is answered first" {
    var world: World = undefined;
    try world.start(&interception.routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const first = try client.openPage();
    const second = try openBeside(first);
    const third = try openBeside(first);
    _ = try first.call("Page.enable", "{}");
    _ = try second.call("Page.enable", "{}");
    for ([_][2]Page{ .{ first, second }, .{ second, first } }) |order| {
        const a = try begin(first, "globalThis.n = 'a' + confirm('one')");
        try expectDialog(first, "confirm", "one");
        // It waits for its turn, in the page whose script waits.
        const later = try begin(first, "n + '!'");
        const b = try begin(second, "'b' + confirm('two')");
        try expectDialog(second, "confirm", "two");
        try third.expect("String(1 + 1)", "2");
        try testing.expect(!client.answers.contains(later));
        for (order, 0..) |page, i| {
            try handle(page, accept);
            if (std.mem.eql(u8, page.target, first.target)) {
                try expectEnd(first, a, "atrue");
                try expectEnd(first, later, "atrue!");
            } else try expectEnd(second, b, "btrue");
            if (i == 0) try third.expect("String(3)", "3");
        }
    }
    // The same with a request that a client holds, and with timers.
    const paused = try interception.hold(&world, first);
    try second.expect("new Promise(go => setTimeout(() => go('later'), 20))", "later");
    const url = try world.url("/two");
    defer testing.allocator.free(url);
    _ = try third.go(url);
    try third.expect("document.title", "second");
    const held = try begin(second, "String(confirm('two'))");
    try expectDialog(second, "confirm", "two");
    const go_on = try std.fmt.allocPrint(client.arena.allocator(), "{{\"requestId\":\"{s}\"}}", .{paused.string("requestId")});
    _ = try first.call("Fetch.continueRequest", go_on);
    // Its next script waits as well.
    const next = try client.event(first.session, "Fetch.requestPaused");
    try handle(second, dismiss);
    try expectEnd(second, held, "false");
    _ = try first.call("Fetch.continueRequest", try std.fmt.allocPrint(client.arena.allocator(), "{{\"requestId\":\"{s}\"}}", .{next.string("requestId")}));
    try first.expect("out + document.title", "abfirst");
}

test "more scripts wait than there may be threads for" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    var pages: [max_waiting + 3]Page = undefined;
    var begun: [pages.len]i64 = undefined;
    pages[0] = try client.openPage();
    for (pages[1..]) |*page| page.* = try openBeside(pages[0]);
    for (&pages) |page| _ = try page.call("Page.enable", "{}");
    for (&pages, &begun) |page, *script| script.* = try begin(page, "String(confirm('?'))");
    // The last two have not begun, as the one before them stands in the way.
    for (pages[0 .. max_waiting + 1]) |page| try expectDialog(page, "confirm", "?");
    // One far below goes first.
    try handle(pages[3], accept);
    // Had it begun, its dialog would be there: its script was sent before.
    try testing.expectEqual(null, client.seen(pages[max_waiting + 1].session, "Page.javascriptDialogOpening"));
    try expectEnd(pages[3], begun[3], "true");
    try expectDialog(pages[max_waiting + 1], "confirm", "?");
    for (&pages, begun, 0..) |page, script, i| if (i != 3) {
        if (i == max_waiting + 2) try expectDialog(page, "confirm", "?");
        try handle(page, dismiss);
        try expectEnd(page, script, "false");
    };
}

const Way = enum { target, page, stop, context, client, server };

/// Ends the wait of two pages in one of these ways.
fn endWith(way: Way) !void {
    var world: World = undefined;
    try world.start(&interception.routes, .{});
    var is_open = true;
    defer if (is_open) world.stop();
    const client = try world.client();
    var is_connected = true;
    defer if (is_connected) client.close();
    const arena = client.arena.allocator();
    const first = try client.openPage();
    const second = try openBeside(first);
    _ = try second.call("Page.enable", "{}");
    _ = try interception.hold(&world, first);
    const script = try begin(second, "confirm('?'); for (let i = 0; ; i++) Math.abs(i)");
    try expectDialog(second, "confirm", "?");
    switch (way) {
        .target => for ([_]Page{ first, second }) |page| {
            _ = try client.call(null, "Target.closeTarget", try std.fmt.allocPrint(arena, "{{\"targetId\":\"{s}\"}}", .{page.target}));
        },
        .page => for ([_]Page{ second, first }) |page| {
            _ = try page.call("Page.close", "{}");
            _ = try client.event(null, "Target.detachedFromTarget");
        },
        .stop => {
            _ = try second.call("Runtime.terminateExecution", "{}");
            try testing.expect((try client.answer(script)).object.contains("error"));
            _ = try first.call("Page.stopLoading", "{}");
            try first.expect("document.title", "first");
        },
        .context => {
            _ = try client.call(null, "Target.disposeBrowserContext", try std.fmt.allocPrint(arena, "{{\"browserContextId\":\"{s}\"}}", .{first.context}));
            try (try client.openPage()).expect("'on'", "on");
        },
        .client => {
            client.close();
            is_connected = false;
            const other = try world.client();
            defer other.close();
            try (try other.openPage()).expect("'on'", "on");
        },
        .server => {
            is_open = false;
            world.stop();
        },
    }
}

test "scripts that wait end with their pages, their context, their client and the server" {
    for (std.enums.values(Way)) |way| {
        errdefer std.debug.print("{t}\n", .{way});
        try endWith(way);
    }
}

test "a page asks before it is left once somebody has used it" {
    var world: World = undefined;
    try world.start(&interception.routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try page.call("Page.enable", "{}");
    const two = try world.url("/two");
    defer testing.allocator.free(two);
    const first = try world.url("/framed");
    defer testing.allocator.free(first);
    const listen = "globalThis.told = 0; onbeforeunload = () => { told++; alert('no'); return 'stay'; }; String(told)";
    // Nobody has used it.
    _ = try page.call("Runtime.evaluate", "{\"expression\":\"onbeforeunload = () => 'stay'\"}");
    try testing.expect(!(try page.go(two)).contains("errorText"));

    try expectEnd(page, try begin(page, listen), "0");
    const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"url\":\"{s}\"}}", .{first});
    var going = try client.send(page.session, "Page.navigate", params);
    try expectDialog(page, "beforeunload", "");
    try handle(page, dismiss);
    try testing.expectEqualStrings("net::ERR_ABORTED", (try client.answer(going)).object.get("result").?.object.get("errorText").?.string);
    try page.expect("document.title + told", "second1");
    // The page itself, and then the history.
    _ = try page.value("location = '/framed', 1");
    try expectDialog(page, "beforeunload", "");
    try handle(page, dismiss);
    try page.expect("document.title + told", "second2");
    _ = try page.call("Page.close", "{}");
    try expectDialog(page, "beforeunload", "");
    try handle(page, dismiss);
    try page.expect("document.title + told", "second3");
    going = try client.send(page.session, "Page.navigate", params);
    try expectDialog(page, "beforeunload", "");
    try handle(page, accept);
    try testing.expect(!(try client.answer(going)).object.get("result").?.object.contains("errorText"));

    try expectEnd(page, try begin(page, listen), "0");
    _ = try page.call("Page.close", "{}");
    try expectDialog(page, "beforeunload", "");
    client.events.clearRetainingCapacity();
    try handle(page, accept);
    _ = try client.event(null, "Target.detachedFromTarget");
}

test "a page is left when nobody is there any more to ask" {
    var world: World = undefined;
    try world.start(&interception.routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    const watcher = try world.client();
    defer watcher.close();
    const target = try watcher.arena.allocator().print("{{\"targetId\":\"{s}\",\"flatten\":true}}", .{page.target});
    var other = page;
    other.client = watcher;
    other.session = (try watcher.call(null, "Target.attachToTarget", target)).object.get("sessionId").?.string;
    _ = try page.call("Page.enable", "{}");
    const first = try world.url("/framed");
    defer testing.allocator.free(first);
    try testing.expect(!(try page.go(first)).contains("errorText"));
    try expectEnd(page, try begin(page, "onbeforeunload = () => 'stay'; 'set'"), "set");
    const url = try world.url("/two");
    defer testing.allocator.free(url);
    _ = try client.send(page.session, "Page.navigate", try client.arena.allocator().print("{{\"url\":\"{s}\"}}", .{url}));
    try expectDialog(page, "beforeunload", "");
    _ = try client.call(null, "Target.detachFromTarget", try client.arena.allocator().print("{{\"sessionId\":\"{s}\"}}", .{page.session}));
    while (!std.mem.eql(u8, (try other.value("location.pathname")).string, "/two")) {}
}

/// Has no memory for what an arena needs for the body of an answer.
const Refusing = struct {
    const len = 300_000;
    const allocator: std.mem.Allocator = .{ .ptr = undefined, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };

    fn alloc(_: *anyopaque, wanted: usize, alignment: std.mem.Alignment, address: usize) ?[*]u8 {
        return if (wanted >= len / 2 * 3 and wanted < len / 2 * 3 + 10_000) null else testing.allocator.rawAlloc(wanted, alignment, address);
    }

    fn resize(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, wanted: usize, address: usize) bool {
        return testing.allocator.rawResize(memory, alignment, wanted, address);
    }

    fn remap(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, wanted: usize, address: usize) ?[*]u8 {
        return testing.allocator.rawRemap(memory, alignment, wanted, address);
    }

    fn free(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, address: usize) void {
        testing.allocator.rawFree(memory, alignment, address);
    }
};

test "a message about the requests of a page that fails harms no other page" {
    var world: World = undefined;
    try world.startWith(Refusing.allocator, &interception.routes, .{});
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const arena = client.arena.allocator();
    const first = try client.openPage();
    const second = try openBeside(first);
    _ = try interception.hold(&world, first);
    const other = try interception.hold(&world, second);
    const body = try arena.alloc(u8, std.base64.standard.Encoder.calcSize(Refusing.len));
    const plain = try arena.alloc(u8, Refusing.len);
    @memset(plain, ' ');
    _ = std.base64.standard.Encoder.encode(body, plain);
    _ = try client.send(second.session, "Fetch.fulfillRequest", try std.fmt.allocPrint(arena, "{{\"requestId\":\"{s}\",\"responseCode\":200,\"body\":\"{s}\"}}", .{ other.string("requestId"), body }));
    _ = try client.event(second.session, "Inspector.targetCrashed");
    _ = try first.call("Fetch.disable", "{}");
    try first.expect("out + document.title", "abfirst");
}

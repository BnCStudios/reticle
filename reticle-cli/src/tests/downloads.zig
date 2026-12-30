//! Files that pages send to the disk.

const std = @import("std");
const client_mod = @import("client.zig");

const Client = client_mod.Client;
const Page = client_mod.Page;
const World = client_mod.World;
const testing = std.testing;
const io = testing.io;

const html = "Content-Type: text/html\r\n";
const routes = [_]@import("site").Route{
    .{ "/", .{ .headers = html, .body = "<title>links</title><iframe src=/inner></iframe>" } },
    .{ "/inner", .{ .headers = html, .body = "inner" } },
    .{ "/boxed", .{ .headers = html, .body = "<iframe sandbox='allow-scripts allow-same-origin' src=/inner></iframe>" } },
    .{ "/plain", .{ .headers = "Content-Type: text/plain\r\n", .body = "plain text" } },
    .{ "/file.bin", .{ .headers = "Content-Type: application/octet-stream\r\nSet-Cookie: got=it\r\n", .body = "\x00\x01\xfa\xfb" } },
    .{ "/named", .{ .headers = "Content-Type: text/plain\r\nContent-Disposition: attachment; filename=x; filename*=UTF-8''..%2Fh%C3%A9.txt\r\n", .body = "named" } },
    .{ "/moved", .{ .status = "302 Found", .headers = "Location: /named\r\n" } },
    .{ "/slow", .{ .headers = "Content-Disposition: attachment; filename=big.txt\r\n", .body = "abcdef", .stalls = true } },
    .{ "/missing", .{ .is_missing = true } },
};

/// A page, and a folder that may not be there yet for what it saves.
const Desk = struct {
    world: World,
    client: *Client,
    page: Page,
    tmp: testing.TmpDir,

    fn start(self: *Desk, path: []const u8, behavior: []const u8) !void {
        self.tmp = testing.tmpDir(.{ .iterate = true });
        errdefer self.tmp.cleanup();
        try self.world.start(&routes, .{});
        errdefer self.world.stop();
        self.client = try self.world.client();
        errdefer self.client.close();
        self.page = try self.client.openPage();
        _ = try self.page.call("Page.enable", "{}");
        try self.behave(behavior, true);
        const url = try self.world.url(path);
        defer testing.allocator.free(url);
        _ = try self.page.go(url);
        try self.page.expect("new Promise(done => { const look = () => document.readyState == 'complete' ? done('loaded') : setTimeout(look, 5); look() })", "loaded");
    }

    fn behave(self: *Desk, behavior: []const u8, hears: bool) !void {
        const arena = self.client.arena.allocator();
        const root = try self.tmp.dir.realPathFileAlloc(io, ".", arena);
        const folder = try std.fs.path.join(arena, &.{ root, "new", "files" });
        _ = try self.client.call(null, "Browser.setDownloadBehavior", try arena.print("{{\"behavior\":\"{s}\",\"browserContextId\":\"{s}\",\"downloadPath\":{f},\"eventsEnabled\":{}}}", .{ behavior, self.page.context, std.json.fmt(folder, .{}), hears }));
    }

    fn stop(self: *Desk) void {
        self.client.close();
        self.world.stop();
        self.tmp.cleanup();
    }

    /// Clicks a link that is made for it, in the page or in its frame.
    fn click(self: *Desk, where: []const u8, attributes: []const u8) !void {
        const script = try self.client.arena.allocator().print("(d => {{ d.body.insertAdjacentHTML('beforeend', `<a {s}>x</a>`); d.body.lastChild.click(); return 'clicked' }})({s})", .{ attributes, where });
        try self.page.expect(script, "clicked");
    }

    const Begun = struct { guid: []const u8, name: []const u8, frame: []const u8 };

    fn begun(self: *Desk) !Begun {
        const event = try self.client.event(null, "Browser.downloadWillBegin");
        return .{ .guid = event.string("guid"), .name = event.string("suggestedFilename"), .frame = event.string("frameId") };
    }

    /// The last event of the download, which has to end like this.
    fn end(self: *Desk, guid: []const u8, state: []const u8) !std.json.ObjectMap {
        while (true) {
            const event = try self.client.event(null, "Browser.downloadProgress");
            try testing.expectEqualStrings(guid, event.string("guid"));
            if (std.mem.eql(u8, event.string("state"), "inProgress")) continue;
            try testing.expectEqualStrings(state, event.string("state"));
            return event.params.object;
        }
    }

    fn expectFile(self: *Desk, name: []const u8, content: []const u8) !void {
        const path = try std.fs.path.join(self.client.arena.allocator(), &.{ "new", "files", name });
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectEqualStrings(content, try self.tmp.dir.readFileAlloc(io, path, self.client.arena.allocator(), .limited(1 << 20)));
    }

    fn expectFiles(self: *Desk, count: usize) !void {
        try testing.expectEqual(count, try self.countFiles());
    }

    fn countFiles(self: *Desk) !usize {
        var dir = try self.tmp.dir.openDir(io, "new/files", .{ .iterate = true });
        defer dir.close(io);
        var all = dir.iterate();
        var found: usize = 0;
        while (try all.next(io)) |_| found += 1;
        return found;
    }

    fn expectSaved(self: *Desk, name: []const u8, file: []const u8, content: []const u8) !void {
        const file_begun = try self.begun();
        try testing.expectEqualStrings(name, file_begun.name);
        const ended = try self.end(file_begun.guid, "completed");
        try testing.expectEqual(@as(i64, @intCast(content.len)), ended.get("receivedBytes").?.integer);
        try testing.expectEqualStrings(file, std.fs.path.basename(ended.get("filePath").?.string));
        try self.expectFile(file, content);
    }
};

test "a page sends files into the folder of the client, and stays" {
    var desk: Desk = undefined;
    try desk.start("/", "allow");
    defer desk.stop();
    try desk.click("document", "href=/plain download=../../mine.txt");
    try desk.expectSaved("_.._mine.txt", "_.._mine.txt", "plain text");
    try desk.click("document", "href=/plain download=../../mine.txt");
    try desk.expectSaved("_.._mine.txt", "_.._mine (1).txt", "plain text");
    // What the server says goes before that.
    try desk.click("document", "href=/moved download=mine.txt");
    try desk.expectSaved("_hé.txt", "_hé.txt", "named");
    try desk.click("document", "href=/file.bin");
    try desk.expectSaved("file.bin", "file.bin", "\x00\x01\xfa\xfb");
    try desk.click("document", "download=made.txt href=data:text/plain,abc%20d");
    try desk.expectSaved("made.txt", "made.txt", "abc d");
    try desk.page.expect("document.title + document.cookie", "linksgot=it");
    try desk.expectFiles(5);
}

test "a client names files by their downloads, and hears which frame began one" {
    var desk: Desk = undefined;
    try desk.start("/", "allowAndName");
    defer desk.stop();
    for ([_][]const u8{ "href=/named", "href=/plain download" }) |link| {
        try desk.click("frames[0].document", link);
        const begun = try desk.begun();
        try testing.expect(std.mem.startsWith(u8, begun.frame, desk.page.target) and begun.frame.len > desk.page.target.len);
        _ = try desk.end(begun.guid, "completed");
        try desk.expectFile(begun.guid, if (link.len == 11) "named" else "plain text");
    }
    try desk.expectFiles(2);
}

test "a navigation to a file ends, and the file comes" {
    var desk: Desk = undefined;
    try desk.start("/", "allow");
    defer desk.stop();
    const url = try desk.world.url("/file.bin");
    defer testing.allocator.free(url);
    try testing.expectEqualStrings("net::ERR_ABORTED", (try desk.page.go(url)).get("errorText").?.string);
    try desk.expectSaved("file.bin", "file.bin", "\x00\x01\xfa\xfb");
    // A client that answers the request itself has the same say.
    _ = try desk.page.call("Fetch.enable", "{\"patterns\":[{\"requestStage\":\"Response\"}]}");
    try desk.click("document", "href=/named");
    const paused = try desk.client.event(desk.page.session, "Fetch.requestPaused");
    _ = try desk.page.call("Fetch.continueRequest", try desk.client.arena.allocator().print("{{\"requestId\":\"{s}\"}}", .{paused.string("requestId")}));
    try desk.expectSaved("_hé.txt", "_hé.txt", "named");
    try desk.page.expect("document.title", "links");
}

test "a download ends when the client wants, and leaves nothing" {
    var desk: Desk = undefined;
    try desk.start("/", "allow");
    defer desk.stop();
    const arena = desk.client.arena.allocator();
    try desk.click("document", "href=/slow");
    const begun = try desk.begun();
    try testing.expectEqualStrings("big.txt", begun.name);
    // The page goes on meanwhile.
    try desk.page.expect("document.title", "links");
    const named = try arena.print("{{\"guid\":\"{s}\",\"browserContextId\":\"{s}\"}}", .{ begun.guid, desk.page.context });
    _ = try desk.client.call(null, "Browser.cancelDownload", named);
    _ = try desk.end(begun.guid, "canceled");
    try desk.expectFiles(0);
    try testing.expectEqualStrings("No download item found for the given GUID", try desk.client.refusal(null, "Browser.cancelDownload", named));
}

test "a download outlives its page but not its context" {
    var desk: Desk = undefined;
    try desk.start("/", "allow");
    defer desk.stop();
    const arena = desk.client.arena.allocator();
    try desk.click("document", "href=/slow");
    const begun = try desk.begun();
    _ = try desk.client.call(null, "Target.closeTarget", try arena.print("{{\"targetId\":\"{s}\"}}", .{desk.page.target}));
    const progress = try desk.client.event(null, "Browser.downloadProgress");
    try testing.expectEqualStrings("inProgress", progress.string("state"));
    try desk.expectFiles(1);
    const of_context = try arena.print("{{\"guid\":\"{s}\",\"browserContextId\":\"{s}\"}}", .{ begun.guid, desk.page.context });
    _ = try desk.client.call(null, "Target.disposeBrowserContext", of_context);
    // Its thread ends beside this one.
    for (0..2000) |_| {
        if (try desk.countFiles() == 0) return;
        try std.Io.sleep(io, .fromMilliseconds(5), .awake);
    }
    return error.FileIsLeft;
}

test "what does not come, or may not, is canceled" {
    var desk: Desk = undefined;
    try desk.start("/", "allow");
    defer desk.stop();
    try desk.click("document", "href=/missing download=a.txt");
    const missing = try desk.begun();
    try testing.expectEqualStrings("a.txt", missing.name);
    _ = try desk.end(missing.guid, "canceled");
    try desk.click("document", "href=/nowhere download=b.txt");
    _ = try desk.end((try desk.begun()).guid, "canceled");
    try desk.behave("deny", true);
    try desk.click("document", "href=/named");
    _ = try desk.end((try desk.begun()).guid, "canceled");
    try desk.expectFiles(0);

    // Without events the files still come.
    try desk.behave("allow", false);
    try desk.click("document", "href=/named");
    while (try desk.countFiles() == 0) try std.Io.sleep(io, .fromMilliseconds(5), .awake);
    try testing.expectEqual(null, desk.client.seen(null, "Browser.downloadWillBegin"));
    for ([_]struct { []const u8, []const u8 }{
        .{ "{\"behavior\":\"allow\"}", "downloadPath not provided" },
        .{ "{\"behavior\":\"allow\",\"downloadPath\":\"here\"}", "downloadPath not provided" },
        .{ "{\"behavior\":\"always\"}", "Invalid parameters" },
    }) |case| try testing.expectEqualStrings(case[1], try desk.client.refusal(null, "Browser.setDownloadBehavior", case[0]));
}

test "a sandboxed frame saves nothing" {
    var desk: Desk = undefined;
    try desk.start("/boxed", "allow");
    defer desk.stop();
    try desk.click("frames[0].document", "href=/plain download=a.txt");
    try desk.click("document", "href=/plain download=b.txt");
    try desk.expectSaved("b.txt", "b.txt", "plain text");
    try desk.expectFiles(1);
}

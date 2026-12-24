const std = @import("std");
const paired = @import("paired");
const serve = @import("serve.zig");

const testing = std.testing;
const Session = paired.session.Session;

/// Runs the engine side in-process behind the same framing as the pipe.
const Loopback = struct {
    server: serve.Server,
    requests: paired.frame.Splitter = .{ .gpa = testing.allocator },
    replies: std.Io.Writer.Allocating = .init(testing.allocator),
    taken: usize = 0,
    /// Origin in the engine's trace that is reported as the other one.
    forged_origin: ?[]const u8 = null,

    fn init() !Loopback {
        return .{ .server = try .init(testing.allocator, paired.pages.viewport) };
    }

    fn deinit(self: *Loopback) void {
        self.server.deinit();
        self.requests.deinit();
        self.replies.deinit();
    }

    fn link(self: *Loopback) paired.session.Link {
        return .{ .ctx = self, .sendFn = send, .recvFn = recv };
    }

    fn send(ctx: *anyopaque, bytes: []const u8) anyerror!void {
        const self: *Loopback = @ptrCast(@alignCast(ctx));
        try self.requests.push(bytes);
        while (try self.requests.next()) |message| {
            const from = self.replies.written().len;
            try self.server.answer(message, &self.replies.writer);
            const forged = self.forged_origin orelse continue;
            const reply = self.replies.written()[from..];
            const other = if (std.mem.eql(u8, forged, "agent")) "human" else "agent";
            _ = std.mem.replace(u8, reply, forged, other, reply);
        }
    }

    fn recv(ctx: *anyopaque, buf: []u8) anyerror!usize {
        const self: *Loopback = @ptrCast(@alignCast(ctx));
        const rest = self.replies.written()[self.taken..];
        const n = @min(buf.len, rest.len);
        @memcpy(buf[0..n], rest[0..n]);
        self.taken += n;
        return n;
    }
};

test "the engine answers every slice and an altered page differs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var loopback: Loopback = try .init();
    defer loopback.deinit();
    var s: Session = .init(arena, loopback.link());

    const page = paired.pages.find("block-flow").?;
    const first = try paired.collect.collect(arena, testing.io, &s, page, page.html);
    const again = try paired.collect.collect(arena, testing.io, &s, page, page.html);
    const altered = try paired.collect.collect(arena, testing.io, &s, page, try paired.pages.alter(arena, page.html));
    try testing.expect(!first.lost and !again.lost and !altered.lost);
    for (paired.judge.static_slices) |slice| {
        const reference = first.samples.get(slice).?.evidence;
        // Evidence tags carry the slice names, so this rules out `unsupported`.
        try testing.expectEqualStrings(@tagName(slice), @tagName(reference));
        try testing.expectEqual(reference.sha256().?, again.samples.get(slice).?.evidence.sha256().?);
        const verdict = try paired.judge.judge(arena, reference, altered.samples.get(slice).?.evidence);
        if (slice == .dom or slice == .pixels) try testing.expectEqual(.different, verdict.status);
    }
    try testing.expect(first.samples.get(.pixels).?.evidence.pixels.width == paired.pages.viewport[0]);
}

test "added methods validate input and unknown ones stay unknown" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var loopback: Loopback = try .init();
    defer loopback.deinit();
    var s: Session = .init(arena, loopback.link());

    const version = try s.call("Browser.getVersion", paired.session.NoParams{});
    try testing.expectEqualStrings("zig-browser", paired.session.stringAt(version.result, &.{"product"}).?);
    try testing.expectEqualStrings(serve.optimize_mode, paired.session.stringAt(version.result, &.{"optimizeMode"}).?);
    try testing.expectEqual(paired.session.method_not_found, (try s.call("Nope.nope", paired.session.NoParams{})).failure.code);
    try testing.expectEqualStrings("MissingHtml", (try s.call("Page.setDocumentContent", .{ .frameId = "f" })).failure.message);
    try testing.expectEqualStrings("MissingFrameId", (try s.call("Page.setDocumentContent", .{ .html = "" })).failure.message);
    try testing.expectEqualStrings("InvalidDimension", (try s.call("Emulation.setDeviceMetricsOverride", .{ .width = 0, .height = 5 })).failure.message);

    _ = (try s.call("Emulation.setDeviceMetricsOverride", .{ .width = 40, .height = 30 })).result;
    const page = paired.pages.find("block-flow").?;
    const outcome = try paired.collect.collect(arena, testing.io, &s, page, page.html);
    const image = outcome.samples.get(.pixels).?.evidence.pixels;
    try testing.expectEqual([2]u32{ 40, 30 }, [2]u32{ image.width, image.height });
}

test "a resize keeps the document and lays it out again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var loopback: Loopback = try .init();
    defer loopback.deinit();
    var s: Session = .init(arena, loopback.link());
    const page = paired.pages.find("block-flow").?;

    const large = try paired.collect.collect(arena, testing.io, &s, page, page.html);
    _ = (try s.call("Emulation.setDeviceMetricsOverride", .{ .width = 40, .height = 30 })).result;
    const resized = (try s.call("Page.captureScreenshot", .{ .format = "png" })).result;
    try testing.expectEqualStrings("InvalidDimension", (try s.call("Emulation.setDeviceMetricsOverride", .{ .width = 1 << 20, .height = 30 })).failure.message);
    const kept = (try s.call("Page.captureScreenshot", .{ .format = "png" })).result;
    const small = try paired.collect.collect(arena, testing.io, &s, page, page.html);
    const loaded = (try s.call("Page.captureScreenshot", .{ .format = "png" })).result;

    // The same picture as loading the page at the new size, not a blank one.
    const expected = paired.session.stringAt(loaded, &.{"data"}).?;
    try testing.expectEqualStrings(expected, paired.session.stringAt(resized, &.{"data"}).?);
    try testing.expectEqualStrings(expected, paired.session.stringAt(kept, &.{"data"}).?);
    try testing.expect(!std.meta.eql(large.samples.get(.pixels).?.evidence.sha256(), small.samples.get(.pixels).?.evidence.sha256()));
    try testing.expect(std.mem.indexOfNone(u8, small.samples.get(.pixels).?.evidence.pixels.rgba, &.{255}) != null);
}

/// Answers page loading, then refuses or drops everything from the DOM on.
const Partial = struct {
    drops: bool,
    sent: usize = 0,
    reply: std.Io.Writer.Allocating = .init(testing.allocator),
    taken: usize = 0,

    fn send(ctx: *anyopaque, bytes: []const u8) anyerror!void {
        const self: *Partial = @ptrCast(@alignCast(ctx));
        self.sent += 1;
        const loading = std.mem.indexOf(u8, bytes, "\"Page.getFrameTree\"") != null or
            std.mem.indexOf(u8, bytes, "\"Page.setDocumentContent\"") != null;
        if (loading) {
            try self.reply.writer.print("{{\"id\":{d},\"result\":{{\"frameTree\":{{\"frame\":{{\"id\":\"f\"}}}}}}}}\x00", .{self.sent});
        } else if (!self.drops) {
            try self.reply.writer.print("{{\"id\":{d},\"error\":{{\"code\":-32601,\"message\":\"no\"}}}}\x00", .{self.sent});
        }
    }

    fn recv(ctx: *anyopaque, buf: []u8) anyerror!usize {
        const self: *Partial = @ptrCast(@alignCast(ctx));
        const rest = self.reply.written()[self.taken..];
        const n = @min(buf.len, rest.len);
        @memcpy(buf[0..n], rest[0..n]);
        self.taken += n;
        return n;
    }
};

test "collection stops at a lost transport but not at an unsupported slice" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const page = paired.pages.find("block-flow").?;
    for ([_]bool{ true, false }) |drops| {
        var peer: Partial = .{ .drops = drops };
        defer peer.reply.deinit();
        var s: Session = .init(arena, .{ .ctx = &peer, .sendFn = Partial.send, .recvFn = Partial.recv });
        const outcome = try paired.collect.collect(arena, testing.io, &s, page, page.html);
        try testing.expectEqual(drops, outcome.lost);
        if (drops) {
            // Two requests to load the page and the one that got no answer.
            try testing.expectEqual(3, peer.sent);
            for (paired.judge.static_slices) |slice| {
                try testing.expectEqualStrings("PeerClosed", outcome.samples.get(slice).?.evidence.failed);
            }
        } else {
            try testing.expect(peer.sent > 6);
            for (paired.judge.static_slices) |slice| {
                try testing.expect(outcome.samples.get(slice).?.evidence == .unsupported);
            }
        }
    }
}

test "a closed peer loses the browser and fails every slice" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const Closed = struct {
        fn send(_: *anyopaque, _: []const u8) anyerror!void {}
        fn recv(_: *anyopaque, _: []u8) anyerror!usize {
            return 0;
        }
    };
    var nothing: u8 = 0;
    var s: Session = .init(arena_state.allocator(), .{ .ctx = &nothing, .sendFn = Closed.send, .recvFn = Closed.recv });
    const page = &paired.pages.all[0];
    const outcome = try paired.collect.collect(arena_state.allocator(), testing.io, &s, page, page.html);
    try testing.expect(outcome.lost);
    for (paired.judge.static_slices) |slice| try testing.expect(outcome.samples.get(slice).?.evidence == .failed);
}

fn addDocuments(arena: std.mem.Allocator, s: *Session) !void {
    for (try paired.interactions.documents(arena)) |document| {
        try testing.expect(try s.call("Fixture.addDocument", document) == .result);
    }
}

test "the engine performs every interaction and both actors reach the same page" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var loopback: Loopback = try .init();
    defer loopback.deinit();
    var s: Session = .init(arena, loopback.link());
    try addDocuments(arena, &s);

    for (&paired.interactions.all) |*item| {
        errdefer std.debug.print("page {s}\n", .{item.id});
        const seen = try paired.interact.collect(arena, testing.io, &s, item, .synchronous);
        try testing.expect(!seen.lost);
        for (item.slices()) |slice| {
            try testing.expectEqualStrings(@tagName(slice), @tagName(seen.samples.get(slice).?.evidence));
        }
        try testing.expect(seen.samples.get(.events).?.evidence.events.len > 0);
        const idle = try paired.interact.collectIdle(arena, testing.io, &s, item, .synchronous);
        try testing.expectEqualStrings("", idle.samples.get(.events).?.evidence.events);
        try testing.expectEqualStrings(try std.mem.concat(arena, u8, &.{ paired.interactions.origin, "/", item.id }), idle.samples.get(.url).?.evidence.url);
        // The previous visit's log and state must not carry over.
        const again = try paired.interact.collect(arena, testing.io, &s, item, .synchronous);
        for (item.slices()) |slice| {
            try testing.expectEqual(seen.samples.get(slice).?.evidence.sha256().?, again.samples.get(slice).?.evidence.sha256().?);
        }
    }

    const insert = try paired.interact.collect(arena, testing.io, &s, paired.interactions.find("input-maxlength-insert").?, .synchronous);
    try testing.expect(std.mem.indexOf(u8, insert.samples.get(.events).?.evidence.events, "insertText \"ab\u{1f600}\" value=\"\"\n") != null);

    const click = paired.interactions.find("input-button-click").?;
    const human = try paired.interact.collectAs(arena, testing.io, &s, click, .human);
    const agent = try paired.interact.collectAs(arena, testing.io, &s, click, .agent);
    for (click.slices()) |slice| {
        const verdict = try paired.judge.judgeNamed(arena, .{ "human", "agent" }, human.samples.get(slice).?.evidence, agent.samples.get(slice).?.evidence);
        try testing.expectEqualStrings("", verdict.detail);
        try testing.expectEqual(.equal, verdict.status);
    }
    const events = agent.samples.get(.events).?.evidence.events;
    try testing.expectEqual(1, std.mem.count(u8, events, "\nclick #go button=0 buttons=0\n"));

    const link = paired.interactions.find("input-link-click").?;
    const followed = try paired.interact.collectAs(arena, testing.io, &s, link, .agent);
    try testing.expectEqualStrings("https://paired.example/landed", followed.samples.get(.url).?.evidence.url);
    // Noted on the page that was left.
    try testing.expect(std.mem.indexOf(u8, followed.samples.get(.events).?.evidence.events, "click #link") != null);
}

test "input that the trace attributes to the other actor is not accepted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var loopback: Loopback = try .init();
    defer loopback.deinit();
    var s: Session = .init(arena, loopback.link());
    try addDocuments(arena, &s);
    const item = paired.interactions.find("input-button-click").?;
    for ([_]paired.interact.Actor{ .human, .agent }) |actor| {
        loopback.forged_origin = @tagName(actor);
        const outcome = try paired.interact.collectAs(arena, testing.io, &s, item, actor);
        try testing.expect(!outcome.lost);
        for (item.slices()) |slice| {
            const evidence = outcome.samples.get(slice).?.evidence;
            try testing.expectEqualStrings("failed", @tagName(evidence));
            const why = evidence.failed;
            try testing.expect(std.mem.startsWith(u8, why, "the trace has input of origin"));
        }
    }
}

test "a refused agent action fails the page instead of comparing it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var loopback: Loopback = try .init();
    defer loopback.deinit();
    var s: Session = .init(arena, loopback.link());
    try addDocuments(arena, &s);
    var item = paired.interactions.find("input-covered-click").?.*;
    item.agent = &.{.{ .id = "go", .action = .click }};
    const outcome = try paired.interact.collectAs(arena, testing.io, &s, &item, .agent);
    try testing.expect(std.mem.startsWith(u8, outcome.samples.get(.events).?.evidence.failed, "Agent.act: Refused"));
}

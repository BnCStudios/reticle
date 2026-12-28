//! A session on a loopback server, driven with the events that window messages
//! become. It needs no desktop.
const std = @import("std");
const session_mod = @import("session");
const server_mod = @import("server.zig");
const keys = session_mod.keys;

const testing = std.testing;
const Session = session_mod.Session;
const Stamp = session_mod.gate.Stamp;

const patience_ms = 30_000;

pub const Fixture = struct {
    server: *server_mod.Server,
    session: Session,

    pub fn open(path: []const u8) !Fixture {
        return serve(&server_mod.pages, path);
    }

    pub fn serve(files: []const server_mod.File, path: []const u8) !Fixture {
        const server = try testing.allocator.create(server_mod.Server);
        errdefer testing.allocator.destroy(server);
        try server.start(testing.io, files);
        errdefer server.stop();
        var buffer: [64]u8 = undefined;
        const url = try std.fmt.bufPrint(&buffer, "http://127.0.0.1:{d}{s}", .{ server.port, path });
        return .{ .server = server, .session = try .init(testing.allocator, testing.io, url, 480, 360, .{}) };
    }

    pub fn close(self: *Fixture) void {
        self.session.deinit();
        self.server.stop();
        testing.allocator.destroy(self.server);
    }

    /// Applies an event made on the page as it is now, as if it was on screen.
    pub fn now(self: *Fixture, event: keys.Event) !void {
        try self.expect(null, try self.session.stamp(), event);
    }

    pub fn expect(self: *Fixture, refusal: ?[]const u8, seen: ?Stamp, event: keys.Event) !void {
        const got = self.session.window(seen, event) catch |err| @errorName(err);
        if (refusal) |wanted| try testing.expectEqualStrings(wanted, got orelse "applied") else try testing.expectEqualStrings("applied", got orelse "applied");
    }

    /// Paints the page. No page may make this fail.
    pub fn render(self: *Fixture) ![]session_mod.gate.Pixel {
        return self.session.render() catch |err| {
            try testing.expectEqualStrings("a frame", @errorName(err));
            unreachable;
        };
    }

    pub fn press(self: *Fixture, id: []const u8) !keys.Press {
        const box = (try self.session.engine.elementRectById(id)).?;
        return .{ .button = .left, .at = .{ .x = @intFromFloat(box.x + box.w / 2), .y = @intFromFloat(box.y + box.h / 2) } };
    }

    pub fn click(self: *Fixture, id: []const u8) !void {
        const press_event = try self.press(id);
        const seen = try self.session.stamp();
        try self.expect(null, seen, .{ .pointer_down = press_event });
        try self.expect(null, seen, .{ .pointer_up = press_event });
    }

    /// Waits until no other document is on its way.
    pub fn arrive(self: *Fixture) !void {
        const began = std.Io.Timestamp.now(testing.io, .awake);
        while (self.session.isLeaving()) {
            if (began.untilNow(testing.io, .awake).toMilliseconds() > patience_ms) return error.Timeout;
            try std.Io.sleep(testing.io, .fromMilliseconds(1), .awake);
            try self.session.tick();
        }
    }

    /// Clicks on what leads to another document.
    pub fn follow(self: *Fixture, id: []const u8) !void {
        try self.click(id);
        try self.arrive();
    }

    /// Lets the page do what is due after this time. Until then it does nothing by itself.
    pub fn pass(self: *Fixture, ms: i64) !void {
        try std.Io.sleep(testing.io, .fromMilliseconds(ms), .awake);
        try self.session.tick();
    }

    pub fn tap(self: *Fixture, vk: u8, character: []const u8, modifiers: keys.Modifiers) !void {
        const key: keys.Key = .{ .vk = vk, .modifiers = modifiers, .character = keys.Character.from(character) orelse .{} };
        const seen = try self.session.stamp();
        try self.expect(null, seen, .{ .key_down = key });
        if (character.len > 0) try self.expect(null, seen, .{ .text = key.character });
        try self.expect(null, seen, .{ .key_up = key });
    }

    pub fn agent(self: *Fixture, comptime format: []const u8, args: anytype, shown: bool) !session_mod.AgentResult {
        const line = try std.fmt.allocPrint(testing.allocator, format, args);
        defer testing.allocator.free(line);
        return self.session.agent(line, shown);
    }

    pub const act_format = "{{\"method\":\"act\",\"params\":{{\"documentId\":\"doc-{d}\",\"revision\":{d},\"nodeId\":{d},\"action\":\"click\"}}}}";

    pub fn act(self: *Fixture, plan: Stamp, node: u64) !session_mod.AgentResult {
        return self.agent(act_format, .{ plan.document, plan.revision, node }, true);
    }

    pub fn expectText(self: *Fixture, id: []const u8, wanted: []const u8) !void {
        const doc = self.session.engine.dom();
        const text = try doc.getTextContent(testing.allocator, doc.getElementById(id).?);
        defer testing.allocator.free(text);
        try testing.expectEqualStrings(wanted, text);
    }

    /// The console since the last call, one message per line.
    pub fn expectConsole(self: *Fixture, wanted: []const u8) !void {
        const ring = self.session.engine.consoleRing();
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(testing.allocator);
        for (0..ring.len()) |index| try text.print(testing.allocator, "{s}\n", .{ring.get(index).?.message});
        self.session.engine.clearConsole();
        try testing.expectEqualStrings(wanted, text.items);
    }

    pub fn expectPath(self: *Fixture, wanted: []const u8) !void {
        const url = self.session.engine.currentUrl();
        try testing.expectEqualStrings(wanted, url[std.mem.indexOfScalarPos(u8, url, "http://".len, '/').?..]);
    }

    pub fn focused(self: *Fixture, id: []const u8) !void {
        try testing.expectEqual(self.session.engine.dom().getElementById(id), self.session.engine.dom().activeElement());
    }
};

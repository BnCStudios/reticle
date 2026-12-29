//! Hands the authored documents to Chrome by answering its requests, so the
//! pages have an ordinary URL while nothing touches the network.

const std = @import("std");
const interactions = @import("interactions.zig");
const session = @import("session.zig");

pub const Site = struct {
    arena: std.mem.Allocator,
    documents: []const interactions.Document,

    pub fn listener(self: *Site) session.Listener {
        return .{ .ctx = self, .eventFn = onEvent };
    }

    /// Parameters of `Fetch.enable` that route the pages' requests here.
    pub const enable = .{ .patterns = [_]struct { urlPattern: []const u8 }{.{ .urlPattern = interactions.origin ++ "/*" }} };

    fn onEvent(ctx: *anyopaque, s: *session.Session, method: []const u8, params: std.json.Value) anyerror!void {
        if (!std.mem.eql(u8, method, "Fetch.requestPaused")) return;
        const self: *Site = @ptrCast(@alignCast(ctx));
        const request_id = session.stringAt(params, &.{"requestId"}) orelse return error.MalformedMessage;
        const url = session.stringAt(params, &.{ "request", "url" }) orelse return error.MalformedMessage;
        const html: ?[]const u8 = for (self.documents) |d| {
            if (std.mem.eql(u8, d.url, url)) break d.html;
        } else null;
        const text = html orelse "";
        const encoder = std.base64.standard.Encoder;
        const body = try self.arena.alloc(u8, encoder.calcSize(text.len));
        const Header = struct { name: []const u8, value: []const u8 };
        // Nobody waits for this reply. A refused one leaves the page unloaded,
        // which the wait for the page reports.
        _ = try s.send("Fetch.fulfillRequest", .{
            .requestId = request_id,
            .responseCode = @as(u16, if (html == null) 404 else 200),
            .responseHeaders = [_]Header{
                .{ .name = "Content-Type", .value = "text/html; charset=utf-8" },
                .{ .name = "Cache-Control", .value = "no-store" },
            },
            .body = encoder.encode(body, text),
        });
    }
};

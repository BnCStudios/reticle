//! One protocol client used for both browsers. Replies are matched by request
//! ID, so either side may interleave events or answer out of order.

const std = @import("std");
const frame = @import("frame.zig");

/// Byte transport. `recv` returns 0 once the peer has closed its end.
pub const Link = struct {
    ctx: *anyopaque,
    sendFn: *const fn (ctx: *anyopaque, bytes: []const u8) anyerror!void,
    recvFn: *const fn (ctx: *anyopaque, buf: []u8) anyerror!usize,
};

pub const method_not_found: i64 = -32601;

pub const Failure = struct {
    code: i64,
    message: []const u8,
};

pub const Reply = union(enum) {
    result: std.json.Value,
    failure: Failure,
};

/// Receives protocol events while a reply is awaited. It may send requests.
pub const Listener = struct {
    ctx: *anyopaque,
    eventFn: *const fn (ctx: *anyopaque, session: *Session, method: []const u8, params: std.json.Value) anyerror!void,
};

/// Serializes as `{}`; an anonymous `.{}` would serialize as an array.
pub const NoParams = struct {};

pub const Session = struct {
    /// Must be an arena: parsed replies stay alive until it is reset.
    arena: std.mem.Allocator,
    link: Link,
    splitter: frame.Splitter,
    next_id: i64 = 1,
    session_id: ?[]const u8 = null,
    listener: ?Listener = null,
    waiting: std.AutoHashMapUnmanaged(i64, void) = .empty,
    arrived: std.AutoHashMapUnmanaged(i64, Reply) = .empty,

    pub fn init(arena: std.mem.Allocator, link: Link) Session {
        return .{ .arena = arena, .link = link, .splitter = .{ .gpa = arena } };
    }

    /// Continues in another arena, so that the replies read so far can be freed.
    /// Replies that nobody waited for are dropped.
    pub fn moveTo(self: *Session, arena: std.mem.Allocator) !void {
        var next: Session = .init(arena, self.link);
        next.next_id = self.next_id;
        next.listener = self.listener;
        if (self.session_id) |id| next.session_id = try arena.dupe(u8, id);
        try next.splitter.push(self.splitter.buf.items[self.splitter.start..]);
        var ids = self.waiting.keyIterator();
        while (ids.next()) |id| try next.waiting.put(arena, id.*, {});
        self.* = next;
    }

    pub fn send(self: *Session, method: []const u8, params: anytype) !i64 {
        const id = self.next_id;
        self.next_id += 1;
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try std.json.Stringify.value(.{
            .id = id,
            .method = method,
            .params = params,
            .sessionId = self.session_id,
        }, .{ .emit_null_optional_fields = false }, &out.writer);
        try out.writer.writeByte(frame.terminator);
        try self.waiting.put(self.arena, id, {});
        try self.link.sendFn(self.link.ctx, out.written());
        return id;
    }

    pub fn wait(self: *Session, id: i64) !Reply {
        while (true) {
            if (self.arrived.fetchRemove(id)) |kv| return kv.value;
            if (!self.waiting.contains(id)) return error.UnknownRequest;
            while (try self.splitter.next()) |message| try self.accept(message);
            if (self.arrived.contains(id)) continue;

            var buf: [64 * 1024]u8 = undefined;
            const n = try self.link.recvFn(self.link.ctx, &buf);
            if (n == 0) return error.PeerClosed;
            try self.splitter.push(buf[0..n]);
        }
    }

    pub fn call(self: *Session, method: []const u8, params: anytype) !Reply {
        return self.wait(try self.send(method, params));
    }

    fn accept(self: *Session, message: []const u8) anyerror!void {
        const value = std.json.parseFromSliceLeaky(std.json.Value, self.arena, message, .{
            .allocate = .alloc_always,
        }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.MalformedMessage,
        };
        if (value != .object) return error.MalformedMessage;
        const id_value = value.object.get("id") orelse {
            // Events carry a method and no ID.
            const method = value.object.get("method") orelse return error.MalformedMessage;
            if (method != .string) return error.MalformedMessage;
            const listener = self.listener orelse return;
            return listener.eventFn(listener.ctx, self, method.string, value.object.get("params") orelse .null);
        };
        if (id_value != .integer) return error.MalformedMessage;
        const id = id_value.integer;
        if (!self.waiting.remove(id)) return error.UnexpectedReply;

        const reply: Reply = if (value.object.get("error")) |e| .{ .failure = .{
            .code = if (field(e, "code")) |c| (if (c == .integer) c.integer else 0) else 0,
            .message = if (field(e, "message")) |m| (if (m == .string) m.string else "") else "",
        } } else .{ .result = value.object.get("result") orelse return error.MalformedMessage };
        try self.arrived.put(self.arena, id, reply);
    }
};

/// Member lookup that tolerates non-object values.
pub fn field(value: std.json.Value, name: []const u8) ?std.json.Value {
    return if (value == .object) value.object.get(name) else null;
}

/// Follows a chain of member names and returns the string at the end.
pub fn stringAt(value: std.json.Value, path: []const []const u8) ?[]const u8 {
    var cur = value;
    for (path) |name| cur = field(cur, name) orelse return null;
    return if (cur == .string) cur.string else null;
}

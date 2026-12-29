//! A client of the DevTools protocol, as the threads of the browser see it: a queue of messages for it.

const std = @import("std");
const Close = @import("websocket.zig").Close;

const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const Limits = struct {
    /// Of one message, in both directions of the engine as well.
    max_message_bytes: usize = 16 << 20,
    /// Sent by the client and not yet dealt with. After that nothing more is read from it.
    max_waiting_bytes: usize = 64 << 20,
    /// For a client that does not read. After that its connection ends.
    max_queued_bytes: usize = 256 << 20,
};

/// What a message takes at least, however short it is: its places in lists and its memory.
const fixed_cost = 256;

/// Of the WebSocket connection. The queue owns the bytes.
pub const Frame = struct {
    kind: enum { text, pong },
    bytes: []u8,
};

pub const Client = struct {
    gpa: Allocator,
    io: Io,
    limits: Limits,
    /// The connection, the browser and each session of a page have one.
    references: std.atomic.Value(usize) = .init(1),
    lock: Io.Mutex = .init,
    /// Signalled when `queue` or `is_closed` changes.
    change: Io.Condition = .init,
    /// Signalled when `waiting_bytes` or `is_closed` changes.
    room: Io.Condition = .init,
    queue: std.ArrayList(Frame) = .empty,
    queued_bytes: usize = 0,
    waiting_bytes: usize = 0,
    is_closed: bool = false,
    /// What the connection says at the end.
    why: Close = .normal,
    /// While there is one.
    connection: ?Io.net.Stream = null,

    pub fn create(gpa: Allocator, io: Io, limits: Limits) !*Client {
        const self = try gpa.create(Client);
        self.* = .{ .gpa = gpa, .io = io, .limits = limits };
        return self;
    }

    pub fn retain(self: *Client) *Client {
        _ = self.references.fetchAdd(1, .monotonic);
        return self;
    }

    pub fn release(self: *Client) void {
        if (self.references.fetchSub(1, .acq_rel) != 1) return;
        self.drop();
        self.queue.deinit(self.gpa);
        self.gpa.destroy(self);
    }

    fn drop(self: *Client) void {
        for (self.queue.items) |frame| self.gpa.free(frame.bytes);
        self.queue.clearRetainingCapacity();
        self.queued_bytes = 0;
    }

    /// Takes over the text. A client that has gone gets nothing, and one that is too slow goes.
    pub fn send(self: *Client, text: []u8) void {
        self.sendFrame(.{ .kind = .text, .bytes = text });
    }

    pub fn sendFrame(self: *Client, frame: Frame) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        if (self.is_closed) return self.gpa.free(frame.bytes);
        const cost = frame.bytes.len +| fixed_cost;
        const is_full = self.queue.items.len > 0 and self.queued_bytes +| cost > self.limits.max_queued_bytes;
        if (!is_full) if (self.queue.append(self.gpa, frame)) {
            self.queued_bytes += cost;
            return self.change.signal(self.io);
        } else |_| {};
        self.gpa.free(frame.bytes);
        self.closeLocked();
        // The thread that writes may be waiting for the client.
        if (self.connection) |stream| stream.shutdown(self.io, .both) catch {};
    }

    /// For a text that is only just being made. Without it the client would wait for ever.
    pub fn sendMade(self: *Client, made: error{OutOfMemory}![]u8) void {
        if (made) |text| self.send(text) else |_| self.close();
    }

    /// Lets the queue go out, says why, and then ends the connection.
    pub fn sendClose(self: *Client, why: Close) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.why = why;
        self.closeLocked();
    }

    /// Lets the queue go out and then ends the connection.
    pub fn close(self: *Client) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.closeLocked();
    }

    fn closeLocked(self: *Client) void {
        self.is_closed = true;
        self.change.signal(self.io);
        self.room.signal(self.io);
    }

    /// Waits until there is something to write and puts it into `out`. False when nothing more comes.
    pub fn take(self: *Client, out: *std.ArrayList(Frame)) Io.Cancelable!bool {
        std.debug.assert(out.items.len == 0);
        try self.lock.lock(self.io);
        defer self.lock.unlock(self.io);
        while (self.queue.items.len == 0) {
            if (self.is_closed) return false;
            try self.change.wait(self.io, &self.lock);
        }
        std.mem.swap(std.ArrayList(Frame), &self.queue, out);
        self.queued_bytes = 0;
        return true;
    }

    /// Before a message goes to the browser. Waits while too many are on their way. False after `close`.
    pub fn admit(self: *Client, bytes: usize) Io.Cancelable!bool {
        const cost = bytes +| fixed_cost;
        try self.lock.lock(self.io);
        defer self.lock.unlock(self.io);
        while (!self.is_closed and self.waiting_bytes > 0 and self.waiting_bytes +| cost > self.limits.max_waiting_bytes) {
            try self.room.wait(self.io, &self.lock);
        }
        self.waiting_bytes += cost;
        return !self.is_closed;
    }

    /// The connection sets it, and takes it away before it ends.
    pub fn setConnection(self: *Client, stream: ?Io.net.Stream) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.connection = stream;
    }

    /// After the browser has dealt with a message.
    pub fn done(self: *Client, bytes: usize) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.waiting_bytes -= bytes +| fixed_cost;
        self.room.signal(self.io);
    }
};

test "a client that does not read goes" {
    const gpa = std.testing.allocator;
    const client: *Client = try .create(gpa, std.testing.io, .{ .max_queued_bytes = 10 });
    defer client.release();
    // The first one may be larger than everything.
    client.send(try gpa.dupe(u8, "0123456789ab"));
    try std.testing.expect(!client.is_closed);
    client.send(try gpa.dupe(u8, "c"));
    try std.testing.expect(client.is_closed);
    client.send(try gpa.dupe(u8, "d"));
    var out: std.ArrayList(Frame) = .empty;
    defer out.deinit(gpa);
    try std.testing.expect(try client.take(&out));
    try std.testing.expectEqual(1, out.items.len);
    gpa.free(out.pop().?.bytes);
    try std.testing.expect(!try client.take(&out));
}

test "messages without a byte fill the queues too" {
    const gpa = std.testing.allocator;
    const client: *Client = try .create(gpa, std.testing.io, .{ .max_queued_bytes = 10 * fixed_cost, .max_waiting_bytes = 10 * fixed_cost });
    defer client.release();
    for (0..10) |_| try std.testing.expect(try client.admit(0));
    var next = try std.testing.io.concurrent(Client.admit, .{ client, 0 });
    try std.testing.expectEqual(10 * fixed_cost, client.waiting_bytes);
    client.done(0);
    try std.testing.expect(try next.await(std.testing.io));
    try std.testing.expectEqual(10 * fixed_cost, client.waiting_bytes);
    for (0..10) |_| client.sendFrame(.{ .kind = .pong, .bytes = try gpa.alloc(u8, 0) });
    try std.testing.expect(!client.is_closed);
    client.sendFrame(.{ .kind = .pong, .bytes = try gpa.alloc(u8, 0) });
    try std.testing.expect(client.is_closed);
}

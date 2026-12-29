//! How many requests one server gets at a time, of all pages together. They take turns in their order.

const std = @import("std");
const Io = std.Io;

pub const Gate = struct {
    lock: Io.Mutex = .init,
    change: Io.Condition = .init,
    /// The requests that run and those that wait, in their order.
    places: std.DoublyLinkedList = .{},

    /// It must not move between `enter` and `leave`.
    pub const Place = struct {
        node: std.DoublyLinkedList.Node = .{},
        /// Such as `https://example.org`.
        server: []const u8,
    };

    /// Waits until fewer than `limit` requests for the same server are in front. After an error there is nothing to leave.
    pub fn enter(self: *Gate, io: Io, place: *Place, limit: usize) Io.Cancelable!void {
        std.debug.assert(limit > 0);
        try self.lock.lock(io);
        defer self.lock.unlock(io);
        self.places.append(&place.node);
        errdefer {
            self.places.remove(&place.node);
            self.change.broadcast(io);
        }
        while (inFront(place) >= limit) try self.change.wait(io, &self.lock);
    }

    pub fn leave(self: *Gate, io: Io, place: *Place) void {
        self.lock.lockUncancelable(io);
        defer self.lock.unlock(io);
        self.places.remove(&place.node);
        self.change.broadcast(io);
    }

    fn inFront(place: *const Place) usize {
        var count: usize = 0;
        var node = place.node.prev;
        while (node) |found| : (node = found.prev) {
            const other: *const Place = @fieldParentPtr("node", found);
            count += @intFromBool(std.mem.eql(u8, other.server, place.server));
        }
        return count;
    }
};

test "a server gets so many requests at a time, whatever the others do" {
    const io = std.testing.io;
    var gate: Gate = .{};
    var places: [3]Gate.Place = .{ .{ .server = "http://a" }, .{ .server = "http://b" }, .{ .server = "http://a" } };
    try gate.enter(io, &places[0], 1);
    try gate.enter(io, &places[1], 1);
    var third = try io.concurrent(Gate.enter, .{ &gate, io, &places[2], 1 });
    try std.testing.expectError(error.Canceled, third.cancel(io));
    third = try io.concurrent(Gate.enter, .{ &gate, io, &places[2], 1 });
    gate.leave(io, &places[0]);
    try third.await(io);
    gate.leave(io, &places[1]);
    gate.leave(io, &places[2]);
    try std.testing.expectEqual(null, gate.places.first);
}

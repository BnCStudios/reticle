//! What other threads have for one thread, in order.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;

pub fn Inbox(comptime Item: type) type {
    return struct {
        const Self = @This();

        items: std.ArrayList(Item) = .empty,
        is_woken: bool = false,
        is_closed: bool = false,
        lock: Io.Mutex = .init,
        change: Io.Condition = .init,

        /// What is still in it belongs to the caller of `close`.
        pub fn deinit(self: *Self, gpa: Allocator) void {
            std.debug.assert(self.items.items.len == 0);
            self.items.deinit(gpa);
            self.* = undefined;
        }

        /// After an error the item still belongs to the caller.
        pub fn put(self: *Self, gpa: Allocator, io: Io, item: Item) error{ OutOfMemory, Closed }!void {
            self.lock.lockUncancelable(io);
            defer self.lock.unlock(io);
            if (self.is_closed) return error.Closed;
            try self.items.append(gpa, item);
            self.change.signal(io);
        }

        /// Whether something waits in it that `search` sees.
        pub fn holds(self: *Self, io: Io, search: anytype) bool {
            self.lock.lockUncancelable(io);
            defer self.lock.unlock(io);
            for (self.items.items) |*item| if (search.sees(item)) return true;
            return false;
        }

        /// Ends a wait in `take`, or the next one.
        pub fn wake(self: *Self, io: Io) void {
            self.lock.lockUncancelable(io);
            defer self.lock.unlock(io);
            self.is_woken = true;
            self.change.signal(io);
        }

        /// From now on `put` fails and `take` ends, the one that waits too. A thread that only a
        /// cancelation ends can stay for ever, because any code on it may take the cancelation and say nothing.
        pub fn shut(self: *Self, io: Io) void {
            self.lock.lockUncancelable(io);
            defer self.lock.unlock(io);
            self.is_closed = true;
            self.change.signal(io);
        }

        /// Puts everything there is into `out`, which has to be empty. Waits for something, a `wake` or the
        /// end of `timeout`. After `shut` it is canceled.
        pub fn take(self: *Self, io: Io, out: *std.ArrayList(Item), timeout: Io.Timeout) Io.Cancelable!void {
            std.debug.assert(out.items.len == 0);
            const deadline = timeout.toDeadline(io);
            try self.lock.lock(io);
            defer self.lock.unlock(io);
            while (self.items.items.len == 0 and !self.is_woken and !self.is_closed) {
                self.change.waitTimeout(io, &self.lock, deadline) catch |err| switch (err) {
                    error.Timeout => break,
                    error.Canceled => return error.Canceled,
                };
            }
            if (self.is_closed) return error.Canceled;
            self.is_woken = false;
            std.mem.swap(std.ArrayList(Item), &self.items, out);
        }

        /// From now on `put` fails. `out` gets what nobody took.
        pub fn close(self: *Self, io: Io, out: *std.ArrayList(Item)) void {
            std.debug.assert(out.items.len == 0);
            self.lock.lockUncancelable(io);
            defer self.lock.unlock(io);
            self.is_closed = true;
            std.mem.swap(std.ArrayList(Item), &self.items, out);
        }
    };
}

//! The threads of a context, of which one at a time has the turn: it runs the pages. When a script waits
//! for a client, its thread lets another one have the turn meanwhile, so that the other pages go on.
//!
//! The lock is the turn. Whoever gives it away says before who gets it, so two that wait can be answered in
//! either order.

const std = @import("std");

const Io = std.Io;

pub const Turns = struct {
    lock: Io.Mutex = .init,
    threads: Io.Group = .init,

    /// Of a thread that waits.
    pub const Place = struct {
        is_called: Io.Event = .unset,
    };

    pub fn begin(self: *Turns, io: Io) void {
        self.lock.lockUncancelable(io);
    }

    pub fn end(self: *Turns, io: Io) void {
        self.lock.unlock(io);
    }

    /// Gives the turn away until somebody calls the thread. A cancelation does not end this, because
    /// whoever has the turn then calls the others one by one.
    pub fn wait(self: *Turns, io: Io, place: *Place) void {
        self.lock.unlock(io);
        place.is_called.waitUncancelable(io);
        self.lock.lockUncancelable(io);
    }

    /// The caller has the turn, and nothing more to do with it.
    pub fn call(io: Io, place: *Place) void {
        place.is_called.set(io);
    }
};

test "one thread at a time has the turn, whoever is called first" {
    const io = std.testing.io;
    const Shared = struct {
        turns: Turns = .{},
        is_taken: bool = false,
        waiting: [8]?*Turns.Place = @splat(null),
        sum: usize = 0,
        clashes: usize = 0,

        fn work(self: *@This()) void {
            if (self.is_taken) self.clashes += 1;
            self.is_taken = true;
            for (0..20) |_| {
                const before = self.sum;
                std.Thread.yield() catch {};
                self.sum = before + 1;
            }
            self.is_taken = false;
        }

        fn run(self: *@This(), number: usize) void {
            self.turns.begin(io);
            defer self.turns.end(io);
            self.work();
            var place: Turns.Place = .{};
            self.waiting[number] = &place;
            self.turns.wait(io, &place);
            self.work();
        }
    };
    for (0..200) |round| {
        var shared: Shared = .{};
        for (0..shared.waiting.len) |i| try shared.turns.threads.concurrent(io, Shared.run, .{ &shared, i });
        var called: usize = 0;
        var place_number = round;
        while (called < shared.waiting.len) : (place_number += 3) {
            shared.turns.begin(io);
            shared.work();
            const i = place_number % shared.waiting.len;
            // Sometimes two are called at once.
            for ([_]usize{ i, (i + 1) % shared.waiting.len }) |k| if (shared.waiting[k]) |place| {
                shared.waiting[k] = null;
                Turns.call(io, place);
                called += 1;
            };
            shared.turns.end(io);
            // The lock is not fair.
            try Io.sleep(io, .fromMicroseconds(20), .awake);
        }
        try shared.turns.threads.await(io);
        try std.testing.expectEqual(0, shared.clashes);
        try std.testing.expect(shared.sum >= 20 * 2 * shared.waiting.len);
        try std.testing.expectEqual(0, shared.sum % 20);
    }
}

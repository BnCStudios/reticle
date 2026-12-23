//! Window input that waits for the session while a page loads. Bounded, and it
//! never blocks: what finds no room is dropped and counted. Not thread-safe.
//! Host-neutral.
const std = @import("std");
const gate = @import("gate.zig");
const keys = @import("keys.zig");

pub const Input = struct { seen: ?gate.Stamp, event: keys.Event, injected: bool };

/// Input that found no room. The last thing that happened to each key counts.
pub const Lost = struct {
    count: u32 = 0,
    keys: [256]enum { none, down, up } = @splat(.none),
    buttons: std.EnumSet(keys.Button) = .empty,

    fn add(self: *Lost, event: keys.Event) void {
        self.count += 1;
        switch (event) {
            .key_down => |key| self.keys[key.vk] = .down,
            .key_up => |key| self.keys[key.vk] = .up,
            .pointer_down, .pointer_up => |press| self.buttons.insert(press.button),
            .move, .wheel, .text => {},
        }
    }
};

pub const Next = union(enum) { input: Input, lost: Lost };

pub const Inbox = struct {
    pub const capacity = 256;

    items: [capacity]Input = undefined,
    first: usize = 0,
    count: usize = 0,
    /// Only the latest pointer move matters, so moves never fill the queue.
    move: ?Input = null,
    lost: Lost = .{},

    pub fn put(self: *Inbox, input: Input) void {
        switch (input.event) {
            .move => {
                self.move = input;
                return;
            },
            // Every press and release carries its own position.
            .pointer_down, .pointer_up => self.move = null,
            .wheel, .key_down, .key_up, .text => if (self.takeMove()) |move| self.push(move),
        }
        self.push(input);
    }

    /// Once something was dropped, everything after it is too, until the
    /// session knows. So it never sees a release without its press being lost.
    fn push(self: *Inbox, input: Input) void {
        if (self.lost.count > 0 or self.count == capacity) return self.lost.add(input.event);
        self.items[(self.first + self.count) % capacity] = input;
        self.count += 1;
    }

    /// The oldest input that is not a waiting pointer move.
    pub fn next(self: *Inbox) ?Next {
        if (self.count > 0) {
            defer {
                self.first = (self.first + 1) % capacity;
                self.count -= 1;
            }
            return .{ .input = self.items[self.first] };
        }
        if (self.lost.count == 0) return null;
        defer self.lost = .{};
        return .{ .lost = self.lost };
    }

    pub fn takeMove(self: *Inbox) ?Input {
        defer self.move = null;
        return self.move;
    }
};

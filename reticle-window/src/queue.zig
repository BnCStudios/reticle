//! What a person does in the window until the browser takes it. Nothing that they type or click is ever
//! dropped for want of a frame or a page, and there is room for more than anybody does while one is stuck.
//! Host-neutral.
const std = @import("std");
const keys = @import("keys.zig");

/// Not thread-safe; `Intake` is.
pub const Queue = struct {
    /// So many events wait, in about 3 MB.
    pub const capacity = 1 << 16;
    /// Then there is still room for what ends a page that is stuck,
    const urgent_room = 256;
    /// and for the release of every key and button that is down, so that none stays down for the page.
    const release_room = 256 + std.enums.values(keys.Button).len;
    pub const max = capacity + urgent_room + release_room;

    gpa: std.mem.Allocator,
    events: std.ArrayList(keys.Event) = .empty,
    /// What was taken in going down and has not come up since.
    held_keys: [256]bool = @splat(false),
    held_buttons: std.EnumSet(keys.Button) = .empty,

    pub fn init(gpa: std.mem.Allocator) Queue {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Queue) void {
        self.events.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn put(self: *Queue, event: keys.Event) error{Full}!void {
        return self.putUpTo(event, capacity);
    }

    /// For the keys that end a script or close something.
    pub fn putUrgent(self: *Queue, event: keys.Event) error{Full}!void {
        return self.putUpTo(event, capacity + urgent_room);
    }

    /// Moves in a row are one move, and turns of the wheel in a row are one turn as far as all of them. So
    /// a pointer that goes on while a script runs does not leave the browser behind.
    fn putUpTo(self: *Queue, event: keys.Event, room: usize) error{Full}!void {
        if (self.events.items.len > 0) {
            const last = &self.events.items[self.events.items.len - 1];
            if (event == .move and last.* == .move) {
                last.* = event;
                return;
            }
            if (event == .wheel and last.* == .wheel) if (together(last.wheel, event.wheel)) |both| {
                last.* = .{ .wheel = both };
                return;
            };
        }
        const is_owed = switch (event) {
            .key_up => |key| self.held_keys[key.vk],
            .pointer_up => |press| self.held_buttons.contains(press.button),
            else => false,
        };
        if (self.events.items.len >= if (is_owed) max else room) return error.Full;
        self.events.append(self.gpa, event) catch return error.Full;
        switch (event) {
            .key_down, .key_up => |key| self.held_keys[key.vk] = event == .key_down,
            .pointer_down, .pointer_up => |press| self.held_buttons.setPresent(press.button, event == .pointer_down),
            else => {},
        }
    }

    /// Everything so far, in order. The caller frees it with `gpa`.
    pub fn take(self: *Queue) std.ArrayList(keys.Event) {
        defer self.events = .empty;
        return self.events;
    }
};

/// The queue between the thread of the window and the one of the browser.
pub const Intake = struct {
    io: std.Io,
    queue: Queue,
    lock: std.Io.Mutex = .init,
    has_room: std.Io.Condition = .init,
    /// Nobody has taken anything since the window last waited for room.
    is_stuck: bool = false,
    /// Keys and clicks that found no room.
    refused: u32 = 0,
    /// How long the window waits for room. Meanwhile the system keeps what comes next.
    patience_ms: i64 = 100,

    pub const Taken = struct { events: std.ArrayList(keys.Event), refused: u32 };

    pub fn init(gpa: std.mem.Allocator, io: std.Io) Intake {
        return .{ .io = io, .queue = .init(gpa) };
    }

    pub fn deinit(self: *Intake) void {
        self.queue.deinit();
        self.* = undefined;
    }

    /// Waits for room only once until something is taken, and never with what is urgent. So the window
    /// still paints and can be closed, however long the browser is stuck.
    pub fn give(self: *Intake, event: keys.Event, is_urgent: bool) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        if (is_urgent) {
            if (self.queue.putUrgent(event)) return else |_| {}
        } else if (self.queue.put(event)) return else |_| {}
        // The next move or turn does as well, and the press of any other release was not taken in either.
        if (event != .key_down and event != .text and event != .pointer_down) return;
        if (!is_urgent and !self.is_stuck) {
            self.is_stuck = true;
            const until = (std.Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(self.patience_ms), .clock = .awake } }).toDeadline(self.io);
            // It can also wake up for nothing.
            while (self.is_stuck) self.has_room.waitTimeout(self.io, &self.lock, until) catch break;
            if (self.queue.put(event)) return else |_| {}
        }
        // The text belongs to a key that is counted.
        if (event != .text) self.refused +|= 1;
    }

    /// The caller frees the events with the allocator of the queue.
    pub fn take(self: *Intake) Taken {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        defer self.refused = 0;
        self.is_stuck = false;
        self.has_room.signal(self.io);
        return .{ .events = self.queue.take(), .refused = self.refused };
    }
};

fn together(a: keys.Turn, b: keys.Turn) ?keys.Turn {
    if ((a.exact == null) != (b.exact == null) or !std.meta.eql(a.modifiers, b.modifiers)) return null;
    var both = b;
    both.notches += a.notches;
    both.across += a.across;
    if (both.exact) |*exact| for (exact, a.exact.?) |*to, more| {
        to.* += more;
    };
    return both;
}

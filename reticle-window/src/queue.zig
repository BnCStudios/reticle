//! What a person does in the window until the browser takes it. Nothing that they type or click is ever
//! dropped for want of a frame, a page or room. Not thread-safe. Host-neutral.
const std = @import("std");
const keys = @import("keys.zig");

pub const Queue = struct {
    gpa: std.mem.Allocator,
    events: std.ArrayList(keys.Event) = .empty,

    pub fn init(gpa: std.mem.Allocator) Queue {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Queue) void {
        self.events.deinit(self.gpa);
        self.* = undefined;
    }

    /// Moves in a row are one move, and turns of the wheel in a row are one turn as far as all of them. So
    /// a pointer that goes on while a script runs does not leave the browser behind.
    pub fn put(self: *Queue, event: keys.Event) std.mem.Allocator.Error!void {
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
        try self.events.append(self.gpa, event);
    }

    /// Everything so far, in order. The caller frees it with `gpa`.
    pub fn take(self: *Queue) std.ArrayList(keys.Event) {
        defer self.events = .empty;
        return self.events;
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

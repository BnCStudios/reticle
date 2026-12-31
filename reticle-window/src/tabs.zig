//! Which tabs there are, in which order, which one is shown, and which were closed. It knows nothing of
//! what is in them. Pure.
const std = @import("std");

pub const max_closed = 25;

/// `Item` is what a tab is, `Saved` what is kept of a closed one, with a `deinit(allocator)`.
pub fn Tabs(comptime Item: type, comptime Saved: type) type {
    return struct {
        const Self = @This();

        gpa: std.mem.Allocator,
        items: std.ArrayList(*Item) = .empty,
        /// Means nothing while there is no tab.
        shown: usize = 0,
        /// The last one is the first to come back.
        closed: std.ArrayList(Closed) = .empty,

        pub const Closed = struct { index: usize, saved: Saved };

        pub fn init(gpa: std.mem.Allocator) Self {
            return .{ .gpa = gpa };
        }

        /// The items are the caller's.
        pub fn deinit(self: *Self) void {
            self.items.deinit(self.gpa);
            for (self.closed.items) |*one| one.saved.deinit(self.gpa);
            self.closed.deinit(self.gpa);
            self.* = undefined;
        }

        pub fn current(self: *const Self) ?*Item {
            return if (self.items.items.len == 0) null else self.items.items[self.shown];
        }

        pub fn indexOf(self: *const Self, item: *const Item) ?usize {
            return for (self.items.items, 0..) |other, i| {
                if (other == item) break i;
            } else null;
        }

        /// Shows the new one only if asked, or if it is the only one.
        pub fn insert(self: *Self, index: usize, item: *Item, is_shown: bool) !void {
            const at = @min(index, self.items.items.len);
            try self.items.insert(self.gpa, at, item);
            if (is_shown or self.items.items.len == 1) self.shown = at else if (at <= self.shown) self.shown += 1;
        }

        /// Takes a tab out and keeps `saved`, if there is any, so that it can come back. In place of the
        /// one on display the next one is shown, or the one before it at the end.
        pub fn remove(self: *Self, index: usize, saved: ?Saved) *Item {
            const item = self.items.orderedRemove(index);
            if (index < self.shown or self.shown == self.items.items.len) self.shown -|= 1;
            if (saved) |kept| self.keep(.{ .index = index, .saved = kept });
            return item;
        }

        fn keep(self: *Self, one: Closed) void {
            if (self.closed.items.len == max_closed) {
                var oldest = self.closed.orderedRemove(0);
                oldest.saved.deinit(self.gpa);
            }
            self.closed.append(self.gpa, one) catch {
                var lost = one.saved;
                lost.deinit(self.gpa);
            };
        }

        /// The tab that was closed last, which is the caller's then.
        pub fn takeClosed(self: *Self) ?Closed {
            return self.closed.pop();
        }

        /// False when that one is on display already, or is none.
        pub fn show(self: *Self, index: usize) bool {
            if (index >= self.items.items.len or index == self.shown) return false;
            self.shown = index;
            return true;
        }

        /// Goes on to the next tab or back to the one before, around the ends.
        pub fn step(self: *Self, is_forward: bool) bool {
            const count = self.items.items.len;
            if (count < 2) return false;
            return self.show((self.shown + if (is_forward) 1 else count - 1) % count);
        }
    };
}

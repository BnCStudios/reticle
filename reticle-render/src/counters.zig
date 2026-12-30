//! The counters and the depth of quotes while the boxes of a page are made, in the order of the
//! document (CSS Lists 3, 4).

const std = @import("std");
const css_mod = @import("css");

const Allocator = std.mem.Allocator;
const Change = css_mod.generated_content.Change;

/// How much generated content may still cost a page, in bytes. Once something does not fit there is
/// no room for anything after it either, so that a page cannot make the same work again and again.
pub const Room = struct {
    left: usize = 4 << 20,

    pub fn take(self: *Room, cost: usize) bool {
        if (cost >= self.left) {
            self.left = 0;
            return false;
        }
        self.left -= cost;
        return true;
    }
};

/// What looking up a counter costs, which only a very long name changes.
fn costOf(name: []const u8) usize {
    return 1 + name.len / 16;
}

/// What an element does to counters.
pub const Changes = struct {
    reset: []const Change = &.{},
    set: []const Change = &.{},
    increment: []const Change = &.{},
    cost: usize = 0,

    pub fn of(a: Allocator, style: *const css_mod.ComputedStyle, room: *Room) Allocator.Error!Changes {
        var out: Changes = .{};
        inline for (.{ "reset", "set", "increment" }, .{ 0, 0, 1 }) |field, by| {
            if (style.get("counter-" ++ field)) |text| if (room.take(text.len)) {
                const changes = try css_mod.generated_content.changesOf(a, text, by);
                for (changes) |change| out.cost += costOf(change.name);
                @field(out, field) = changes;
            };
        }
        return out;
    }
};

pub const Counters = struct {
    arena: Allocator,
    /// By name, the outermost first.
    by_name: std.StringHashMapUnmanaged(std.ArrayList(Counter)) = .empty,
    /// The counters that there are, in the order in which they were made.
    made: std.ArrayList(struct { name: []const u8, depth: usize }) = .empty,
    quotes: usize = 0,
    room: Room = .{},
    /// How much the changes that still count may cost.
    changes_left: usize = 1 << 20,

    /// `depth` is that of the element that made it. Its siblings after it see the counter too.
    const Counter = struct { value: i32, depth: usize };

    /// How many of the counters of one name `counters()` shows.
    const max_shown = 256;

    pub fn apply(self: *Counters, changes: *const Changes, depth: usize) Allocator.Error!void {
        if (changes.cost > self.changes_left) return;
        self.changes_left -= changes.cost;
        for (changes.reset) |change| {
            const list = try self.listOf(change.name);
            if (list.getLastOrNull()) |last| if (last.depth == depth) {
                list.items[list.items.len - 1].value = change.by;
                continue;
            };
            try self.make(list, change, depth);
        }
        for (changes.increment) |change| if (try self.innermost(change.name, depth)) |counter| {
            counter.value +|= change.by;
        };
        for (changes.set) |change| if (try self.innermost(change.name, depth)) |counter| {
            counter.value = change.by;
        };
    }

    fn listOf(self: *Counters, name: []const u8) Allocator.Error!*std.ArrayList(Counter) {
        return (try self.by_name.getOrPutValue(self.arena, name, .empty)).value_ptr;
    }

    fn make(self: *Counters, list: *std.ArrayList(Counter), change: Change, depth: usize) Allocator.Error!void {
        try self.made.append(self.arena, .{ .name = change.name, .depth = depth });
        try list.append(self.arena, .{ .value = change.by, .depth = depth });
    }

    fn innermost(self: *Counters, name: []const u8, depth: usize) Allocator.Error!?*Counter {
        const list = try self.listOf(name);
        if (list.items.len == 0) try self.make(list, .{ .name = name, .by = 0 }, depth);
        return &list.items[list.items.len - 1];
    }

    /// Drops the counters that elements deeper than `depth` made, once all of these are done.
    pub fn leave(self: *Counters, depth: usize) void {
        while (self.made.getLastOrNull()) |last| {
            if (last.depth <= depth) return;
            _ = self.by_name.getPtr(last.name).?.pop();
            _ = self.made.pop();
        }
    }

    /// Adds the innermost counter with this name, or all of them with `separator` in between.
    /// False when there is no room for them.
    pub fn write(self: *Counters, a: Allocator, out: *std.ArrayList(u8), counter: css_mod.generated_content.Counter) Allocator.Error!bool {
        if (!self.room.take(costOf(counter.name))) return false;
        const all: []const Counter = if (self.by_name.getPtr(counter.name)) |list| list.items else &.{};
        const none = [_]Counter{.{ .value = 0, .depth = 0 }};
        const shown = if (all.len == 0) &none else if (counter.separator == null) all[all.len - 1 ..] else all[all.len -| max_shown..];
        for (shown, 0..) |one, i| {
            if (i > 0 and !try self.add(a, out, counter.separator.?)) return false;
            const before = out.items.len;
            try css_mod.counter_text.append(a, out, one.value, counter.style);
            if (!self.room.take(out.items.len - before)) return false;
        }
        return true;
    }

    /// Adds `text`, or says that there is no room for it. Also an empty one costs something.
    pub fn add(self: *Counters, a: Allocator, out: *std.ArrayList(u8), text: []const u8) Allocator.Error!bool {
        if (!self.room.take(text.len + 1)) return false;
        try out.appendSlice(a, text);
        return true;
    }

    /// Adds the mark that a quote needs here, and counts it. False when there is no room for it.
    pub fn quote(self: *Counters, a: Allocator, out: *std.ArrayList(u8), kind: css_mod.generated_content.Quote, marks: []const [2][]const u8) Allocator.Error!bool {
        const opens = kind == .open or kind == .no_open;
        if (!opens) {
            if (self.quotes == 0) return self.room.take(1);
            self.quotes -= 1;
        }
        const shown = marks.len > 0 and (kind == .open or kind == .close);
        const mark = if (shown) marks[@min(self.quotes, marks.len - 1)][@intFromBool(!opens)] else "";
        if (opens) self.quotes += 1;
        return self.add(a, out, mark);
    }
};

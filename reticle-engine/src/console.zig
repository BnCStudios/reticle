const std = @import("std");

pub const ConsoleLevel = enum {
    log,
    info,
    warn,
    err,

    pub fn label(self: ConsoleLevel) []const u8 {
        return switch (self) {
            .log => "LOG",
            .info => "INFO",
            .warn => "WARN",
            .err => "ERROR",
        };
    }
};

pub const ConsoleEntry = struct {
    level: ConsoleLevel,
    message: []u8,
};

/// Fixed-capacity bounded ring buffer for captured `console.log`/`warn`/`error` entries.
pub const ConsoleRing = struct {
    allocator: std.mem.Allocator,
    max_entries: usize,
    max_message_bytes: usize,
    slots: []?ConsoleEntry,
    head: usize = 0,
    count: usize = 0,
    total_pushed: u64 = 0,

    pub fn init(
        allocator: std.mem.Allocator,
        max_entries: usize,
        max_message_bytes: usize,
    ) !ConsoleRing {
        std.debug.assert(max_entries > 0);
        std.debug.assert(max_message_bytes > 0);
        const slots = try allocator.alloc(?ConsoleEntry, max_entries);
        @memset(slots, null);
        return .{
            .allocator = allocator,
            .max_entries = max_entries,
            .max_message_bytes = max_message_bytes,
            .slots = slots,
        };
    }

    pub fn deinit(self: *ConsoleRing) void {
        self.clear();
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    pub fn clear(self: *ConsoleRing) void {
        for (self.slots) |*slot| {
            if (slot.*) |entry| {
                self.allocator.free(entry.message);
                slot.* = null;
            }
        }
        self.head = 0;
        self.count = 0;
    }

    pub fn push(self: *ConsoleRing, level: ConsoleLevel, raw_msg: []const u8) !void {
        const clamped = raw_msg[0..@min(raw_msg.len, self.max_message_bytes)];
        const dup = try self.allocator.dupe(u8, clamped);

        const idx = if (self.count < self.max_entries)
            (self.head + self.count) % self.max_entries
        else blk: {
            const oldest = self.head;
            if (self.slots[oldest]) |old| {
                self.allocator.free(old.message);
                self.slots[oldest] = null;
            }
            self.head = (self.head + 1) % self.max_entries;
            break :blk oldest;
        };

        self.slots[idx] = .{
            .level = level,
            .message = dup,
        };
        if (self.count < self.max_entries) {
            self.count += 1;
        }
        self.total_pushed += 1;
    }

    pub fn len(self: *const ConsoleRing) usize {
        return self.count;
    }

    pub fn get(self: *const ConsoleRing, index: usize) ?ConsoleEntry {
        if (index >= self.count) return null;
        const slot_idx = (self.head + index) % self.max_entries;
        return self.slots[slot_idx];
    }
};

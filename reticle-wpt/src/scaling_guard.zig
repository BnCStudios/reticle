//! Limits on what one point may take. An allocator that fails is the only way to stop the packages
//! from inside, and lets them say what they had. Code that never allocates is ended from outside.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

pub const Guard = struct {
    backing: Allocator,
    io: std.Io,
    max_bytes: usize,
    /// When the time of the point is over. All its runs share it.
    deadline_ns: u64,
    live: usize = 0,
    peak: usize = 0,
    until_look: u32 = look_interval,
    ran_out_of_memory: bool = false,
    ran_out_of_time: bool = false,

    /// How many small requests there are between two looks at the clock.
    const look_interval = 256;
    const large = 64 << 10;

    /// The time starts now.
    pub fn init(backing: Allocator, io: std.Io, max_bytes: usize, max_ns: u64) Guard {
        var self: Guard = .{ .backing = backing, .io = io, .max_bytes = max_bytes, .deadline_ns = 0 };
        self.deadline_ns = self.nowNs() +| max_ns;
        return self;
    }

    pub fn nowNs(self: *const Guard) u64 {
        return @intCast(@max(0, std.Io.Clock.awake.now(self.io).toNanoseconds()));
    }

    /// Looks at the clock. Once the time is over, all requests for memory fail.
    pub fn hasTime(self: *Guard) bool {
        if (self.nowNs() >= self.deadline_ns) self.ran_out_of_time = true;
        return !self.ran_out_of_time;
    }

    pub fn allocator(self: *Guard) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn mayTake(self: *Guard, more: usize) bool {
        self.until_look -|= 1;
        if (self.until_look == 0 or more >= large) {
            self.until_look = look_interval;
            _ = self.hasTime();
        }
        if (more > self.max_bytes - self.live) self.ran_out_of_memory = true;
        return !self.ran_out_of_time and !self.ran_out_of_memory;
    }

    fn note(self: *Guard, old: usize, new: usize) void {
        // Less than nothing is in use after a double free, which the backing allocator reports.
        self.live = (self.live -| old) + new;
        self.peak = @max(self.peak, self.live);
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, ra: usize) ?[*]u8 {
        const self: *Guard = @ptrCast(@alignCast(ctx));
        if (!self.mayTake(len)) return null;
        const bytes = self.backing.rawAlloc(len, alignment, ra) orelse {
            self.ran_out_of_memory = true;
            return null;
        };
        self.note(0, len);
        return bytes;
    }

    // The next three may refuse without a failure, so only `alloc` says that memory ran out.

    fn resize(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ra: usize) bool {
        const self: *Guard = @ptrCast(@alignCast(ctx));
        if (new_len > memory.len and new_len - memory.len > self.max_bytes - self.live) return false;
        if (!self.backing.rawResize(memory, alignment, new_len, ra)) return false;
        self.note(memory.len, new_len);
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ra: usize) ?[*]u8 {
        const self: *Guard = @ptrCast(@alignCast(ctx));
        if (new_len > memory.len and new_len - memory.len > self.max_bytes - self.live) return null;
        const bytes = self.backing.rawRemap(memory, alignment, new_len, ra) orelse return null;
        self.note(memory.len, new_len);
        return bytes;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, ra: usize) void {
        const self: *Guard = @ptrCast(@alignCast(ctx));
        self.backing.rawFree(memory, alignment, ra);
        self.note(memory.len, 0);
    }
};

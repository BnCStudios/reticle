//! Limits on what one point may take. An allocator that fails is the only way to stop the packages
//! from inside, and lets them say what they had. Code that never allocates is ended from outside.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

pub const Guard = struct {
    backing: Allocator,
    io: std.Io,
    max_bytes: usize,
    max_ns: u64,
    live: usize = 0,
    peak: usize = 0,
    started: u64 = 0,
    until_look: u32 = 0,
    ran_out_of_memory: bool = false,
    ran_out_of_time: bool = false,

    /// How many small requests there are between two looks at the clock.
    const look_interval = 256;
    const large = 64 << 10;

    pub fn nowNs(self: *const Guard) u64 {
        return @intCast(@max(0, std.Io.Clock.awake.now(self.io).toNanoseconds()));
    }

    pub fn start(self: *Guard) void {
        self.started = self.nowNs();
        self.until_look = look_interval;
    }

    pub fn elapsedNs(self: *const Guard) u64 {
        return self.nowNs() -| self.started;
    }

    pub fn allocator(self: *Guard) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn mayTake(self: *Guard, more: usize) bool {
        self.until_look -|= 1;
        if (self.until_look == 0 or more >= large) {
            self.until_look = look_interval;
            if (self.elapsedNs() > self.max_ns) self.ran_out_of_time = true;
        }
        if (more > self.max_bytes - self.live) self.ran_out_of_memory = true;
        return !self.ran_out_of_time and !self.ran_out_of_memory;
    }

    fn note(self: *Guard, old: usize, new: usize) void {
        self.live = self.live - old + new;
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

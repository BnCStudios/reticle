//! The memory of a program that stays up. What one thread allocates another one often frees: answers of
//! servers, messages, pages. The allocator of the standard library leaves such memory with the thread that
//! frees it, which seldom has a use for it, so that a server grows with every page. Here each block goes back
//! to where it is from, and what is empty goes back to the system.

const std = @import("std");
const builtin = @import("builtin");

const Alignment = std.mem.Alignment;
const Allocator = std.mem.Allocator;

/// Threads get one of these in turn, and with it a lock that others seldom hold.
const shard_count = 8;
/// Also how slabs are aligned. On Windows `std.heap.page_allocator` has no memory for more than 64 KB.
const slab_len = if (builtin.os.tag == .windows) 64 * 1024 else 256 * 1024;
/// Blocks are powers of two from this one to `max_block`. What is larger comes from the system.
const min_class = 4;
const max_class = if (builtin.os.tag == .windows) 14 else 15;
const max_block = 1 << max_class;
const class_count = max_class - min_class + 1;
/// How many empty slabs wait for their next use.
const max_spare = 4 * 1024 * 1024 / slab_len;

const Node = struct { next: ?*Node };

/// At the start of its own memory, with the blocks behind it.
const Slab = struct {
    shard: *Shard,
    class: u8,
    /// The blocks that somebody has.
    used: u32 = 0,
    free: ?*Node = null,
    /// From here on no block was used yet, so that the system may not even have memory there.
    end: u32,
    /// Among those of its shard and class with room, or of the spare ones.
    next: ?*Slab = null,
    previous: ?*Slab = null,

    fn hasRoom(self: *const Slab) bool {
        return self.free != null or self.end + sizeOf(self.class) <= slab_len;
    }

    fn take(self: *Slab) [*]u8 {
        self.used += 1;
        if (self.free) |node| {
            self.free = node.next;
            return @ptrCast(node);
        }
        defer self.end += sizeOf(self.class);
        return @as([*]u8, @ptrCast(self)) + self.end;
    }

    fn of(block: [*]u8) *Slab {
        return @ptrFromInt(@intFromPtr(block) & ~@as(usize, slab_len - 1));
    }
};

const Shard = struct {
    _: void align(std.atomic.cache_line) = {},
    lock: Lock = .{},
    /// Those with room, by class.
    slabs: [class_count]?*Slab = @splat(null),

    fn insert(self: *Shard, slab: *Slab) void {
        const first = &self.slabs[slab.class - min_class];
        slab.previous = null;
        slab.next = first.*;
        if (first.*) |other| other.previous = slab;
        first.* = slab;
    }

    fn remove(self: *Shard, slab: *Slab) void {
        if (slab.previous) |other| other.next = slab.next else self.slabs[slab.class - min_class] = slab.next;
        if (slab.next) |other| other.previous = slab.previous;
    }
};

/// Held for a few instructions only.
const Lock = struct {
    mutex: std.atomic.Mutex = .unlocked,

    fn hold(self: *Lock) void {
        var tries: usize = 0;
        while (!self.mutex.tryLock()) : (tries += 1) {
            if (tries < 100) std.atomic.spinLoopHint() else std.Thread.yield() catch {};
        }
    }

    fn drop(self: *Lock) void {
        self.mutex.unlock();
    }
};

var threads: std.atomic.Value(usize) = .init(0);
/// One more than the number of the thread, once it has one.
threadlocal var own_number: usize = 0;

fn ownNumber() usize {
    if (own_number == 0) own_number = threads.fetchAdd(1, .monotonic) + 1;
    return own_number - 1;
}

/// It must not move while something of it is in use.
pub const Heap = struct {
    /// Of whole slabs and of large blocks. From any thread.
    system: Allocator = std.heap.page_allocator,
    shards: [shard_count]Shard = @splat(.{}),
    spare_lock: Lock = .{},
    spare: ?*Slab = null,
    spare_count: usize = 0,
    /// Those that the system has given, the spare ones too.
    slabs: std.atomic.Value(usize) = .init(0),

    /// Gives back what is empty. Everything has to be free.
    pub fn deinit(self: *Heap) void {
        for (&self.shards) |*shard| for (shard.slabs) |slab| std.debug.assert(slab == null);
        while (self.takeSpare()) |slab| self.unmap(slab);
        self.* = undefined;
    }

    pub fn allocator(self: *Heap) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn takeSpare(self: *Heap) ?*Slab {
        self.spare_lock.hold();
        defer self.spare_lock.drop();
        const slab = self.spare orelse return null;
        self.spare = slab.next;
        self.spare_count -= 1;
        return slab;
    }

    /// Takes an empty slab that no shard has any more.
    fn putSpare(self: *Heap, slab: *Slab) void {
        {
            self.spare_lock.hold();
            defer self.spare_lock.drop();
            if (self.spare_count < max_spare) {
                slab.next = self.spare;
                self.spare = slab;
                self.spare_count += 1;
                return;
            }
        }
        self.unmap(slab);
    }

    fn unmap(self: *Heap, slab: *Slab) void {
        _ = self.slabs.fetchSub(1, .monotonic);
        self.system.rawFree(@as([*]u8, @ptrCast(slab))[0..slab_len], .fromByteUnits(slab_len), @returnAddress());
    }

    fn newSlab(self: *Heap, shard: *Shard, class: u8) ?*Slab {
        const slab = self.takeSpare() orelse slab: {
            const memory = self.system.rawAlloc(slab_len, .fromByteUnits(slab_len), @returnAddress()) orelse return null;
            _ = self.slabs.fetchAdd(1, .monotonic);
            break :slab @as(*Slab, @ptrCast(@alignCast(memory)));
        };
        slab.* = .{ .shard = shard, .class = class, .end = std.mem.alignForward(u32, @sizeOf(Slab), sizeOf(class)) };
        return slab;
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, ra: usize) ?[*]u8 {
        const self: *Heap = @ptrCast(@alignCast(ctx));
        const class = classOf(len, alignment) orelse return self.system.rawAlloc(len, alignment, ra);
        const shard = &self.shards[ownNumber() % shard_count];
        shard.lock.hold();
        defer shard.lock.drop();
        const slab = shard.slabs[class - min_class] orelse slab: {
            // The system takes its time.
            shard.lock.drop();
            const made = self.newSlab(shard, class);
            shard.lock.hold();
            const slab = made orelse return null;
            shard.insert(slab);
            break :slab slab;
        };
        const block = slab.take();
        if (!slab.hasRoom()) shard.remove(slab);
        return block;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, ra: usize) void {
        const self: *Heap = @ptrCast(@alignCast(ctx));
        if (classOf(memory.len, alignment) == null) return self.system.rawFree(memory, alignment, ra);
        const slab: *Slab = .of(memory.ptr);
        const shard = slab.shard;
        {
            shard.lock.hold();
            defer shard.lock.drop();
            const had_room = slab.hasRoom();
            const node: *Node = @ptrCast(@alignCast(memory.ptr));
            node.next = slab.free;
            slab.free = node;
            slab.used -= 1;
            if (slab.used > 0) {
                if (!had_room) shard.insert(slab);
                return;
            }
            if (had_room) shard.remove(slab);
        }
        self.putSpare(slab);
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ra: usize) bool {
        const self: *Heap = @ptrCast(@alignCast(ctx));
        const class = classOf(memory.len, alignment);
        if (class != classOf(new_len, alignment)) return false;
        return class != null or self.system.rawResize(memory, alignment, new_len, ra);
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ra: usize) ?[*]u8 {
        const self: *Heap = @ptrCast(@alignCast(ctx));
        const class = classOf(memory.len, alignment);
        if (class != classOf(new_len, alignment)) return null;
        return if (class != null) memory.ptr else self.system.rawRemap(memory, alignment, new_len, ra);
    }
};

/// Null for what comes from the system.
fn classOf(len: usize, alignment: Alignment) ?u8 {
    const size = @max(len, alignment.toByteUnits());
    if (size > max_block) return null;
    return @max(min_class, std.math.log2_int_ceil(usize, size));
}

fn sizeOf(class: u8) u32 {
    return @as(u32, 1) << @intCast(class);
}

test "memory that one thread makes and another one frees comes back" {
    const Passing = struct {
        heap: Heap = .{ .system = std.testing.allocator },
        blocks: [512]?[]u8 = @splat(null),
        lock: Lock = .{},
        most: std.atomic.Value(usize) = .init(0),

        fn make(self: *@This(), seed: usize) void {
            var random: std.Random.DefaultPrng = .init(seed);
            for (0..100) |_| for (&self.blocks) |*place| {
                const len = random.random().intRangeAtMost(usize, 1, 3000);
                const block = self.heap.allocator().alloc(u8, len) catch unreachable;
                @memset(block, @truncate(len));
                self.lock.hold();
                const old = place.*;
                place.* = block;
                self.lock.drop();
                if (old) |other| self.drop(other);
                _ = self.most.fetchMax(self.heap.slabs.load(.monotonic), .monotonic);
            };
        }

        fn drop(self: *@This(), block: []u8) void {
            std.debug.assert(std.mem.allEqual(u8, block, @truncate(block.len)));
            self.heap.allocator().free(block);
        }
    };
    var passing: Passing = .{};
    defer passing.heap.deinit();
    var group: [4]std.Thread = undefined;
    for (&group, 0..) |*thread, i| thread.* = try .spawn(.{}, Passing.make, .{ &passing, i });
    for (group) |thread| thread.join();
    for (passing.blocks) |block| passing.drop(block.?);
    try std.testing.expect(passing.most.load(.monotonic) <= shard_count * class_count + max_spare);
    try std.testing.expectEqual(passing.heap.spare_count, passing.heap.slabs.load(.monotonic));
    try std.testing.expect(passing.heap.spare_count <= max_spare);
}

test "blocks of every size lie apart and as they were asked for" {
    var heap: Heap = .{ .system = std.testing.allocator };
    defer heap.deinit();
    const gpa = heap.allocator();
    try std.heap.testAllocator(gpa);
    try std.heap.testAllocatorAligned(gpa);
    try std.heap.testAllocatorLargeAlignment(gpa);
    try std.heap.testAllocatorAlignedShrink(gpa);
    // More than one slab of the largest class, and the first size beyond it.
    var blocks: [20][]u8 = undefined;
    for (&blocks, 0..) |*block, i| {
        block.* = try gpa.alloc(u8, max_block + i / 10);
        @memset(block.*, @intCast(i));
    }
    for (blocks, 0..) |block, i| {
        try std.testing.expect(std.mem.allEqual(u8, block, @intCast(i)));
        gpa.free(block);
    }
}

test "a heap without memory says so and goes on" {
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    var heap: Heap = .{ .system = failing.allocator() };
    defer heap.deinit();
    const gpa = heap.allocator();
    for ([_]usize{ 10, max_block + 1 }) |len| {
        failing.fail_index = failing.alloc_index;
        try std.testing.expectError(error.OutOfMemory, gpa.alloc(u8, len));
        failing.fail_index = std.math.maxInt(usize);
        gpa.free(try gpa.alloc(u8, len));
    }
}

//! One bounded page transaction from complete source collection through
//! later solver/material/painter work. This module publishes no frame or
//! action and does not change the independent legacy 256-owner ABI.
const std = @import("std");
const stop = error.IncompleteDocumentOwnerLease;
const budget_error = error.DocumentOwnerLeaseBudget;
pub const legacy_capacity: usize = 256;

pub const Role = enum { authored, generated, anonymous };
pub const Identity = struct {
    source: u32,
    geometry: u32,
    role: Role,

    fn valid(id: Identity, source_count: usize) bool {
        if (id.geometry == 0 or id.source > source_count) return false;
        return switch (id.role) {
            .authored, .generated => id.source != 0,
            .anonymous => id.source == 0,
        };
    }
};

/// Slot is an address into one document's immutable arrays, not a source
/// identity or a stable cross-revision focus/action handle.
pub const Key = struct { generation: u64, slot: usize, identity: Identity };
const Index = struct {
    geometry: u32,
    slot: usize,

    fn less(_: void, a: Index, b: Index) bool {
        return a.geometry < b.geometry or (a.geometry == b.geometry and a.slot < b.slot);
    }
};

pub const Charge = struct { bytes: usize, work: usize };

fn checked(comptime T: type, count: usize, work_per_entry: usize) !Charge {
    return .{
        .bytes = std.math.mul(usize, count, @sizeOf(T)) catch return budget_error,
        .work = std.math.mul(usize, count, work_per_entry) catch return budget_error,
    };
}

pub fn requirements(count: usize) !Charge {
    const rows = try checked(Key, count, 3); // source read, validation, key insertion
    const levels = @bitSizeOf(usize) - @as(usize, @clz(count));
    const index = try checked(Index, count, 8 * (levels + 1)); // one write and conservative heap-sort bounds
    return .{
        .bytes = std.math.add(usize, rows.bytes, index.bytes) catch return budget_error,
        .work = std.math.add(usize, rows.work, index.work) catch return budget_error,
    };
}

/// Allocator-requested bytes (including child arenas' real slab requests)
/// and cumulative intentionally charged work. This is not process RSS.
/// Keep it at a stable address, scoped to this transaction; no concurrent
/// allocator access or retries after an unsupported semantic observation.
pub const Account = struct {
    backing: std.mem.Allocator,
    byte_limit: usize,
    work_limit: usize,
    live_bytes: usize = 0,
    high_bytes: usize = 0,
    live_work: usize = 0,

    pub fn allocator(self: *Account) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    pub fn preflight(self: *const Account, request: Charge) !void {
        if (!self.fits(0, request.bytes) or self.live_work > self.work_limit or
            request.work > self.work_limit - self.live_work) return budget_error;
    }

    /// Use before admitting a subsequent solver/material/painter batch.
    /// There is no work refund after successful work was admitted.
    pub fn reserveWork(self: *Account, request: Charge) !void {
        try self.preflight(request);
        self.live_work += request.work;
    }

    /// One charged, count-sized acquisition on this same account. OOM
    /// cannot consume the stage's work reservation. This checks a batch
    /// before allocation; the backing guard also checks simultaneous bytes.
    pub fn allocPhase(self: *Account, comptime T: type, count: usize, work_per_entry: usize) ![]T {
        const request = try checked(T, count, work_per_entry);
        try self.preflight(request);
        const buffer = try self.allocator().alloc(T, count);
        self.live_work += request.work;
        return buffer;
    }

    const Align = std.mem.Alignment;
    const vtable: std.mem.Allocator.VTable = .{ .alloc = allocate, .resize = resize, .remap = remap, .free = release };

    fn from(raw: *anyopaque) *Account {
        return @ptrCast(@alignCast(raw));
    }

    fn fits(self: *const Account, old: usize, new: usize) bool {
        return old <= self.live_bytes and self.live_bytes - old <= self.byte_limit and
            new <= self.byte_limit - (self.live_bytes - old);
    }

    fn set(self: *Account, old: usize, new: usize) void {
        self.live_bytes = self.live_bytes - old + new;
        self.high_bytes = @max(self.high_bytes, self.live_bytes);
    }

    fn allocate(raw: *anyopaque, count: usize, alignment: Align, address: usize) ?[*]u8 {
        const self = from(raw);
        if (!self.fits(0, count)) return null;
        const result = self.backing.rawAlloc(count, alignment, address) orelse return null;
        self.set(0, count);
        return result;
    }

    fn resize(raw: *anyopaque, memory: []u8, alignment: Align, count: usize, address: usize) bool {
        const self = from(raw);
        if (!self.fits(memory.len, count)) return false;
        if (!self.backing.rawResize(memory, alignment, count, address)) return false;
        self.set(memory.len, count);
        return true;
    }

    fn remap(raw: *anyopaque, memory: []u8, alignment: Align, count: usize, address: usize) ?[*]u8 {
        const self = from(raw);
        // Growing through allocate-copy-free keeps both requested blocks
        // charged at the high-water point. Do not hide a growing remap.
        if (count > memory.len or !self.fits(memory.len, count)) return null;
        const result = self.backing.rawRemap(memory, alignment, count, address) orelse return null;
        self.set(memory.len, count);
        return result;
    }

    fn release(raw: *anyopaque, memory: []u8, alignment: Align, address: usize) void {
        const self = from(raw);
        self.backing.rawFree(memory, alignment, address);
        self.set(memory.len, 0);
    }
};

pub const ExactCount = struct { owners: usize, sources: usize };

/// A compositor/material consumer borrows this view from the one owner
/// of the Lease. Neither the legacy nor expanded keys confer action scope.
pub const View = struct {
    generation: u64,
    source_count: usize,
    keys: []const Key,
    index: []const Index,

    pub fn at(self: View, slot: usize) !Key {
        if (slot >= self.keys.len) return stop;
        return self.keys[slot];
    }

    pub fn checkedSlot(self: View, key: Key) !usize {
        if (key.generation != self.generation or !std.meta.eql(try self.at(key.slot), key)) return stop;
        return key.slot;
    }

    pub fn forGeometry(self: View, id: u32) !Key {
        var first: usize = 0;
        var end = self.index.len;
        while (first < end) {
            const i = first + (end - first) / 2;
            if (self.index[i].geometry < id) first = i + 1 else end = i;
        }
        if (first == self.index.len or self.index[first].geometry != id) return stop;
        return self.at(self.index[first].slot);
    }
};

pub const Lease = struct {
    page: *Account,
    generation: u64,
    source_count: usize,
    keys: []Key,
    index: []Index,

    /// Inputs come only from the collector's actual terminal branch.
    /// Roster validation makes duplicate geometry unrepresentable while
    /// still permitting multiple genuine fragments of the same source.
    pub fn acquire(page: *Account, generation: u64, count: ExactCount, rows: anytype, comptime identityAt: anytype) !Lease {
        if (generation == 0 or count.owners != rows.len or count.sources > std.math.maxInt(u32)) return stop;
        const charge = try requirements(count.owners);
        try page.preflight(charge);
        const a = page.allocator();
        const keys = try a.alloc(Key, count.owners);
        errdefer a.free(keys);
        const index = try a.alloc(Index, count.owners);
        errdefer a.free(index);
        for (rows, keys, index, 0..) |*row, *key, *lookup, slot| {
            const id: Identity = try identityAt(row);
            if (!id.valid(count.sources)) return stop;
            key.* = .{ .generation = generation, .slot = slot, .identity = id };
            lookup.* = .{ .geometry = id.geometry, .slot = slot };
        }
        std.sort.heap(Index, index, {}, Index.less);
        for (index[0..index.len -| 1], index[@min(index.len, 1)..]) |left, right|
            if (left.geometry == right.geometry) return stop;
        page.live_work += charge.work;
        return .{ .page = page, .generation = generation, .source_count = count.sources, .keys = keys, .index = index };
    }

    pub fn view(self: *const Lease) View {
        return .{ .generation = self.generation, .source_count = self.source_count, .keys = self.keys, .index = self.index };
    }

    pub fn deinit(self: *Lease) void {
        const a = self.page.allocator();
        a.free(self.index);
        a.free(self.keys);
        self.* = undefined;
    }
};

/// Old collectors may continue to borrow the existing arrays directly:
/// this selector has no allocator, copies no rows, and does not gain
/// capability when a caller separately owns an expanded lease.
pub fn legacy(comptime T: type, rows: []const T) ![]const T {
    if (rows.len > legacy_capacity) return error.UnsupportedExpandedPlanLayout;
    return rows;
}

fn identity(row: *const Identity) !Identity {
    return row.*;
}

test "counted lease is stable across source fragments and cannot reuse another generation key" {
    const a = std.testing.allocator;
    var rows: [262]Identity = undefined;
    for (&rows, 0..) |*row, i| row.* = .{ .source = @intCast(i + 1), .geometry = @intCast(2000 - i), .role = .authored };
    rows[261] = .{ .source = 261, .geometry = 5, .role = .generated };
    const roster: []const Identity = &rows;
    const pre = try requirements(roster.len);
    var page: Account = .{ .backing = a, .byte_limit = pre.bytes, .work_limit = pre.work };
    try std.testing.expectError(error.UnsupportedExpandedPlanLayout, legacy(Identity, roster));
    try std.testing.expect((try legacy(Identity, roster[0..256])).ptr == roster.ptr);
    var lease = try Lease.acquire(&page, 8, .{ .owners = 262, .sources = 380 }, roster, identity);
    const view = lease.view();
    const tail = try view.forGeometry(5);
    try std.testing.expectEqual(@as(usize, 261), try view.checkedSlot(tail));
    try std.testing.expectEqual(@as(u32, 261), tail.identity.source);
    var stale = tail;
    stale.generation += 1;
    try std.testing.expectError(stop, view.checkedSlot(stale));
    stale = tail;
    stale.identity.role = .authored;
    try std.testing.expectError(stop, view.checkedSlot(stale));
    try std.testing.expectEqual(pre.bytes, page.live_bytes);
    try std.testing.expectEqual(pre.work, page.live_work);
    lease.deinit();
    try std.testing.expectEqual(@as(usize, 0), page.live_bytes);
    try std.testing.expectEqual(pre.bytes, page.high_bytes);
}

test "budget, malformed key, duplicate and second-allocation OOM leave no live lease or work" {
    const a = std.testing.allocator;
    const rows = [_]Identity{
        .{ .source = 1, .geometry = 1, .role = .authored },
        .{ .source = 1, .geometry = 2, .role = .generated },
    };
    const count: ExactCount = .{ .owners = rows.len, .sources = 2 };
    const limit = try requirements(count.owners);
    var failing: std.testing.FailingAllocator = .init(a, .{ .fail_index = 1 });
    var page: Account = .{ .backing = failing.allocator(), .byte_limit = limit.bytes - 1, .work_limit = limit.work };
    try std.testing.expectError(budget_error, Lease.acquire(&page, 1, count, @as([]const Identity, &rows), identity));
    try std.testing.expectEqual(@as(usize, 0), failing.allocated_bytes);
    page.byte_limit = limit.bytes;
    page.work_limit = limit.work - 1;
    try std.testing.expectError(budget_error, Lease.acquire(&page, 1, count, @as([]const Identity, &rows), identity));
    try std.testing.expectEqual(@as(usize, 0), failing.allocated_bytes);
    page.work_limit = limit.work;
    try std.testing.expectError(error.OutOfMemory, Lease.acquire(&page, 1, count, @as([]const Identity, &rows), identity));
    try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    try std.testing.expectEqual(@as(usize, 0), page.live_bytes);
    try std.testing.expectEqual(@as(usize, 0), page.live_work);
    page.backing = a;
    var duplicate = rows;
    duplicate[1].geometry = 1;
    try std.testing.expectError(stop, Lease.acquire(&page, 1, count, @as([]const Identity, &duplicate), identity));
    duplicate[1].source = 3;
    try std.testing.expectError(stop, Lease.acquire(&page, 1, count, @as([]const Identity, &duplicate), identity));
    try std.testing.expectEqual(@as(usize, 0), page.live_bytes);
    try std.testing.expectEqual(@as(usize, 0), page.live_work);
    try std.testing.expectError(budget_error, requirements(std.math.maxInt(usize)));
}

test "sequential layout and painter scratch share one live byte and cumulative work account" {
    var page: Account = .{ .backing = std.testing.allocator, .byte_limit = 8, .work_limit = 20 };
    const first = try page.allocPhase(u8, 4, 3);
    try std.testing.expectError(budget_error, page.allocPhase(u8, 5, 1));
    try std.testing.expectError(budget_error, page.allocPhase(u8, 3, 3));
    const next = try page.allocPhase(u8, 4, 2);
    try std.testing.expectEqual(@as(usize, 8), page.live_bytes);
    try std.testing.expectEqual(@as(usize, 20), page.live_work);
    page.allocator().free(first);
    page.allocator().free(next);
    try std.testing.expectEqual(@as(usize, 0), page.live_bytes);
    try std.testing.expectError(budget_error, page.allocPhase(u8, 1, 1));
}

//! Fixed-length, transaction-copyable ECMAScript byte storage.
//! Slot ownership always uses the corresponding versioned object heap ref.
const std = @import("std");
const heap = @import("object_heap.zig");

pub const capacity = 8192;
pub const Error = error{ Capacity, Bounds, InvalidRef };
pub const Buffer = struct { owner: heap.Ref, start: u16, len: u16 };
pub const View = struct { owner: heap.Ref, buffer: heap.Ref, offset: u16, len: u16 };

pub const Store = struct {
    bytes: [capacity]u8 = undefined,
    used: u16 = 0,
    buffers: [heap.max_objects]?Buffer = @splat(null),
    views: [heap.max_objects]?View = @splat(null),

    pub fn buffer(self: *const Store, owner: heap.Ref) ?Buffer {
        if (owner.slot >= self.buffers.len) return null;
        const entry = self.buffers[owner.slot] orelse return null;
        return if (entry.owner.identity(owner)) entry else null;
    }

    pub fn view(self: *const Store, owner: heap.Ref) ?View {
        if (owner.slot >= self.views.len) return null;
        const entry = self.views[owner.slot] orelse return null;
        return if (entry.owner.identity(owner)) entry else null;
    }

    pub fn canAllocate(self: *const Store, len: usize) bool {
        return len <= self.bytes.len - self.used;
    }

    pub fn allocate(self: *Store, owner: heap.Ref, len: u16) Error!void {
        if (owner.slot >= heap.max_objects or self.buffers[owner.slot] != null or self.views[owner.slot] != null)
            return error.InvalidRef;
        if (!self.canAllocate(len)) return error.Capacity;
        const pos = self.used;
        @memset(self.bytes[pos..][0..len], 0);
        self.used += len;
        self.buffers[owner.slot] = .{ .owner = owner, .start = pos, .len = len };
    }

    pub fn createView(self: *Store, owner: heap.Ref, target_ref: heap.Ref, offset: u16, len: u16) Error!void {
        if (owner.slot >= heap.max_objects or self.buffers[owner.slot] != null or self.views[owner.slot] != null)
            return error.InvalidRef;
        const target = self.buffer(target_ref) orelse return error.InvalidRef;
        if (offset > target.len or len > target.len - offset) return error.Bounds;
        self.views[owner.slot] = .{ .owner = owner, .buffer = target.owner, .offset = offset, .len = len };
    }

    fn byteStart(self: *const Store, ref: heap.Ref, offset: usize, width: usize) Error!usize {
        const owner = self.view(ref) orelse return error.InvalidRef;
        const target = self.buffer(owner.buffer) orelse return error.InvalidRef;
        if (offset > owner.len or width > owner.len - offset or width == 0 or width > @sizeOf(u64)) return error.Bounds;
        const start = @as(usize, target.start) + @as(usize, owner.offset) + offset;
        if (start > self.used or width > self.used - start) return error.Bounds;
        return start;
    }

    pub fn read(self: *const Store, ref: heap.Ref, offset: usize, width: usize, little: bool) Error!u64 {
        const start = try self.byteStart(ref, offset, width);
        const source = self.bytes[start..][0..width];
        var bits: u64 = 0;
        for (0..width) |i| {
            bits = (bits << 8) | source[if (little) width - i - 1 else i];
        }
        return bits;
    }

    pub fn write(self: *Store, ref: heap.Ref, offset: usize, width: usize, little: bool, bits: u64) Error!void {
        // Validate the entire range before the first byte is made visible,
        // including when overlapping views share this allocation.
        const start = try self.byteStart(ref, offset, width);
        const dest = self.bytes[start..][0..width];
        for (dest, 0..) |*byte, i| {
            const position = if (little) i else width - i - 1;
            byte.* = @truncate(bits >> @as(u6, @intCast(8 * position)));
        }
    }
};

test "views read actual shared offset bytes in either byte order; distinct allocations and copied state isolate" {
    var store: Store = .{};
    const buffer: heap.Ref = .{ .epoch = 1, .slot = 0 };
    const a: heap.Ref = .{ .epoch = 1, .slot = 1 };
    const b: heap.Ref = .{ .epoch = 1, .slot = 2 };
    const other: heap.Ref = .{ .epoch = 1, .slot = 3 };
    try store.allocate(buffer, 10);
    try store.allocate(other, 8);
    try std.testing.expectEqualSlices(u8, &@as([18]u8, @splat(0)), store.bytes[0..18]);
    store.bytes[3] = 0x82;
    store.bytes[4] = 0xf7;
    try store.createView(a, buffer, 3, 3);
    try store.createView(b, buffer, 2, 2);
    try std.testing.expectEqual(@as(u64, 0x82f7), try store.read(a, 0, 2, false));
    try std.testing.expectEqual(@as(u64, 0xf782), try store.read(a, 0, 2, true));
    try std.testing.expectEqual(@as(u64, 0x82), try store.read(b, 1, 1, false));
    try std.testing.expectError(error.Bounds, store.read(b, 1, 2, false));
    try std.testing.expect(store.view(.{ .epoch = 2, .slot = a.slot }) == null);
    var copy = store;
    copy.bytes[3] = 0xff;
    try std.testing.expectEqual(@as(u64, 0x82), try store.read(a, 0, 1, false));
    try std.testing.expectEqual(@as(u64, 0xff), try copy.read(a, 0, 1, false));
    try std.testing.expectError(error.Capacity, store.allocate(.{ .epoch = 1, .slot = 4 }, capacity));
    try std.testing.expectError(error.InvalidRef, store.allocate(other, 1));
    try std.testing.expectError(error.InvalidRef, store.allocate(.{ .epoch = 1, .slot = 99 }, 0));
    try std.testing.expectError(error.Bounds, store.createView(.{ .epoch = 1, .slot = 4 }, buffer, 9, 2));
    try std.testing.expectError(error.InvalidRef, store.createView(.{ .epoch = 1, .slot = 4 }, .{ .epoch = 2, .slot = buffer.slot }, 0, 0));
    try std.testing.expectError(error.InvalidRef, store.read(.{ .epoch = 2, .slot = a.slot }, 0, 1, false));
    try std.testing.expectError(error.Bounds, store.read(a, std.math.maxInt(usize), 1, false));
    try std.testing.expectEqual(@as(u16, 18), store.used);
}


test "numeric writes alias exactly and failed full ranges preserve every neighbor" {
    var store: Store = .{};
    const root: heap.Ref = .{ .epoch = 1, .slot = 0 };
    const narrow: heap.Ref = .{ .epoch = 1, .slot = 1 };
    const wide: heap.Ref = .{ .epoch = 1, .slot = 2 };
    const separate: heap.Ref = .{ .epoch = 1, .slot = 3 };
    const other: heap.Ref = .{ .epoch = 1, .slot = 4 };
    try store.allocate(root, 12);
    try store.allocate(separate, 12);
    try store.createView(narrow, root, 2, 4);
    try store.createView(wide, root, 0, 12);
    try store.createView(other, separate, 0, 12);
    try store.write(narrow, 0, 4, true, 0x89abcdef);
    try std.testing.expectEqual(@as(u64, 0xefcdab89), try store.read(wide, 2, 4, false));
    try std.testing.expectEqual(@as(u64, 0), try store.read(other, 2, 4, false));
    const before = store.bytes[0..24].*;
    try std.testing.expectError(error.Bounds, store.write(narrow, 3, 2, false, 0xffff));
    try std.testing.expectError(error.Bounds, store.write(wide, std.math.maxInt(usize), 1, false, 0xff));
    try std.testing.expectError(error.InvalidRef, store.write(.{ .epoch = 2, .slot = wide.slot }, 0, 1, false, 0xff));
    try std.testing.expectEqualSlices(u8, &before, store.bytes[0..24]);
    var scratch = store;
    try scratch.write(narrow, 0, 4, false, 0x12345678);
    try std.testing.expectEqual(@as(u64, 0x12345678), try scratch.read(wide, 2, 4, false));
    try std.testing.expectEqual(@as(u64, 0xefcdab89), try store.read(wide, 2, 4, false));
    try store.write(wide, 4, 8, false, 0x0123456789abcdef);
    try std.testing.expectEqual(@as(u64, 0x0123456789abcdef), try store.read(wide, 4, 8, false));
}

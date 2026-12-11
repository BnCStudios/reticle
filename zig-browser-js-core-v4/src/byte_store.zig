//! Fixed-length, transaction-copyable ECMAScript byte storage.
//! Slot ownership always uses the corresponding versioned object heap ref.
const std = @import("std");
const heap = @import("object_heap.zig");

pub const capacity = 8192;
pub const Error = error{ Capacity, Bounds, InvalidRef };
pub const Buffer = struct { owner: heap.Ref, start: u16, len: u16 };
pub const ViewKind = enum { data_view, uint8 };
pub const View = struct { owner: heap.Ref, buffer: heap.Ref, offset: u16, len: u16, kind: ViewKind };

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
        return self.createKindView(owner, target_ref, offset, len, .data_view);
    }

    pub fn createKindView(self: *Store, owner: heap.Ref, target_ref: heap.Ref, offset: u16, len: u16, kind: ViewKind) Error!void {
        if (owner.slot >= heap.max_objects or self.buffers[owner.slot] != null or self.views[owner.slot] != null)
            return error.InvalidRef;
        const target = self.buffer(target_ref) orelse return error.InvalidRef;
        if (offset > target.len or len > target.len - offset) return error.Bounds;
        self.views[owner.slot] = .{ .owner = owner, .buffer = target.owner, .offset = offset, .len = len, .kind = kind };
    }

    /// Copy into the beginning of a distinct buffer with a sufficiently large
    /// backing range. Callers have already completed observable JS work.
    pub fn copyRange(self: *Store, source_ref: heap.Ref, start: usize, destination_ref: heap.Ref, count: usize) Error!void {
        if (source_ref.identity(destination_ref)) return error.InvalidRef;
        const source = self.buffer(source_ref) orelse return error.InvalidRef;
        const destination = self.buffer(destination_ref) orelse return error.InvalidRef;
        if (start > source.len or count > source.len - start or count > destination.len) return error.Bounds;
        const source_start = @as(usize, source.start) + start;
        const destination_start: usize = destination.start;
        if (source_start > self.used or count > self.used - source_start or
            destination_start > self.used or count > self.used - destination_start)
            return error.Bounds;
        if (count == 0) return;
        if (source_start < destination_start + count and destination_start < source_start + count)
            return error.InvalidRef; // Own buffer allocations cannot overlap.
        @memcpy(self.bytes[destination_start..][0..count], self.bytes[source_start..][0..count]);
    }

    /// Transfer an already validated fixed byte range. There is no JS
    /// callback in this operation; directional copying preserves the
    /// observed snapshot for overlapping views of the same backing.
    pub fn copyView(self: *Store, from_ref: heap.Ref, from: usize, to_ref: heap.Ref, to: usize, len: usize) Error!void {
        const source_start = try self.viewRange(from_ref, from, len);
        const target_start = try self.viewRange(to_ref, to, len);
        if (source_start == target_start or len == 0) return;
        const source = self.bytes[source_start..][0..len];
        const dest = self.bytes[target_start..][0..len];
        if (target_start > source_start and target_start - source_start < len) {
            std.mem.copyBackwards(u8, dest, source);
        } else {
            std.mem.copyForwards(u8, dest, source);
        }
    }

    pub fn reverseView(self: *Store, ref: heap.Ref) Error!void {
        const view_meta = self.view(ref) orelse return error.InvalidRef;
        const start = try self.viewRange(ref, 0, view_meta.len);
        std.mem.reverse(u8, self.bytes[start..][0..view_meta.len]);
    }

    pub fn fillView(self: *Store, ref: heap.Ref, offset: usize, count: usize, value: u8) Error!void {
        const start = try self.viewRange(ref, offset, count);
        @memset(self.bytes[start..][0..count], value);
    }

    fn viewRange(self: *const Store, ref: heap.Ref, offset: usize, width: usize) Error!usize {
        const owner = self.view(ref) orelse return error.InvalidRef;
        const target = self.buffer(owner.buffer) orelse return error.InvalidRef;
        if (offset > owner.len or width > owner.len - offset) return error.Bounds;
        const start = @as(usize, target.start) + @as(usize, owner.offset) + offset;
        if (start > self.used or width > self.used - start) return error.Bounds;
        return start;
    }

    pub fn read(self: *const Store, ref: heap.Ref, offset: usize, width: usize, little: bool) Error!u64 {
        if (width == 0 or width > @sizeOf(u64)) return error.Bounds;
        const start = try self.viewRange(ref, offset, width);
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
        if (width == 0 or width > @sizeOf(u64)) return error.Bounds;
        const start = try self.viewRange(ref, offset, width);
        const dest = self.bytes[start..][0..width];
        for (dest, 0..) |*byte, i| {
            const position = if (little) i else width - i - 1;
            byte.* = @truncate(bits >> @as(u6, @intCast(8 * position)));
        }
    }
};

// Explicit binary64-to-binary16 rounding avoids any dependency on the
// native target's half-float instructions or intermediate binary32 rounding.
fn nearestEvenShift(value: u64, by: u6) u64 {
    const top = value >> by;
    const middle = @as(u64, 1) << (by - 1);
    const discarded = value & ((middle << 1) - 1);
    return top + @as(u64, @intFromBool(discarded > middle or
        (discarded == middle and (top & 1) != 0)));
}

pub fn encodeBinary16(value: f64) u16 {
    const bits: u64 = @bitCast(value);
    const sign: u16 = @intCast((bits >> 48) & 0x8000);
    const exp: i32 = @intCast((bits >> 52) & 0x7ff);
    const fraction = bits & 0x000f_ffff_ffff_ffff;
    if (exp == 0x7ff) return if (fraction == 0) sign | 0x7c00 else 0x7e00;
    // Every binary64 subnormal is too small to round to a binary16 bit.
    if (exp == 0) return sign;
    const e = exp - 1023;
    if (e > 15) return sign | 0x7c00;
    if (e < -25) return sign;
    const significand = fraction | (@as(u64, 1) << 52);
    if (e < -14) {
        // 2^-24 is the smallest positive binary16 value. A rounded
        // fraction of 1024 naturally becomes the smallest normal.
        return sign | @as(u16, @intCast(nearestEvenShift(significand, @intCast(28 - e))));
    }
    const exponent: u16 = @intCast(e + 15);
    const rounded: u16 = @intCast(nearestEvenShift(significand, 42));
    // Carry out of the significand increments the exponent, including
    // the max-finite versus infinity rounding boundary.
    return sign | ((exponent << 10) + (rounded - 1024));
}

pub fn decodeBinary16(half: u16) f64 {
    const sign: u64 = @as(u64, half & 0x8000) << 48;
    const exponent: u64 = (half >> 10) & 0x1f;
    const fraction: u64 = half & 0x3ff;
    if (exponent == 0) {
        if (fraction == 0) return @bitCast(sign);
        const magnitude = @as(f64, @floatFromInt(fraction)) * 0x1p-24;
        return if (sign != 0) -magnitude else magnitude;
    }
    if (exponent == 0x1f) return @bitCast(sign | 0x7ff0_0000_0000_0000 | (fraction << 42));
    return @bitCast(sign | ((exponent + 1008) << 52) | (fraction << 42));
}

test "binary16 directly rounds ties, subnormals, signed zero, and overflow" {
    try std.testing.expectEqual(@as(u16, 0x3c00), encodeBinary16(1.0 + 0x1p-11));
    try std.testing.expectEqual(@as(u16, 0x3c01), encodeBinary16(1.0 + 0x1p-11 + 0x1p-52));
    try std.testing.expectEqual(@as(u16, 0x3c02), encodeBinary16(1.0 + 3.0 * 0x1p-11));
    try std.testing.expectEqual(@as(u16, 0x0000), encodeBinary16(0x1p-25));
    try std.testing.expectEqual(@as(u16, 0x0001), encodeBinary16(0x1p-25 + 0x1p-77));
    try std.testing.expectEqual(@as(u16, 0x0400), encodeBinary16(0x1p-14 - 0x1p-25));
    try std.testing.expectEqual(@as(u16, 0x7bff), encodeBinary16(65519));
    try std.testing.expectEqual(@as(u16, 0x7c00), encodeBinary16(65520));
    try std.testing.expectEqual(@as(u16, 0x8000), encodeBinary16(-0.0));
    try std.testing.expectEqual(@as(u64, 0x8000_0000_0000_0000), @as(u64, @bitCast(decodeBinary16(0x8000))));
    try std.testing.expectEqual(@as(f64, -0x1p-24), decodeBinary16(0x8001));
    try std.testing.expect(std.math.isNan(decodeBinary16(0x7e00)));
}

test "binary16 exhaustively round trips finite patterns with permitted NaN canonicalization" {
    for (0..65536) |raw| {
        const half: u16 = @intCast(raw);
        const actual = encodeBinary16(decodeBinary16(half));
        if ((half & 0x7c00) == 0x7c00 and (half & 0x03ff) != 0) {
            try std.testing.expectEqual(@as(u16, 0x7e00), actual);
        } else {
            try std.testing.expectEqual(half, actual);
        }
    }
}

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

test "fixed slices copy actual bytes into independent targets without writing their tail" {
    var store: Store = .{};
    const a: heap.Ref = .{ .epoch = 1, .slot = 0 };
    const b: heap.Ref = .{ .epoch = 1, .slot = 1 };
    const av: heap.Ref = .{ .epoch = 1, .slot = 2 };
    const bv: heap.Ref = .{ .epoch = 1, .slot = 3 };
    try store.allocate(a, 9);
    try store.allocate(b, 5);
    try store.createView(av, a, 0, 9);
    try store.createView(bv, b, 0, 5);
    try store.write(av, 1, 8, false, 0x0123_4567_89ab_cdef);
    try store.write(bv, 0, 5, false, 0xaaaa_aaaa_aa);
    try store.copyRange(a, 3, b, 4);
    try std.testing.expectEqual(@as(u64, 0x4567_89ab_aa), try store.read(bv, 0, 5, false));
    try store.write(av, 3, 1, false, 0xf1);
    try std.testing.expectEqual(@as(u64, 0x45), try store.read(bv, 0, 1, false));
    try store.copyRange(a, 9, b, 0);
    try std.testing.expectError(error.InvalidRef, store.copyRange(a, 0, a, 2));
    try std.testing.expectError(error.Bounds, store.copyRange(a, 7, b, 3));
    try std.testing.expectError(error.Bounds, store.copyRange(a, 0, b, 6));
    try std.testing.expectEqual(@as(u64, 0x4567_89ab_aa), try store.read(bv, 0, 5, false));
}

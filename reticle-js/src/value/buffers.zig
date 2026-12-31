const std = @import("std");
const numbers = @import("../numbers.zig");
const object_mod = @import("object.zig");
const value = @import("../value.zig");

const JsObject = object_mod.JsObject;
const Value = value.Value;
const formatNumberAlloc = numbers.formatAlloc;

pub const JsArrayBuffer = struct {
    /// The current contents. In a resizable buffer `max_len` bytes are allocated
    /// from this pointer on.
    bytes: []u8,
    /// Set when the buffer is resizable.
    max_len: ?usize = null,
    detached: bool = false,
    /// Whether this is a SharedArrayBuffer. Those are never detached, and only grow.
    is_shared: bool = false,
    props: ?*JsObject = null,
    realm: u16 = 0,

    /// `len` must not exceed `max_len`. Bytes that come back are zero.
    pub fn resize(self: *JsArrayBuffer, len: usize) void {
        std.debug.assert(len <= self.max_len.?);
        const old = self.bytes.len;
        self.bytes = self.bytes.ptr[0..len];
        if (len > old) @memset(self.bytes[old..], 0);
    }

    pub fn detach(self: *JsArrayBuffer) void {
        std.debug.assert(!self.is_shared);
        self.bytes = &.{};
        self.detached = true;
        if (self.max_len != null) self.max_len = 0;
    }

    /// The bytes from `offset`, up to the end when there is no length. Null when
    /// the buffer is detached or has become too short.
    fn view(self: *const JsArrayBuffer, offset: usize, len: ?usize) ?[]u8 {
        if (self.detached or offset > self.bytes.len) return null;
        const rest = self.bytes[offset..];
        const n = len orelse return rest;
        return if (n <= rest.len) rest[0..n] else null;
    }
};

pub const JsDataView = struct {
    buffer: *JsArrayBuffer,
    byte_offset: usize,
    /// Null for a view that follows the length of its buffer.
    fixed_length: ?usize,
    props: ?*JsObject = null,
    realm: u16 = 0,

    /// Null when the view is out of bounds.
    pub fn bytes(self: *const JsDataView) ?[]u8 {
        return self.buffer.view(self.byte_offset, self.fixed_length);
    }

    pub fn slice(self: *const JsDataView) []u8 {
        return self.bytes() orelse &.{};
    }
};

pub const TypedArrayKind = enum {
    int8,
    uint8,
    uint8_clamped,
    int16,
    uint16,
    int32,
    uint32,
    float16,
    float32,
    float64,
    bigint64,
    biguint64,

    pub fn bytesPerElement(self: TypedArrayKind) usize {
        return switch (self) {
            .int8, .uint8, .uint8_clamped => 1,
            .int16, .uint16, .float16 => 2,
            .int32, .uint32, .float32 => 4,
            .float64, .bigint64, .biguint64 => 8,
        };
    }

    pub fn tagName(self: TypedArrayKind) []const u8 {
        return switch (self) {
            .int8 => "Int8Array",
            .uint8 => "Uint8Array",
            .uint8_clamped => "Uint8ClampedArray",
            .int16 => "Int16Array",
            .uint16 => "Uint16Array",
            .int32 => "Int32Array",
            .uint32 => "Uint32Array",
            .float16 => "Float16Array",
            .float32 => "Float32Array",
            .float64 => "Float64Array",
            .bigint64 => "BigInt64Array",
            .biguint64 => "BigUint64Array",
        };
    }

    pub fn isBigInt(self: TypedArrayKind) bool {
        return self == .bigint64 or self == .biguint64;
    }

    pub fn isFloat(self: TypedArrayKind) bool {
        return self == .float16 or self == .float32 or self == .float64;
    }

    /// The bits of the element at the start of `bytes`.
    pub fn read(self: TypedArrayKind, bytes: []const u8, endian: std.builtin.Endian) u64 {
        return switch (self.bytesPerElement()) {
            1 => bytes[0],
            2 => std.mem.readInt(u16, bytes[0..2], endian),
            4 => std.mem.readInt(u32, bytes[0..4], endian),
            else => std.mem.readInt(u64, bytes[0..8], endian),
        };
    }

    pub fn write(self: TypedArrayKind, bytes: []u8, bits: u64, endian: std.builtin.Endian) void {
        switch (self.bytesPerElement()) {
            1 => bytes[0] = @truncate(bits),
            2 => std.mem.writeInt(u16, bytes[0..2], @truncate(bits), endian),
            4 => std.mem.writeInt(u32, bytes[0..4], @truncate(bits), endian),
            else => std.mem.writeInt(u64, bytes[0..8], bits, endian),
        }
    }

    /// The Number stored as `bits`, for the kinds that hold Numbers.
    pub fn toNumber(self: TypedArrayKind, bits: u64) f64 {
        return switch (self) {
            .int8 => @floatFromInt(@as(i8, @bitCast(@as(u8, @truncate(bits))))),
            .int16 => @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(bits))))),
            .int32 => @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(bits))))),
            .uint8, .uint8_clamped, .uint16, .uint32 => @floatFromInt(bits),
            .float16 => @as(f16, @bitCast(@as(u16, @truncate(bits)))),
            .float32 => @as(f32, @bitCast(@as(u32, @truncate(bits)))),
            .float64 => @bitCast(bits),
            .bigint64, .biguint64 => unreachable,
        };
    }

    /// The bits that store `n`, for the kinds that hold Numbers.
    pub fn fromNumber(self: TypedArrayKind, n: f64) u64 {
        const val = Value{ .number = n };
        return switch (self) {
            .int8, .uint8 => @as(u8, @truncate(@as(u32, @bitCast(val.toInt32())))),
            .uint8_clamped => val.toUint8Clamped(),
            .int16, .uint16 => @as(u16, @truncate(@as(u32, @bitCast(val.toInt32())))),
            .int32, .uint32 => @as(u32, @bitCast(val.toInt32())),
            .float16 => @as(u16, @bitCast(@as(f16, @floatCast(n)))),
            .float32 => @as(u32, @bitCast(@as(f32, @floatCast(n)))),
            .float64 => @bitCast(n),
            .bigint64, .biguint64 => unreachable,
        };
    }

    pub fn formatAlloc(self: TypedArrayKind, allocator: std.mem.Allocator, bits: u64) ![]u8 {
        return switch (self) {
            .bigint64 => try std.fmt.allocPrint(allocator, "{d}", .{@as(i64, @bitCast(bits))}),
            .biguint64 => try std.fmt.allocPrint(allocator, "{d}", .{bits}),
            else => try formatNumberAlloc(allocator, self.toNumber(bits)),
        };
    }
};

pub const JsTypedArray = struct {
    kind: TypedArrayKind,
    buffer: *JsArrayBuffer,
    byte_offset: usize,
    /// In elements. Null for a view that follows the length of its buffer.
    fixed_length: ?usize,
    props: ?*JsObject = null,
    realm: u16 = 0,

    /// Null when the view is out of bounds.
    pub fn bytes(self: *const JsTypedArray) ?[]u8 {
        const width = self.kind.bytesPerElement();
        const all = self.buffer.view(self.byte_offset, if (self.fixed_length) |n| n * width else null) orelse return null;
        return all[0 .. all.len - all.len % width];
    }

    pub fn byteSlice(self: *const JsTypedArray) []u8 {
        return self.bytes() orelse &.{};
    }

    /// The number of elements that can be used now: 0 when out of bounds.
    pub fn len(self: *const JsTypedArray) usize {
        return self.byteSlice().len / self.kind.bytesPerElement();
    }

    /// The bits of an element, or null past the end.
    pub fn at(self: *const JsTypedArray, idx: usize) ?u64 {
        if (idx >= self.len()) return null;
        return self.kind.read(self.byteSlice()[idx * self.kind.bytesPerElement() ..], .little);
    }

    /// Does nothing past the end.
    pub fn put(self: *const JsTypedArray, idx: usize, bits: u64) void {
        if (idx >= self.len()) return;
        self.kind.write(self.byteSlice()[idx * self.kind.bytesPerElement() ..], bits, .little);
    }
};

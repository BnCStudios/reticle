//! Bounded, transaction-copyable data-property storage for the primitive VM.
//! This is not a prototype, descriptor, accessor, or garbage-collected heap.
//! An owning VM can stage a copy and publish it atomically with its bindings.
const std = @import("std");

pub const max_objects: usize = 24;
pub const max_properties: usize = 128;
pub const max_name_bytes: usize = 48;
pub const Error = error{ ObjectLimit, PropertyLimit, InvalidObjectRef, InvalidPropertyKey, InvalidArrayLength };
pub const Ref = struct {
    slot: u16,
    epoch: u64,

    pub fn identity(a: Ref, b: Ref) bool {
        return a.slot == b.slot and a.epoch == b.epoch;
    }
};
pub const Kind = enum { ordinary, array };
pub const ErrorClass = enum { Error, EvalError, RangeError, ReferenceError, SyntaxError, TypeError, URIError, Test262Error };

pub const Name = struct {
    bytes: [max_name_bytes]u8 = undefined,
    len: u8 = 0,

    pub fn slice(self: *const Name) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Key = union(enum) {
    index: u32,
    name: Name,

    pub fn fromAscii(raw: []const u8) Error!Key {
        if (raw.len > max_name_bytes) return error.InvalidPropertyKey;
        for (raw) |byte| if (byte < 0x20 or byte > 0x7e) return error.InvalidPropertyKey;
        if (raw.len > 0 and raw.len <= 10 and (raw.len == 1 or raw[0] != '0')) {
            var all_digits = true;
            for (raw) |byte| {
                if (!std.ascii.isDigit(byte)) {
                    all_digits = false;
                    break;
                }
            }
            if (all_digits) {
                const parsed = std.fmt.parseInt(u32, raw, 10) catch null;
                if (parsed) |n| if (n != std.math.maxInt(u32)) return .{ .index = n };
            }
        }
        var name: Name = .{ .len = @intCast(raw.len) };
        @memcpy(name.bytes[0..raw.len], raw);
        return .{ .name = name };
    }

    pub fn isLength(key: Key) bool {
        return key == .name and std.mem.eql(u8, key.name.slice(), "length");
    }

    fn valid(key: Key) bool {
        return switch (key) {
            .index => |i| i != std.math.maxInt(u32),
            .name => |n| n.len <= max_name_bytes and
                (if (fromAscii(n.slice())) |canonical| canonical == .name else |_| false),
        };
    }

    fn equal(a: Key, b: Key) bool {
        return switch (a) {
            .index => |value| b == .index and b.index == value,
            .name => |value| b == .name and std.mem.eql(u8, value.slice(), b.name.slice()),
        };
    }
};

pub fn Store(comptime Value: type) type {
    return struct {
        const Self = @This();
        const Slot = struct { kind: Kind, length: u32 = 0, error_class: ?ErrorClass = null, boxed: ?Value = null };
        const Property = struct { object: u16, key: Key, value: Value };

        objects: [max_objects]Slot = undefined,
        properties: [max_properties]Property = undefined,
        object_count: u16 = 0,
        property_count: u16 = 0,
        epoch: u64 = 1,

        /// Called only by the owning VM when tracing/rebinding the live
        /// transaction. These are detached storage indices, not JS keys or
        /// host-visible handles. No mutation/removal can occur during a walk.
        pub fn valueAt(self: *Self, i: usize) ?*Value {
            if (i >= self.property_count) return null;
            return &self.properties[i].value;
        }

        pub fn create(self: *Self, type_: Kind) Error!Ref {
            if (self.object_count == max_objects) return error.ObjectLimit;
            const ref: Ref = .{ .slot = self.object_count, .epoch = self.epoch };
            self.objects[self.object_count] = .{ .kind = type_ };
            self.object_count += 1;
            return ref;
        }

        pub fn createError(self: *Self, brand: ErrorClass) Error!Ref {
            const ref = try self.create(.ordinary);
            self.objects[ref.slot].error_class = brand;
            return ref;
        }

        /// The owning VM validates primitive branding before storing this
        /// internal slot. Its value is never an ordinary mutable JS property.
        pub fn createBox(self: *Self, primitive: Value) Error!Ref {
            const ref = try self.create(.ordinary);
            self.objects[ref.slot].boxed = primitive;
            return ref;
        }

        pub fn boxedPrimitive(self: *const Self, ref: Ref) Error!?Value {
            try self.validateRef(ref);
            return self.objects[ref.slot].boxed;
        }

        pub fn errorClass(self: *const Self, ref: Ref) Error!?ErrorClass {
            try self.validateRef(ref);
            return self.objects[ref.slot].error_class;
        }

        fn validateRef(self: *const Self, ref: Ref) Error!void {
            if (ref.epoch != self.epoch or ref.slot >= self.object_count) return error.InvalidObjectRef;
        }

        pub fn kind(self: *const Self, ref: Ref) Error!Kind {
            try self.validateRef(ref);
            return self.objects[ref.slot].kind;
        }

        pub fn length(self: *const Self, ref: Ref) Error!u32 {
            if ((try self.kind(ref)) != .array) return error.InvalidArrayLength;
            return self.objects[ref.slot].length;
        }

        fn locate(self: *const Self, ref: Ref, key: Key) ?usize {
            for (self.properties[0..self.property_count], 0..) |p, i|
                if (p.object == ref.slot and p.key.equal(key)) return i;
            return null;
        }

        pub fn get(self: *const Self, ref: Ref, key: Key) Error!?Value {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            return if (self.locate(ref, key)) |i| self.properties[i].value else null;
        }

        pub fn has(self: *const Self, ref: Ref, key: Key) Error!bool {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            if (self.objects[ref.slot].kind == .array and key.isLength()) return true;
            return self.locate(ref, key) != null;
        }

        pub fn put(self: *Self, ref: Ref, key: Key, value: Value) Error!void {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            const slot = &self.objects[ref.slot];
            if (slot.kind == .array and key.isLength()) return error.InvalidArrayLength;
            if (self.locate(ref, key)) |i| {
                self.properties[i].value = value;
                return;
            }
            if (self.property_count == max_properties) return error.PropertyLimit;
            self.properties[self.property_count] = .{ .object = ref.slot, .key = key, .value = value };
            self.property_count += 1;
            if (slot.kind == .array and key == .index and key.index >= slot.length)
                slot.length = key.index + 1;
        }

        pub fn delete(self: *Self, ref: Ref, key: Key) Error!bool {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            if (self.objects[ref.slot].kind == .array and key.isLength()) return false;
            const i = self.locate(ref, key) orelse return true;
            const count: usize = self.property_count;
            std.mem.copyForwards(Property, self.properties[i .. count - 1], self.properties[i + 1 .. count]);
            self.property_count -= 1;
            return true;
        }

        pub fn setLength(self: *Self, ref: Ref, new: u32) Error!void {
            if ((try self.kind(ref)) != .array) return error.InvalidArrayLength;
            const old = self.objects[ref.slot].length;
            if (new < old) {
                var write: u16 = 0;
                for (self.properties[0..self.property_count]) |p| {
                    if (p.object == ref.slot and p.key == .index and p.key.index >= new) continue;
                    self.properties[write] = p;
                    write += 1;
                }
                self.property_count = write;
            }
            self.objects[ref.slot].length = new;
        }
    };
}

test "canonical array index keys do not confuse named leading zeros or sentinel" {
    try std.testing.expectEqual(Key{ .index = 0 }, try Key.fromAscii("0"));
    try std.testing.expectEqual(Key{ .index = 4_294_967_294 }, try Key.fromAscii("4294967294"));
    try std.testing.expect((try Key.fromAscii("4294967295")) == .name);
    try std.testing.expect((try Key.fromAscii("01")) == .name);
    try std.testing.expect((try Key.fromAscii("")) == .name);
    try std.testing.expectError(error.InvalidPropertyKey, Key.fromAscii("é"));
}

test "sparse array length, holes and explicit undefined stay distinct" {
    const Example = enum { undefined, actual };
    var heap: Store(Example) = .{};
    const a = try heap.create(.array);
    try heap.put(a, .{ .index = 20 }, .undefined);
    try heap.put(a, try Key.fromAscii("01"), .actual);
    try std.testing.expectEqual(21, try heap.length(a));
    try std.testing.expectEqual(@as(?Example, null), try heap.get(a, .{ .index = 19 }));
    try std.testing.expectEqual(@as(?Example, .undefined), try heap.get(a, .{ .index = 20 }));
    try heap.setLength(a, 3);
    try std.testing.expectEqual(3, try heap.length(a));
    try std.testing.expectEqual(@as(?Example, .actual), try heap.get(a, try Key.fromAscii("01")));
    try std.testing.expectEqual(@as(?Example, null), try heap.get(a, .{ .index = 20 }));
    try std.testing.expect(try heap.has(a, try Key.fromAscii("length")));
    try std.testing.expect(!(try heap.delete(a, try Key.fromAscii("length"))));
}

test "object identity and scratch commits do not leak writes on refusal" {
    var heap: Store(u32) = .{};
    const a = try heap.create(.ordinary);
    const b = try heap.create(.ordinary);
    try std.testing.expect(!a.identity(b));
    const name = try Key.fromAscii("color");
    try heap.put(a, name, 14);
    var scratch = heap;
    try scratch.put(a, name, 37);
    try scratch.put(b, name, 16);
    try std.testing.expectEqual(@as(?u32, 14), try heap.get(a, name));
    try std.testing.expectEqual(@as(?u32, null), try heap.get(b, name));
    heap = scratch;
    try std.testing.expectEqual(@as(?u32, 37), try heap.get(a, name));
    try std.testing.expectEqual(@as(?u32, 16), try heap.get(b, name));
    try std.testing.expectError(error.InvalidObjectRef, heap.get(.{ .slot = 0, .epoch = 2 }, name));
}

test "property overflow cannot expand an array or mutate earlier slots" {
    var heap: Store(u32) = .{};
    const a = try heap.create(.array);
    for (0..max_properties) |i| try heap.put(a, .{ .index = @intCast(i) }, @intCast(i));
    try std.testing.expectError(error.PropertyLimit, heap.put(a, .{ .index = 900 }, 10));
    try std.testing.expectEqual(max_properties, try heap.length(a));
    try std.testing.expect(try heap.delete(a, .{ .index = 4 }));
    try heap.put(a, .{ .index = 900 }, 12);
    try std.testing.expectEqual(901, try heap.length(a));
}

test "named properties are preserved across sparse max-index shortening" {
    var heap: Store(u32) = .{};
    const a = try heap.create(.array);
    try heap.put(a, .{ .index = 4_294_967_294 }, 7);
    try heap.put(a, try Key.fromAscii("4294967295"), 9);
    try std.testing.expectEqual(std.math.maxInt(u32), try heap.length(a));
    try heap.setLength(a, 0);
    try std.testing.expectEqual(@as(?u32, 9), try heap.get(a, try Key.fromAscii("4294967295")));
    try std.testing.expectEqual(@as(?u32, null), try heap.get(a, .{ .index = 4_294_967_294 }));
}

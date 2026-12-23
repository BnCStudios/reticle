//! Bounded, transaction-copyable data-property storage for the primitive VM.
//! Own data attributes and explicit prototype edges; no accessors or garbage collection.
//! An owning VM can stage a copy and publish it atomically with its bindings.
const std = @import("std");
const date_time = @import("date_time.zig");

pub const max_objects: usize = 24;
pub const max_properties: usize = 128;
pub const max_own_keys: usize = max_properties + 1;
pub const max_name_bytes: usize = 48;
pub const Error = error{ ObjectLimit, PropertyLimit, InvalidObjectRef, InvalidPropertyKey, InvalidArrayLength, PropertyNotWritable, IncompatibleDescriptor, ObjectNotExtensible, AccessorReadRequired };
pub const Ref = struct {
    slot: u16,
    epoch: u64,

    pub fn identity(a: Ref, b: Ref) bool {
        return a.slot == b.slot and a.epoch == b.epoch;
    }
};
pub const Kind = enum { ordinary, array };
pub const Prototype = union(enum) { standard, none, object: Ref };
pub const ErrorClass = enum { Error, EvalError, RangeError, ReferenceError, SyntaxError, TypeError, URIError, Test262Error, AggregateError, SuppressedError };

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
    symbol: u16,

    pub fn fromAscii(raw: []const u8) Error!Key {
        for (raw) |byte| if (byte < 0x20 or byte > 0x7e) return error.InvalidPropertyKey;
        return fromJsString(raw);
    }

    /// The caller owns validation of its canonical JS string representation.
    pub fn fromJsString(raw: []const u8) Error!Key {
        if (raw.len > max_name_bytes) return error.InvalidPropertyKey;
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
            .symbol => |id| id != 0,
            .name => |n| n.len <= max_name_bytes and
                (if (fromJsString(n.slice())) |canonical| canonical == .name else |_| false),
        };
    }

    pub fn equal(a: Key, b: Key) bool {
        return switch (a) {
            .index => |value| b == .index and b.index == value,
            .symbol => |id| b == .symbol and b.symbol == id,
            .name => |value| b == .name and std.mem.eql(u8, value.slice(), b.name.slice()),
        };
    }
};

pub fn Store(comptime Value: type) type {
    return struct {
        const Self = @This();
        pub const Methods = @import("intrinsic_table.zig").Named(Key, Value);
        const Slot = struct {
            methods: Methods = .{},
            kind: Kind,
            length: u32 = 0,
            error_class: ?ErrorClass = null,
            arguments_brand: bool = false,
            boxed: ?Value = null,
            date_value: ?date_time.Time = null,
            extensible: bool = true,
            length_writable: bool = true,
            prototype: Prototype = .standard,
            epoch: u64 = 1,
        };
        pub const Attributes = packed struct {
            writable: bool = false,
            enumerable: bool = false,
            configurable: bool = false,

            const assignment: Attributes = .{ .writable = true, .enumerable = true, .configurable = true };
        };
        pub const Descriptor = struct {
            value: Value,
            attributes: Attributes,
            accessor: bool = false,
            getter: ?Value = null,
            setter: ?Value = null,
        };
        pub const DescriptorPatch = struct {
            value: ?Value = null,
            writable: ?bool = null,
            enumerable: ?bool = null,
            configurable: ?bool = null,
            getter: ?Value = null,
            setter: ?Value = null,
        };
        const Property = struct {
            // First writes to built-ins retain their original key order.
            intrinsic_order: bool = false,
            object: u16,
            key: Key,
            value: Value,
            attributes: Attributes,
            accessor: bool = false,
            getter: ?Value = null,
            setter: ?Value = null,
        };

        objects: [max_objects]Slot = undefined,
        properties: [max_properties]Property = undefined,
        object_count: u16 = 0,
        property_count: u16 = 0,
        epoch: u64 = 1,

        /// Presents every stored value to the owning VM's root visitor.
        /// Nothing may be added or removed during the walk.
        pub fn visitValues(self: *Self, visitor: anytype) !void {
            for (self.properties[0..self.property_count]) |*property| {
                try visitor.visit(&property.value);
                if (property.getter) |*getter| try visitor.visit(getter);
                if (property.setter) |*setter| try visitor.visit(setter);
            }
            for (self.objects[0..self.object_count]) |*object|
                if (object.boxed) |*boxed| try visitor.visit(boxed);
        }

        pub fn create(self: *Self, type_: Kind) Error!Ref {
            if (self.object_count == max_objects) return error.ObjectLimit;
            const ref: Ref = .{ .slot = self.object_count, .epoch = self.epoch };
            self.objects[self.object_count] = .{ .kind = type_, .epoch = self.epoch };
            self.object_count += 1;
            return ref;
        }

        pub fn slotEpoch(self: *const Self, slot: u16) u64 {
            return self.objects[slot].epoch;
        }

        fn clearSlotProperties(self: *Self, slot: u16) void {
            var write_index: u16 = 0;
            for (self.properties[0..self.property_count]) |prop| {
                if (prop.object == slot) continue;
                self.properties[write_index] = prop;
                write_index += 1;
            }
            self.property_count = write_index;
        }

        pub fn recycle(self: *Self, slot: u16, type_: Kind) Error!Ref {
            if (slot >= self.object_count) return error.InvalidObjectRef;
            if (self.objects[slot].epoch == std.math.maxInt(u64)) return error.ObjectLimit;
            self.clearSlotProperties(slot);
            const next_epoch = self.objects[slot].epoch + 1;
            self.objects[slot] = .{ .kind = type_, .epoch = next_epoch };
            return .{ .slot = slot, .epoch = next_epoch };
        }

        pub fn invalidateSlot(self: *Self, slot: u16) void {
            if (slot >= self.object_count) return;
            self.clearSlotProperties(slot);
            if (self.objects[slot].epoch < std.math.maxInt(u64)) {
                self.objects[slot].epoch += 1;
            }
        }

        pub fn createArguments(self: *Self) Error!Ref {
            const ref = try self.create(.ordinary);
            self.objects[ref.slot].arguments_brand = true;
            return ref;
        }

        pub fn isArguments(self: *const Self, ref: Ref) Error!bool {
            try self.validateRef(ref);
            return self.objects[ref.slot].arguments_brand;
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

        /// Optional immutable named prefix for a freshly boxed prototype.
        /// Only permanent intrinsic values are valid in this static table.
        pub fn createIntrinsicBox(self: *Self, primitive: Value, comptime entries: []const Methods.Entry) Error!Ref {
            const ref = try self.createBox(primitive);
            self.objects[ref.slot].methods = Methods.init(entries);
            return ref;
        }

        pub fn createDate(self: *Self, time: date_time.Time) Error!Ref {
            const ref = try self.create(.ordinary);
            self.objects[ref.slot].date_value = time;
            return ref;
        }

        pub fn dateValue(self: *const Self, ref: Ref) Error!?date_time.Time {
            try self.validateRef(ref);
            return self.objects[ref.slot].date_value;
        }

        pub fn setDateValue(self: *Self, ref: Ref, time: date_time.Time) Error!void {
            try self.validateRef(ref);
            // Date methods validate this brand before entering user code.
            if (self.objects[ref.slot].date_value == null) return error.InvalidObjectRef;
            self.objects[ref.slot].date_value = time;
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
            if (ref.slot >= self.object_count or ref.epoch != self.objects[ref.slot].epoch) return error.InvalidObjectRef;
        }

        pub fn kind(self: *const Self, ref: Ref) Error!Kind {
            try self.validateRef(ref);
            return self.objects[ref.slot].kind;
        }

        pub fn prototype(self: *const Self, ref: Ref) Error!Prototype {
            try self.validateRef(ref);
            return self.objects[ref.slot].prototype;
        }

        /// The owner resolves the implicit realm edges before checking a cycle.
        pub fn setPrototype(self: *Self, ref: Ref, edge: Prototype) Error!void {
            try self.validateRef(ref);
            if (edge == .object) try self.validateRef(edge.object);
            self.objects[ref.slot].prototype = edge;
        }

        /// Populate the trusted own built-ins of a new prototype. This is
        /// not exposed to script as a way to skip descriptor validation.
        pub fn seedIntrinsic(self: *Self, ref: Ref, key: Key, value: Value) Error!void {
            try self.put(ref, key, value);
            self.properties[self.locate(ref, key).?].attributes.enumerable = false;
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
            const i = self.locate(ref, key) orelse {
                const methods = &self.objects[ref.slot].methods;
                const index = methods.find(key) orelse return null;
                return methods.entries[index].value;
            };
            if (self.properties[i].accessor) return error.AccessorReadRequired;
            return self.properties[i].value;
        }

        /// A bounded realm scan permits no-op virtual lookups to stay lazy.
        /// This does not establish existence on any specific receiver.
        pub fn hasStoredKey(self: *const Self, key: Key) bool {
            for (self.properties[0..self.property_count]) |property|
                if (property.key.equal(key)) return true;
            for (self.objects[0..self.object_count]) |*slot|
                if (slot.methods.find(key) != null) return true;
            return false;
        }

        pub fn has(self: *const Self, ref: Ref, key: Key) Error!bool {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            if (self.objects[ref.slot].kind == .array and key.isLength()) return true;
            return self.locate(ref, key) != null or self.objects[ref.slot].methods.find(key) != null;
        }

        pub fn put(self: *Self, ref: Ref, key: Key, value: Value) Error!void {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            const slot = &self.objects[ref.slot];
            if (slot.kind == .array and key.isLength()) return error.InvalidArrayLength;
            if (self.locate(ref, key)) |i| {
                if (self.properties[i].accessor or !self.properties[i].attributes.writable) return error.PropertyNotWritable;
                self.properties[i].value = value;
                return;
            }
            if (slot.methods.find(key)) |index| {
                if (slot.methods.frozen) return error.PropertyNotWritable;
                var prop = pristineProperty(ref, key, &slot.methods, index);
                prop.value = value;
                return self.materialize(&slot.methods, index, &prop);
            }
            if (!slot.extensible) return error.ObjectNotExtensible;
            if (slot.kind == .array and key == .index and key.index >= slot.length and !slot.length_writable)
                return error.PropertyNotWritable;
            if (self.property_count == max_properties) return error.PropertyLimit;
            self.properties[self.property_count] = .{ .object = ref.slot, .key = key, .value = value, .attributes = Attributes.assignment };
            self.property_count += 1;
            if (slot.kind == .array and key == .index and key.index >= slot.length)
                slot.length = key.index + 1;
        }

        fn pristineProperty(ref: Ref, key: Key, methods: *const Methods, index: usize) Property {
            return .{
                .object = ref.slot,
                .key = key,
                .intrinsic_order = true,
                .value = methods.entries[index].value,
                .attributes = .{ .writable = !methods.frozen, .configurable = !methods.sealed },
            };
        }

        fn materialize(self: *Self, methods: *Methods, index: usize, prop: *const Property) Error!void {
            if (self.property_count == max_properties) return error.PropertyLimit;
            self.properties[self.property_count] = prop.*;
            self.property_count += 1;
            methods.retire(index);
        }

        pub fn descriptor(self: *const Self, ref: Ref, key: Key) Error!?Descriptor {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            const i = self.locate(ref, key) orelse {
                const methods = &self.objects[ref.slot].methods;
                const index = methods.find(key) orelse return null;
                return .{
                    .value = methods.entries[index].value,
                    .attributes = .{ .writable = !methods.frozen, .configurable = !methods.sealed },
                };
            };
            const prop = &self.properties[i];
            return .{ .value = prop.value, .attributes = prop.attributes, .accessor = prop.accessor, .getter = prop.getter, .setter = prop.setter };
        }

        /// Validate and apply a bounded data or accessor property descriptor.
        /// Equality of explicitly supplied operands uses the owning VM's
        /// SameValue relation, which knows the identities of live callables.
        pub const SameOperands = struct { value: bool = false, getter: bool = false, setter: bool = false };

        pub fn defineOwnData(self: *Self, ref: Ref, key: Key, patch: DescriptorPatch, missing_value: Value, same: SameOperands) Error!void {
            const kind_ = try self.kind(ref);
            const changing_to_accessor = patch.getter != null or patch.setter != null;
            const changing_to_data = patch.value != null or patch.writable != null;
            if (!key.valid() or (kind_ == .array and key.isLength())) return error.InvalidPropertyKey;
            if (changing_to_accessor and changing_to_data) return error.IncompatibleDescriptor;
            const slot = &self.objects[ref.slot];
            if (self.locate(ref, key)) |i|
                return patchExisting(&self.properties[i], patch, missing_value, same);
            if (slot.methods.find(key)) |index| {
                var prop = pristineProperty(ref, key, &slot.methods, index);
                try patchExisting(&prop, patch, missing_value, same);
                return self.materialize(&slot.methods, index, &prop);
            }
            if (!slot.extensible) return error.ObjectNotExtensible;
            if (slot.kind == .array and key == .index and key.index >= slot.length and !slot.length_writable)
                return error.IncompatibleDescriptor;
            if (self.property_count == max_properties) return error.PropertyLimit;
            self.properties[self.property_count] = .{
                .object = ref.slot,
                .key = key,
                .value = patch.value orelse missing_value,
                .accessor = changing_to_accessor,
                .getter = patch.getter,
                .setter = patch.setter,
                .attributes = .{
                    .writable = patch.writable orelse false,
                    .enumerable = patch.enumerable orelse false,
                    .configurable = patch.configurable orelse false,
                },
            };
            self.property_count += 1;
            if (slot.kind == .array and key == .index and key.index >= slot.length)
                slot.length = key.index + 1;
        }

        fn patchExisting(current: *Property, patch: DescriptorPatch, missing_value: Value, same: SameOperands) Error!void {
            const changing_to_accessor = patch.getter != null or patch.setter != null;
            const changing_to_data = patch.value != null or patch.writable != null;
            const old = current.attributes;
            const is_accessor = if (changing_to_accessor) true else if (changing_to_data) false else current.accessor;
            if (!old.configurable) {
                if (patch.configurable == true or is_accessor != current.accessor) return error.IncompatibleDescriptor;
                if (patch.enumerable) |proposed| if (proposed != old.enumerable) return error.IncompatibleDescriptor;
                if (current.accessor) {
                    if ((patch.getter != null and !same.getter) or (patch.setter != null and !same.setter))
                        return error.IncompatibleDescriptor;
                } else if (!old.writable and (patch.writable == true or (patch.value != null and !same.value))) {
                    return error.IncompatibleDescriptor;
                }
            }
            if (is_accessor != current.accessor) {
                current.value = missing_value;
                current.getter = null;
                current.setter = null;
            }
            if (is_accessor) {
                if (patch.getter) |value| current.getter = value;
                if (patch.setter) |value| current.setter = value;
            } else if (patch.value) |value| current.value = value;
            current.attributes = .{
                .writable = if (is_accessor) false else patch.writable orelse old.writable,
                .enumerable = patch.enumerable orelse old.enumerable,
                .configurable = patch.configurable orelse old.configurable,
            };
            current.accessor = is_accessor;
        }

        pub fn extensible(self: *const Self, ref: Ref) Error!bool {
            try self.validateRef(ref);
            return self.objects[ref.slot].extensible;
        }

        pub fn preventExtensions(self: *Self, ref: Ref) Error!void {
            try self.validateRef(ref);
            self.objects[ref.slot].extensible = false;
        }

        pub fn setIntegrity(self: *Self, ref: Ref, freeze: bool) Error!void {
            try self.preventExtensions(ref);
            const methods = &self.objects[ref.slot].methods;
            methods.sealed = true;
            methods.frozen = methods.frozen or freeze;
            if (freeze and self.objects[ref.slot].kind == .array) self.objects[ref.slot].length_writable = false;
            for (self.properties[0..self.property_count]) |*p| {
                if (p.object != ref.slot) continue;
                p.attributes.configurable = false;
                if (freeze) p.attributes.writable = false;
            }
        }

        pub fn hasIntegrity(self: *const Self, ref: Ref, check_frozen: bool) Error!bool {
            if (try self.extensible(ref)) return false;
            const methods = &self.objects[ref.slot].methods;
            if (methods.pristine != 0 and (!methods.sealed or (check_frozen and !methods.frozen))) return false;
            if (check_frozen and self.objects[ref.slot].kind == .array and self.objects[ref.slot].length_writable) return false;
            for (self.properties[0..self.property_count]) |p| {
                if (p.object != ref.slot) continue;
                if (p.attributes.configurable or (check_frozen and p.attributes.writable)) return false;
            }
            return true;
        }

        /// Integer-index keys precede other strings; the latter retain property
        /// insertion order, including across writes and redefinitions.
        pub fn ownKeys(self: *const Self, ref: Ref, enumerable_only: bool, buffer: *[max_own_keys]Key) Error![]const Key {
            try self.validateRef(ref);
            var numeric: usize = 0;
            for (self.properties[0..self.property_count]) |p| {
                if (p.object != ref.slot or p.key != .index or (enumerable_only and !p.attributes.enumerable)) continue;
                var place = numeric;
                while (place > 0 and buffer[place - 1].index > p.key.index) : (place -= 1)
                    buffer[place] = buffer[place - 1];
                buffer[place] = p.key;
                numeric += 1;
            }
            var count = numeric;
            if (!enumerable_only and self.objects[ref.slot].kind == .array) {
                buffer[count] = try Key.fromAscii("length");
                count += 1;
            }
            const methods = &self.objects[ref.slot].methods;
            for (methods.entries, 0..) |entry, i| {
                if (methods.contains(i)) {
                    if (enumerable_only) continue;
                } else {
                    const stored = self.locate(ref, entry.key) orelse continue;
                    const prop = &self.properties[stored];
                    if (!prop.intrinsic_order or (enumerable_only and !prop.attributes.enumerable)) continue;
                }
                if (count == buffer.len) return error.PropertyLimit;
                buffer[count] = entry.key;
                count += 1;
            }
            for (self.properties[0..self.property_count]) |p| {
                if (p.object != ref.slot or p.intrinsic_order or p.key != .name or (enumerable_only and !p.attributes.enumerable)) continue;
                if (count == buffer.len) return error.PropertyLimit;
                buffer[count] = p.key;
                count += 1;
            }
            for (self.properties[0..self.property_count]) |p| {
                if (p.object != ref.slot or p.key != .symbol or (enumerable_only and !p.attributes.enumerable)) continue;
                if (count == buffer.len) return error.PropertyLimit;
                buffer[count] = p.key;
                count += 1;
            }
            return buffer[0..count];
        }

        pub fn delete(self: *Self, ref: Ref, key: Key) Error!bool {
            try self.validateRef(ref);
            if (!key.valid()) return error.InvalidPropertyKey;
            if (self.objects[ref.slot].kind == .array and key.isLength()) return false;
            const i = self.locate(ref, key) orelse {
                const methods = &self.objects[ref.slot].methods;
                const index = methods.find(key) orelse return true;
                if (methods.sealed) return false;
                methods.retire(index);
                return true;
            };
            if (!self.properties[i].attributes.configurable) return false;
            const count: usize = self.property_count;
            std.mem.copyForwards(Property, self.properties[i .. count - 1], self.properties[i + 1 .. count]);
            self.property_count -= 1;
            return true;
        }

        /// Older bulk mutators assume default index attributes. Their
        /// implementation must not operate on sealed/special arrays until it
        /// models exact abrupt completion and partial mutation.
        pub fn plainArrayMutation(self: *const Self, ref: Ref) Error!bool {
            if (!try self.lengthWritable(ref) or !try self.extensible(ref)) return false;
            for (self.properties[0..self.property_count]) |p| {
                if (p.object != ref.slot or p.key != .index) continue;
                if (p.accessor or !p.attributes.writable or !p.attributes.configurable) return false;
            }
            return true;
        }

        pub fn lengthWritable(self: *const Self, ref: Ref) Error!bool {
            if ((try self.kind(ref)) != .array) return error.InvalidArrayLength;
            return self.objects[ref.slot].length_writable;
        }

        fn changeLength(self: *Self, ref: Ref, new: u32) bool {
            const slot = &self.objects[ref.slot];
            if (new >= slot.length) {
                slot.length = new;
                return true;
            }
            // ArraySetLength deletes from highest index down. Find the first
            // undeletable index in O(live properties) instead of traversing
            // the full sparse length, then compact everything above it.
            var restored = new;
            for (self.properties[0..self.property_count]) |p| {
                if (p.object != ref.slot or p.key != .index or p.key.index < new or p.attributes.configurable) continue;
                restored = @max(restored, p.key.index + 1);
            }
            var write: u16 = 0;
            for (self.properties[0..self.property_count]) |p| {
                if (p.object == ref.slot and p.key == .index and p.key.index >= restored) continue;
                self.properties[write] = p;
                write += 1;
            }
            self.property_count = write;
            slot.length = restored;
            return restored == new;
        }

        pub fn defineLength(self: *Self, ref: Ref, new: ?u32, writable: ?bool) Error!void {
            if ((try self.kind(ref)) != .array) return error.InvalidArrayLength;
            const slot = &self.objects[ref.slot];
            if (!slot.length_writable and (writable == true or (new != null and new.? != slot.length)))
                return error.IncompatibleDescriptor;
            const allowed = if (new) |target| self.changeLength(ref, target) else true;
            if (writable) |flag| slot.length_writable = flag;
            if (!allowed) return error.IncompatibleDescriptor;
        }

        pub fn setLength(self: *Self, ref: Ref, new: u32) Error!void {
            if (!try self.lengthWritable(ref)) return error.PropertyNotWritable;
            if (!self.changeLength(ref, new)) return error.PropertyNotWritable;
        }
    };
}

test {
    _ = @import("intrinsic_table_test.zig");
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

test "recycled object slots reject handles from the previous occupant" {
    var store: Store(f64) = .{};
    const old = try store.create(.ordinary);
    const fresh = try store.recycle(old.slot, .ordinary);
    try std.testing.expectEqual(old.slot, fresh.slot);
    try std.testing.expectError(error.InvalidObjectRef, store.kind(old));
    try std.testing.expectEqual(Kind.ordinary, try store.kind(fresh));
}

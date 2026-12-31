const std = @import("std");
const lazy = @import("../builtins/lazy.zig");
const value = @import("../value.zig");

const JsSymbol = value.JsSymbol;
const Value = value.Value;

/// A property as searches return it, and as hosts describe theirs. Objects keep a `StoredProperty`.
pub const Property = struct {
    key: []const u8,
    val: Value = .undefined,
    /// An accessor has at least one of these. When script gave it neither, the
    /// setter is `.undefined`.
    getter: ?Value = null,
    setter: ?Value = null,
    writable: bool = true,
    enumerable: bool = true,
    configurable: bool = true,
    /// What to make for `val` when it is first read.
    lazy: ?lazy.Id = null,

    pub fn isAccessor(self: Property) bool {
        return self.getter != null or self.setter != null;
    }
};

/// The functions of an accessor. Never changed once it is made, as copies of a property share it.
pub const Accessor = struct {
    getter: ?Value = null,
    setter: ?Value = null,

    /// What an accessor has until it is made. Not memory of the heap.
    pub const unmade: Accessor = .{ .getter = .undefined, .setter = .undefined };

    /// Null when there is neither function, as for a property with a value.
    pub fn create(alloc: std.mem.Allocator, getter: ?Value, setter: ?Value) !?*const Accessor {
        if (getter == null and setter == null) return null;
        const made = try alloc.create(Accessor);
        made.* = .{ .getter = getter, .setter = setter };
        return made;
    }
};

/// A property as an object keeps it. Most have a value, so the functions of an accessor are kept
/// apart: records pay for the size of this with memory and with work for every collection.
pub const StoredProperty = struct {
    key: []const u8,
    val: Value = .undefined,
    accessor: ?*const Accessor = null,
    writable: bool = true,
    enumerable: bool = true,
    configurable: bool = true,
    /// What to make for `val` when it is first read.
    lazy: ?lazy.Id = null,

    pub fn from(alloc: std.mem.Allocator, p: Property) !StoredProperty {
        return .{
            .key = p.key,
            .val = p.val,
            .accessor = try Accessor.create(alloc, p.getter, p.setter),
            .writable = p.writable,
            .enumerable = p.enumerable,
            .configurable = p.configurable,
            .lazy = p.lazy,
        };
    }

    pub fn whole(self: *const StoredProperty) Property {
        return .{
            .key = self.key,
            .val = self.val,
            .getter = self.getter(),
            .setter = if (self.accessor) |a| a.setter else null,
            .writable = self.writable,
            .enumerable = self.enumerable,
            .configurable = self.configurable,
            .lazy = self.lazy,
        };
    }

    pub fn getter(self: *const StoredProperty) ?Value {
        return if (self.accessor) |a| a.getter else null;
    }

    pub fn isAccessor(self: *const StoredProperty) bool {
        return self.accessor != null;
    }

    /// Returns false and changes nothing if that is not allowed.
    pub fn apply(self: *StoredProperty, alloc: std.mem.Allocator, desc: PropDescriptorInput) !bool {
        var changed = self.whole();
        if (!applyDescriptorToProp(&changed, desc)) return false;
        // What says nothing of the functions leaves them as they are.
        const accessor = if (desc.isAccessor() or !changed.isAccessor()) try Accessor.create(alloc, changed.getter, changed.setter) else self.accessor;
        self.* = .{
            .key = changed.key,
            .val = changed.val,
            .accessor = accessor,
            .writable = changed.writable,
            .enumerable = changed.enumerable,
            .configurable = changed.configurable,
            .lazy = changed.lazy,
        };
        return true;
    }
};

pub const SymbolProperty = struct {
    sym: *JsSymbol,
    val: Value = .undefined,
    getter: ?Value = null,
    setter: ?Value = null,
    writable: bool = true,
    enumerable: bool = true,
    configurable: bool = true,

    pub fn isAccessor(self: SymbolProperty) bool {
        return self.getter != null or self.setter != null;
    }
};

pub const PropDescriptorInput = struct {
    has_value: bool = false,
    val: Value = .undefined,
    has_writable: bool = false,
    writable: bool = false,
    has_get: bool = false,
    getter: ?Value = null,
    has_set: bool = false,
    setter: ?Value = null,
    has_enumerable: bool = false,
    enumerable: bool = false,
    has_configurable: bool = false,
    configurable: bool = false,

    pub fn hidden(val: Value) PropDescriptorInput {
        return .{ .has_value = true, .val = val, .has_writable = true, .writable = true, .has_configurable = true, .configurable = true };
    }

    /// A property as an assignment makes it.
    pub fn assigned(val: Value) PropDescriptorInput {
        var desc = hidden(val);
        desc.has_enumerable = true;
        desc.enumerable = true;
        return desc;
    }

    pub fn constant(val: Value) PropDescriptorInput {
        return .{ .has_value = true, .val = val };
    }

    /// A property only `Object.defineProperty` can change.
    pub fn readOnly(val: Value) PropDescriptorInput {
        return .{ .has_value = true, .val = val, .has_configurable = true, .configurable = true };
    }

    pub fn isAccessor(self: PropDescriptorInput) bool {
        return self.has_get or self.has_set;
    }

    pub fn isData(self: PropDescriptorInput) bool {
        return self.has_value or self.has_writable;
    }
};

/// The result of applying `desc` to an array element, or null if that is not
/// allowed. `cur` is null for a new element.
pub fn mergeElement(cur: ?Property, key: []const u8, desc: PropDescriptorInput) ?Property {
    var p = cur orelse Property{ .key = key, .val = .undefined, .writable = false, .enumerable = false, .configurable = true };
    if (!applyDescriptorToProp(&p, desc)) return null;
    if (cur == null and !desc.has_configurable) p.configurable = false;
    return p;
}

test "a property that an object keeps stays small" {
    // Four of them fill a cell of 192 bytes.
    try std.testing.expect(@sizeOf(StoredProperty) <= 48);
}

test "copies of a stored accessor do not see what becomes of each other" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const get: Value = .{ .number = 1 };
    const set: Value = .{ .number = 2 };
    var first: StoredProperty = try .from(alloc, .{ .key = "a", .getter = get });
    const copy = first;
    try std.testing.expect(try first.apply(alloc, .{ .has_set = true, .setter = set }));
    try std.testing.expectEqual(set, first.whole().setter);
    try std.testing.expectEqual(get, first.whole().getter);
    try std.testing.expectEqual(null, copy.whole().setter);
    // Attributes alone need no memory.
    try std.testing.expect(try first.apply(std.testing.failing_allocator, .{ .has_enumerable = true, .enumerable = false }));
    // Without memory nothing changes.
    try std.testing.expectError(error.OutOfMemory, first.apply(std.testing.failing_allocator, .{ .has_get = true, .getter = set }));
    try std.testing.expectEqual(get, first.whole().getter);
}

fn sameValueOpt(a: ?Value, b: ?Value) bool {
    const undef: Value = .undefined;
    return (a orelse undef).sameValueZero(b orelse undef);
}

pub fn applyDescriptorToProp(p: *Property, desc: PropDescriptorInput) bool {
    if (!p.configurable) {
        if (desc.has_configurable and desc.configurable) return false;
        if (desc.has_enumerable and desc.enumerable != p.enumerable) return false;
        if (desc.isAccessor() != p.isAccessor() and (desc.isAccessor() or desc.isData())) return false;
        if (p.isAccessor()) {
            if (desc.has_get and !sameValueOpt(desc.getter, p.getter)) return false;
            if (desc.has_set and !sameValueOpt(desc.setter, p.setter)) return false;
            return true;
        } else {
            if (!p.writable) {
                if (desc.has_writable and desc.writable) return false;
                if (desc.has_value and !desc.val.sameValue(p.val)) return false;
                return true;
            }
        }
    }
    if (desc.isAccessor() or desc.has_value) p.lazy = null;
    if (desc.isAccessor()) {
        if (!p.isAccessor()) {
            p.val = .undefined;
            p.writable = false;
        }
        if (desc.has_get) p.getter = desc.getter;
        if (desc.has_set) p.setter = desc.setter;
        if (!p.isAccessor()) p.setter = .undefined;
    } else if (desc.isData()) {
        if (p.isAccessor()) {
            p.getter = null;
            p.setter = null;
        }
        if (desc.has_value) p.val = desc.val;
        if (desc.has_writable) p.writable = desc.writable;
    }
    if (desc.has_enumerable) p.enumerable = desc.enumerable;
    if (desc.has_configurable) p.configurable = desc.configurable;
    return true;
}

pub fn applyDescriptorToSymbolProp(p: *SymbolProperty, desc: PropDescriptorInput) bool {
    if (!p.configurable) {
        if (desc.has_configurable and desc.configurable) return false;
        if (desc.has_enumerable and desc.enumerable != p.enumerable) return false;
        if (desc.isAccessor() != p.isAccessor() and (desc.isAccessor() or desc.isData())) return false;
        if (p.isAccessor()) {
            if (desc.has_get and !sameValueOpt(desc.getter, p.getter)) return false;
            if (desc.has_set and !sameValueOpt(desc.setter, p.setter)) return false;
            return true;
        } else {
            if (!p.writable) {
                if (desc.has_writable and desc.writable) return false;
                if (desc.has_value and !desc.val.sameValue(p.val)) return false;
                return true;
            }
        }
    }
    if (desc.isAccessor()) {
        if (!p.isAccessor()) {
            p.val = .undefined;
            p.writable = false;
        }
        if (desc.has_get) p.getter = desc.getter;
        if (desc.has_set) p.setter = desc.setter;
        if (!p.isAccessor()) p.setter = .undefined;
    } else if (desc.isData()) {
        if (p.isAccessor()) {
            p.getter = null;
            p.setter = null;
        }
        if (desc.has_value) p.val = desc.val;
        if (desc.has_writable) p.writable = desc.writable;
    }
    if (desc.has_enumerable) p.enumerable = desc.enumerable;
    if (desc.has_configurable) p.configurable = desc.configurable;
    return true;
}

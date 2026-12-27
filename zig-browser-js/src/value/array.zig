const std = @import("std");
const object_mod = @import("object.zig");
const property = @import("property.zig");
const value = @import("../value.zig");

const JsObject = object_mod.JsObject;
const Property = property.Property;
const Value = value.Value;

pub const JsArray = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    props: ?*JsObject = null,
    realm: u16 = 0,
    frozen: bool = false,
    sealed: bool = false,
    extensible: bool = true,
    /// `length` cannot be written.
    length_fixed: bool = false,
    /// Null while every element is an ordinary one, as in nearly all arrays.
    sparse: ?*Sparse = null,

    pub const Sparse = struct {
        /// Which elements are missing. They read as undefined in `items`. The set
        /// can be shorter than `items`; what is after its end is there.
        holes: std.DynamicBitSetUnmanaged = .{},
        hole_count: usize = 0,
        /// Elements that are accessors or do not have the default attributes.
        special: std.AutoHashMapUnmanaged(usize, Property) = .empty,

        fn isHole(self: *const Sparse, index: usize) bool {
            return self.hole_count > 0 and index < self.holes.bit_length and self.holes.isSet(index);
        }

        /// Forget what is known about `index`.
        fn clear(self: *Sparse, index: usize) void {
            if (self.isHole(index)) {
                self.holes.unset(index);
                self.hole_count -= 1;
            }
            _ = self.special.remove(index);
        }
    };

    /// The element at `index` now, or null if it is missing or an accessor. Script
    /// can change the array whenever it runs, so loops that call script re-read
    /// through this.
    pub fn at(self: *const JsArray, index: usize) ?Value {
        if (index >= self.items.items.len) return null;
        if (self.sparse) |s| {
            if (s.isHole(index)) return null;
            if (s.special.get(index)) |p| if (p.isAccessor()) return null;
        }
        return self.items.items[index];
    }

    pub fn isHole(self: *const JsArray, index: usize) bool {
        return if (self.sparse) |s| s.isHole(index) else false;
    }

    pub fn specialAt(self: *const JsArray, index: usize) ?*Property {
        return if (self.sparse) |s| s.special.getPtr(index) else null;
    }

    /// Whether every element is an ordinary one.
    pub fn isDense(self: *const JsArray) bool {
        const s = self.sparse orelse return true;
        return s.hole_count == 0 and s.special.count() == 0;
    }

    fn ensureSparse(self: *JsArray, alloc: std.mem.Allocator) !*Sparse {
        if (self.sparse == null) {
            self.sparse = try alloc.create(Sparse);
            self.sparse.?.* = .{};
        }
        return self.sparse.?;
    }

    /// Make the array longer. The new elements are missing.
    pub fn grow(self: *JsArray, alloc: std.mem.Allocator, len: usize) !void {
        const old = self.items.items.len;
        if (len == old) return;
        const s = try self.ensureSparse(alloc);
        if (s.hole_count == 0) s.holes.unsetAll();
        if (s.holes.bit_length < len) try s.holes.resize(alloc, len, false);
        try self.items.appendNTimes(alloc, .undefined, len - old);
        s.holes.setRangeValue(.{ .start = old, .end = len }, true);
        s.hole_count += len - old;
    }

    /// Remove the elements from `len` on.
    pub fn truncate(self: *JsArray, len: usize) void {
        if (!self.isDense()) for (len..self.items.items.len) |i| self.sparse.?.clear(i);
        self.items.items.len = len;
    }

    /// Make element `index`, which is below the length, an ordinary one.
    pub fn put(self: *JsArray, index: usize, val: Value) void {
        if (self.sparse) |s| s.clear(index);
        self.items.items[index] = val;
    }

    /// Make element `index` one with these attributes.
    pub fn putSpecial(self: *JsArray, alloc: std.mem.Allocator, index: usize, prop: Property) !void {
        const s = try self.ensureSparse(alloc);
        try s.special.ensureUnusedCapacity(alloc, 1);
        s.clear(index);
        s.special.putAssumeCapacity(index, prop);
        self.items.items[index] = prop.val;
    }

    pub fn remove(self: *JsArray, alloc: std.mem.Allocator, index: usize) !void {
        const s = try self.ensureSparse(alloc);
        if (s.hole_count == 0) s.holes.unsetAll();
        if (s.holes.bit_length <= index) try s.holes.resize(alloc, self.items.items.len, false);
        self.put(index, .undefined);
        s.holes.set(index);
        s.hole_count += 1;
    }

    /// Whether no element can be changed at all, or none can be removed.
    pub fn isLocked(self: *const JsArray, what: enum { frozen, sealed }) bool {
        if (self.frozen or (self.sealed and what == .sealed)) return true;
        if (self.extensible or (what == .frozen and !self.length_fixed)) return false;
        const s = self.sparse orelse return self.items.items.len == 0;
        if (s.special.count() + s.hole_count < self.items.items.len) return false;
        var it = s.special.valueIterator();
        while (it.next()) |p| {
            if (p.configurable or (what == .frozen and p.writable)) return false;
        }
        return true;
    }
};

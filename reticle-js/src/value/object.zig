const std = @import("std");
const internal_mod = @import("internal.zig");
const key_index = @import("key_index.zig");
const lazy = @import("../builtins/lazy.zig");
const property = @import("property.zig");
const value = @import("../value.zig");

const JsSymbol = value.JsSymbol;
const Accessor = property.Accessor;
const PropDescriptorInput = property.PropDescriptorInput;
const Property = property.Property;
const StoredProperty = property.StoredProperty;
const SymbolProperty = property.SymbolProperty;
const Value = value.Value;

/// The state of an Array Iterator.
pub const ArrayIterState = struct {
    pub const What = enum { keys, values, entries };

    /// An object with a length.
    source: Value,
    what: What,
    index: usize = 0,
    done: bool = false,
};

/// How many objects a search along prototypes looks at.
const max_proto_depth = 64;

/// Searches of a few short keys are not counted. How many of them a chain makes
/// is bounded by `max_proto_depth`.
fn isLongSearch(items: []const StoredProperty, key: []const u8) bool {
    return items.len > key_index.min_length or key.len > 64;
}

/// `std.mem.eql` that tells most keys apart without a call.
pub inline fn sameKey(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    if (a.ptr == b.ptr or a.len == 0) return true;
    if (a[0] != b[0]) return false;
    return switch (a.len) {
        1 => true,
        2 => a[1] == b[1],
        3 => std.mem.eql(u8, a[1..3], b[1..3]),
        4, 5 => std.mem.eql(u8, a[a.len - 4 ..][0..4], b[b.len - 4 ..][0..4]),
        else => std.mem.eql(u8, a[1..], b[1..]),
    };
}

pub const JsObject = struct {
    props: std.ArrayListUnmanaged(StoredProperty) = .empty,
    symbol_props: std.ArrayListUnmanaged(SymbolProperty) = .empty,
    proto: ?*JsObject = null,
    /// What few objects need. Kept apart, as every plain object pays for its size.
    rare: ?*Rare = null,
    /// An `arguments` object.
    is_arguments: bool = false,
    /// Whether a key that starts with a digit was ever added.
    has_index: bool = false,
    /// Whether a value of a property was ever left to be made later.
    has_lazy: bool = false,
    frozen: bool = false,
    sealed: bool = false,
    extensible: bool = true,
    /// The number of the realm it was made in: `realm.zig`.
    realm: u16 = 0,

    pub const Rare = struct {
        /// Private fields, methods and accessors, keyed by private name.
        privates: std.ArrayListUnmanaged(SymbolProperty) = .empty,
        /// The primitive held by a wrapper object such as `Object(1n)`.
        primitive: ?Value = null,
        /// Set when this holds the own properties of another kind of value: that value.
        owner: ?Value = null,
        /// Set in Array Iterators.
        array_iter: ?*ArrayIterState = null,
        /// Set in objects of a built-in that keeps state in them.
        internal: ?internal_mod.Internal = null,
        /// Set when there are many properties.
        index: ?key_index.KeyIndex = null,
    };

    /// The part to change; made when the object has none yet.
    pub fn ensureRare(self: *JsObject, alloc: std.mem.Allocator) !*Rare {
        if (self.rare == null) {
            self.rare = try alloc.create(Rare);
            self.rare.?.* = .{};
        }
        return self.rare.?;
    }

    pub fn primitive(self: *const JsObject) ?Value {
        return if (self.rare) |x| x.primitive else null;
    }

    /// The value whose properties this holds, when that is not a plain object. It
    /// can have others, such as the elements of an array.
    pub fn owner(self: *const JsObject) ?Value {
        return if (self.rare) |x| x.owner else null;
    }

    pub fn arrayIter(self: *const JsObject) ?*ArrayIterState {
        return if (self.rare) |x| x.array_iter else null;
    }

    /// Add a property that is not there yet. The object keeps the key.
    pub fn append(self: *JsObject, alloc: std.mem.Allocator, prop: StoredProperty) !void {
        if (prop.key.len > 0 and prop.key[0] >= '0' and prop.key[0] <= '9') self.has_index = true;
        if (self.props.items.len < self.props.capacity and self.props.items.len < key_index.min_length) {
            self.props.appendAssumeCapacity(prop);
            return;
        }
        try self.props.append(alloc, prop);
        self.updateIndex(alloc);
    }

    pub const max_data_properties = key_index.min_length;

    /// Small records whose string properties can be read in place, in key order.
    /// The caller must finish reading before any script can run.
    pub fn dataProperties(self: *const JsObject) ?[]const StoredProperty {
        if (self.rare != null or self.has_index or self.has_lazy or self.is_arguments or
            self.props.items.len > max_data_properties) return null;
        for (self.props.items) |*p| {
            if (p.isAccessor() or p.lazy != null or (p.key.len != 0 and std.ascii.isDigit(p.key[0]))) return null;
        }
        return self.props.items;
    }

    /// To be called when properties were added to `props` itself. Without memory for the
    /// index each property is looked at.
    pub fn updateIndex(self: *JsObject, alloc: std.mem.Allocator) void {
        if (self.props.items.len <= key_index.min_length) return;
        const rare = self.ensureRare(alloc) catch return;
        if (rare.index == null) rare.index = .{};
        rare.index.?.extend(alloc, self.props.items) catch {};
    }

    /// Put properties that are not there yet before the one at `at`.
    pub fn insert(self: *JsObject, alloc: std.mem.Allocator, at: usize, props: []const StoredProperty) !void {
        try self.props.ensureUnusedCapacity(alloc, props.len);
        if (self.rare) |rare| if (rare.index) |*index| index.insert(alloc, at, props) catch {
            index.deinit(alloc);
            rare.index = null;
        };
        self.props.insertSlice(alloc, at, props) catch unreachable;
        self.updateIndex(alloc);
    }

    /// How many keys a search for one looks at.
    pub fn searchLength(self: *const JsObject) usize {
        return if (self.wholeIndex() == null) self.props.items.len else 1;
    }

    inline fn wholeIndex(self: *const JsObject) ?*key_index.KeyIndex {
        if (self.props.items.len <= key_index.min_length) return null;
        const index = if ((self.rare orelse return null).index) |*index| index else return null;
        return if (index.hashes.items.len == self.props.items.len) index else null;
    }

    /// Where the own property `key` is. Adds the pieces of keys it compared to
    /// `compared`, if that was a long search.
    inline fn placeOf(self: *const JsObject, key: []const u8, compared: *usize) ?usize {
        const items = self.props.items;
        if (items.len > key_index.min_length) if (self.wholeIndex()) |index| return index.find(items, key, compared);
        for (items, 0..) |*p, i| {
            if (sameKey(p.key, key)) {
                if (isLongSearch(items, key)) compared.* +|= (i + 1) *| key_index.piecesOf(key);
                return i;
            }
        }
        if (isLongSearch(items, key)) compared.* +|= items.len *| key_index.piecesOf(key);
        return null;
    }

    fn findOwn(self: *JsObject, key: []const u8) ?*StoredProperty {
        return if (self.placeUncounted(key)) |i| &self.props.items[i] else null;
    }

    fn placeUncounted(self: *JsObject, key: []const u8) ?usize {
        var compared: usize = 0;
        const place = self.placeOf(key, &compared);
        // A later search that is charged pays for it.
        if (self.wholeIndex()) |index| index.work +|= compared;
        return place;
    }

    /// The property an array inherits for the index `key`, without a search when
    /// there cannot be one.
    pub fn getIndexProp(self: *const JsObject, key: []const u8, compared: *usize) ?Property {
        var cur: ?*const JsObject = self;
        for (0..max_proto_depth) |_| {
            const o = cur orelse break;
            if (o.has_index) return self.search(key, compared);
            cur = o.proto;
        }
        return null;
    }

    /// Whether this or an object it inherits from has the index `i`, and how many
    /// objects and keys it took to tell.
    pub fn findIndex(self: *const JsObject, i: usize) struct { exists: bool, searched: usize, compared: usize = 0 } {
        var cur: ?*const JsObject = self;
        for (0..max_proto_depth) |searched| {
            const o = cur orelse return .{ .exists = false, .searched = searched };
            // What that has is not all in its properties, so it may.
            if (o.owner() != null) return .{ .exists = true, .searched = searched };
            if (o.has_index) {
                var buf: [20]u8 = undefined;
                const key = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                var compared: usize = 0;
                return .{ .exists = self.search(key, &compared) != null, .searched = max_proto_depth, .compared = compared };
            }
            cur = o.proto;
        }
        return .{ .exists = false, .searched = max_proto_depth };
    }

    pub fn asValue(self: *JsObject) Value {
        return self.owner() orelse .{ .object = self };
    }

    pub fn freeze(self: *JsObject) void {
        self.frozen = true;
        self.sealed = true;
        self.extensible = false;
        for (self.props.items) |*p| {
            p.configurable = false;
            if (!p.isAccessor()) p.writable = false;
        }
        for (self.symbol_props.items) |*p| {
            p.configurable = false;
            if (!p.isAccessor()) p.writable = false;
        }
    }

    pub fn seal(self: *JsObject) void {
        self.sealed = true;
        self.extensible = false;
        for (self.props.items) |*p| {
            p.configurable = false;
        }
        for (self.symbol_props.items) |*p| {
            p.configurable = false;
        }
    }

    pub fn isSealed(self: *const JsObject) bool {
        if (self.sealed or self.frozen) return true;
        if (self.extensible) return false;
        for (self.props.items) |p| {
            if (p.configurable) return false;
        }
        for (self.symbol_props.items) |p| {
            if (p.configurable) return false;
        }
        return true;
    }

    pub fn isFrozen(self: *const JsObject) bool {
        if (self.frozen) return true;
        if (self.extensible) return false;
        for (self.props.items) |p| {
            if (p.configurable) return false;
            if (!p.isAccessor() and p.writable) return false;
        }
        for (self.symbol_props.items) |p| {
            if (p.configurable) return false;
            if (!p.isAccessor() and p.writable) return false;
        }
        return true;
    }

    pub fn defineProperty(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, desc: PropDescriptorInput) !bool {
        if (self.findOwn(key)) |p| return try p.apply(alloc, desc);
        if (!self.extensible or self.frozen or self.sealed) return false;
        const k = try alloc.dupe(u8, key);
        var prop = Property{
            .key = k,
            .val = if (desc.isAccessor()) .undefined else if (desc.has_value) desc.val else .undefined,
            .getter = if (desc.has_get) desc.getter else null,
            .setter = if (desc.has_set and desc.setter != null) desc.setter else if (desc.isAccessor() and desc.getter == null) .undefined else null,
            .writable = if (desc.isAccessor()) false else if (desc.has_writable) desc.writable else false,
            .enumerable = if (desc.has_enumerable) desc.enumerable else false,
            .configurable = if (desc.has_configurable) desc.configurable else false,
        };
        if (self.frozen) {
            prop.configurable = false;
            prop.writable = false;
        }
        try self.append(alloc, try .from(alloc, prop));
        return true;
    }

    /// Define a property as built-in objects have them: writable and configurable
    /// but not enumerable.
    pub fn defineHidden(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, val: Value) !void {
        _ = try self.defineProperty(alloc, key, .hidden(val));
    }

    pub fn defineSymbolProperty(self: *JsObject, alloc: std.mem.Allocator, sym: *JsSymbol, desc: PropDescriptorInput) !bool {
        for (self.symbol_props.items) |*p| {
            if (p.sym.id == sym.id) {
                return property.applyDescriptorToSymbolProp(p, desc);
            }
        }
        if (!self.extensible or self.frozen or self.sealed) return false;
        const prop = SymbolProperty{
            .sym = sym,
            .val = if (desc.isAccessor()) .undefined else if (desc.has_value) desc.val else .undefined,
            .getter = if (desc.has_get) desc.getter else null,
            .setter = if (desc.has_set and desc.setter != null) desc.setter else if (desc.isAccessor() and desc.getter == null) .undefined else null,
            .writable = if (desc.isAccessor()) false else if (desc.has_writable) desc.writable else false,
            .enumerable = if (desc.has_enumerable) desc.enumerable else false,
            .configurable = if (desc.has_configurable) desc.configurable else false,
        };
        try self.symbol_props.append(alloc, prop);
        return true;
    }

    pub fn getOwnProp(self: *const JsObject, key: []const u8) ?Property {
        var compared: usize = 0;
        const found = self.searchOwn(key, &compared);
        std.debug.assert(found == null or found.?.lazy == null);
        return found;
    }

    pub fn getProp(self: *const JsObject, key: []const u8) ?Property {
        var compared: usize = 0;
        const found = self.search(key, &compared);
        std.debug.assert(found == null or found.?.lazy == null);
        return found;
    }

    /// `getOwnProp` that adds the pieces of keys it compared to `compared`, if that
    /// was a long search.
    pub fn searchOwn(self: *const JsObject, key: []const u8, compared: *usize) ?Property {
        return if (self.locate(key, compared)) |p| p.whole() else null;
    }

    /// `searchOwn` that says where the property is.
    pub inline fn locate(self: *const JsObject, key: []const u8, compared: *usize) ?*const StoredProperty {
        return if (self.placeOf(key, compared)) |i| &self.props.items[i] else null;
    }

    /// Leave the value of the own property `key` to be made later.
    pub fn setLazy(self: *JsObject, key: []const u8, id: lazy.Id) void {
        var compared: usize = 0;
        @constCast(self.locate(key, &compared).?).lazy = id;
        self.has_lazy = true;
    }

    /// Add an accessor of the embedder that is made when it is first used.
    pub fn appendLazyAccessor(self: *JsObject, alloc: std.mem.Allocator, key: []const u8) !void {
        try self.append(alloc, .{ .key = key, .accessor = &Accessor.unmade, .writable = false, .lazy = .host_accessor });
        self.has_lazy = true;
    }

    /// The first object with the property `key`, which this one has or inherits.
    pub fn holderOf(self: *const JsObject, key: []const u8) *const JsObject {
        var compared: usize = 0;
        var cur = self;
        while (cur.locate(key, &compared) == null) cur = cur.proto.?;
        return cur;
    }

    /// Put a value or an accessor where the search for `key` finds one that was not made yet.
    pub fn fillLazy(self: *const JsObject, alloc: std.mem.Allocator, key: []const u8, val: Value, getter: ?Value, setter: ?Value) !Property {
        var compared: usize = 0;
        const p = @constCast(self.holderOf(key).locate(key, &compared).?);
        std.debug.assert(p.lazy != null);
        p.accessor = try Accessor.create(alloc, getter, setter);
        p.val = val;
        p.lazy = null;
        return p.whole();
    }

    /// `getProp` that counts like `searchOwn`.
    pub fn search(self: *const JsObject, key: []const u8, compared: *usize) ?Property {
        var cur: ?*const JsObject = self;
        var depth: usize = 0;
        while (cur) |obj| : (depth += 1) {
            if (depth >= max_proto_depth) break;
            if (obj.locate(key, compared)) |p| return p.whole();
            cur = obj.proto;
        }
        return null;
    }

    /// The own property `key`, which was at `index` when its key was listed.
    pub fn searchOwnNear(self: *const JsObject, index: usize, key: []const u8, compared: *usize) ?Property {
        if (index < self.props.items.len) {
            const p = &self.props.items[index];
            if (p.key.ptr == key.ptr or std.mem.eql(u8, p.key, key)) return p.whole();
        }
        return self.searchOwn(key, compared);
    }

    pub fn getOwn(self: *const JsObject, key: []const u8) ?Value {
        if (self.getOwnProp(key)) |p| return p.val;
        return null;
    }

    pub fn get(self: *const JsObject, key: []const u8) ?Value {
        if (self.getProp(key)) |p| return p.val;
        return null;
    }

    /// Change what `locate` found if that holds a value and can be written. Returns
    /// false for any other, which needs a closer look.
    pub fn replace(self: *JsObject, found: *const StoredProperty, val: Value) bool {
        if (self.frozen or !found.writable or found.isAccessor()) return false;
        const p = @constCast(found);
        p.val = val;
        p.lazy = null;
        return true;
    }

    pub fn setChecked(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, val: Value) !bool {
        if (self.frozen) return false;
        if (self.findOwn(key)) |p| {
            if (!p.writable) return false;
            p.val = val;
            p.lazy = null;
            p.accessor = null;
            return true;
        }
        if (!self.extensible or self.sealed) return false;
        const k = try alloc.dupe(u8, key);
        try self.append(alloc, .{ .key = k, .val = val });
        return true;
    }

    pub fn set(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, val: Value) !void {
        _ = try self.setChecked(alloc, key, val);
    }

    pub fn setGetter(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, getter_fn: Value) !void {
        if (self.frozen) return;
        if (self.findOwn(key)) |p| {
            p.accessor = try Accessor.create(alloc, getter_fn, if (p.accessor) |a| a.setter else null);
            p.val = .undefined;
            p.lazy = null;
            return;
        }
        const k = try alloc.dupe(u8, key);
        try self.append(alloc, .{ .key = k, .accessor = try Accessor.create(alloc, getter_fn, null) });
    }

    pub fn setSetter(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, setter_fn: Value) !void {
        if (self.frozen) return;
        if (self.findOwn(key)) |p| {
            p.accessor = try Accessor.create(alloc, p.getter(), setter_fn);
            p.val = .undefined;
            p.lazy = null;
            return;
        }
        const k = try alloc.dupe(u8, key);
        try self.append(alloc, .{ .key = k, .accessor = try Accessor.create(alloc, null, setter_fn) });
    }

    pub fn delete(self: *JsObject, key: []const u8) bool {
        const i = self.placeUncounted(key) orelse return true;
        if (!self.props.items[i].configurable or self.frozen or self.sealed) return false;
        if (self.rare) |rare| if (rare.index) |*index| index.remove(i);
        _ = self.props.orderedRemove(i);
        return true;
    }

    pub fn getOwnSymbolProp(self: *const JsObject, sym: *const JsSymbol) ?SymbolProperty {
        var compared: usize = 0;
        return self.searchOwnSymbol(sym, &compared);
    }

    pub fn getSymbolProp(self: *const JsObject, sym: *const JsSymbol) ?SymbolProperty {
        var compared: usize = 0;
        return self.searchSymbol(sym, &compared);
    }

    pub fn searchOwnSymbol(self: *const JsObject, sym: *const JsSymbol, compared: *usize) ?SymbolProperty {
        return if (self.locateSymbol(sym, compared)) |p| p.* else null;
    }

    pub inline fn locateSymbol(self: *const JsObject, sym: *const JsSymbol, compared: *usize) ?*const SymbolProperty {
        for (self.symbol_props.items, 1..) |*p, n| {
            if (p.sym.id == sym.id) {
                compared.* += n;
                return p;
            }
        }
        compared.* += self.symbol_props.items.len;
        return null;
    }

    pub fn searchSymbol(self: *const JsObject, sym: *const JsSymbol, compared: *usize) ?SymbolProperty {
        var cur: ?*const JsObject = self;
        var depth: usize = 0;
        while (cur) |obj| : (depth += 1) {
            if (depth >= max_proto_depth) break;
            if (obj.searchOwnSymbol(sym, compared)) |p| return p;
            cur = obj.proto;
        }
        return null;
    }

    pub fn getSymbol(self: *const JsObject, sym: *const JsSymbol) ?Value {
        if (self.getSymbolProp(sym)) |p| return p.val;
        return null;
    }

    pub fn setSymbolChecked(self: *JsObject, alloc: std.mem.Allocator, sym: *JsSymbol, val: Value) !bool {
        if (self.frozen) return false;
        for (self.symbol_props.items) |*p| {
            if (p.sym.id == sym.id) {
                if (!p.writable) return false;
                p.val = val;
                p.getter = null;
                p.setter = null;
                return true;
            }
        }
        if (!self.extensible or self.sealed) return false;
        try self.symbol_props.append(alloc, .{ .sym = sym, .val = val });
        return true;
    }

    pub fn setSymbol(self: *JsObject, alloc: std.mem.Allocator, sym: *JsSymbol, val: Value) !void {
        _ = try self.setSymbolChecked(alloc, sym, val);
    }

    pub fn setSymbolGetter(self: *JsObject, alloc: std.mem.Allocator, sym: *JsSymbol, getter_fn: Value) !void {
        if (self.frozen) return;
        for (self.symbol_props.items) |*p| {
            if (p.sym.id == sym.id) {
                p.getter = getter_fn;
                p.val = .undefined;
                return;
            }
        }
        try self.symbol_props.append(alloc, .{ .sym = sym, .val = .undefined, .getter = getter_fn });
    }

    pub fn setSymbolSetter(self: *JsObject, alloc: std.mem.Allocator, sym: *JsSymbol, setter_fn: Value) !void {
        if (self.frozen) return;
        for (self.symbol_props.items) |*p| {
            if (p.sym.id == sym.id) {
                p.setter = setter_fn;
                p.val = .undefined;
                return;
            }
        }
        try self.symbol_props.append(alloc, .{ .sym = sym, .val = .undefined, .setter = setter_fn });
    }

    pub fn deleteSymbol(self: *JsObject, sym: *const JsSymbol) bool {
        for (self.symbol_props.items, 0..) |p, i| {
            if (p.sym.id == sym.id) {
                if (!p.configurable or self.frozen or self.sealed) return false;
                _ = self.symbol_props.orderedRemove(i);
                return true;
            }
        }
        return true;
    }
};

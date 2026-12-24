//! Tagged JavaScript values, lexical environments, heap objects, and budgets.

const std = @import("std");
const regexp = @import("regexp.zig");
pub const numbers = @import("numbers.zig");
const url = @import("url.zig");
pub const bigint = @import("bigint.zig");
pub const JsBigInt = bigint.JsBigInt;

pub const HeapLimits = struct {
    max_heap_objects: usize = 50_000,
    /// All memory of the heap, which includes the elements of arrays. Checked when
    /// an object is made, so one large allocation can pass it.
    max_heap_bytes: usize = 1024 * 1024 * 1024,
    max_string_bytes: usize = 8 * 1024 * 1024,
    max_array_buffer_bytes: usize = 16 * 1024 * 1024,
    max_single_array_buffer_bytes: usize = 4 * 1024 * 1024,
    max_bigint_limbs: usize = bigint.default_max_limbs,
};

pub const HeapError = error{
    OutOfMemory,
    HeapLimitExceeded,
    StringLimitExceeded,
    ArrayBufferLimitExceeded,
};

pub const Value = union(enum) {
    undefined,
    null_val,
    bool_val: bool,
    number: f64,
    bigint: *JsBigInt,
    string: *JsString,
    symbol: *JsSymbol,
    object: *JsObject,
    array: *JsArray,
    function: *JsFunction,
    native_fn: *JsNativeFn,
    map: *JsMap,
    set: *JsSet,
    promise: *JsPromise,
    regexp: *JsRegExp,
    url: *JsUrl,
    url_search_params: *JsUrlSearchParams,
    array_buffer: *JsArrayBuffer,
    data_view: *JsDataView,
    typed_array: *JsTypedArray,
    text_encoder: *JsTextEncoder,
    text_decoder: *JsTextDecoder,
    weak_map: *JsWeakMap,
    weak_set: *JsWeakSet,
    proxy: *JsProxy,
    generator: *JsGenerator,
    async_generator: *JsAsyncGenerator,
    err: *JsError,

    pub fn isTruthy(self: Value) bool {
        return switch (self) {
            .undefined, .null_val => false,
            .bool_val => |b| b,
            .number => |n| n != 0.0 and !std.math.isNan(n),
            .bigint => |b| !b.isZero(),
            .string => |s| s.bytes.len > 0,
            else => true,
        };
    }

    pub fn isNullish(self: Value) bool {
        return self == .undefined or self == .null_val;
    }

    pub fn isObjectLike(self: Value) bool {
        return switch (self) {
            .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => false,
            else => true,
        };
    }

    pub fn isCallable(self: Value) bool {
        var cur = self;
        var depth: usize = 0;
        while (depth < 32) : (depth += 1) {
            switch (cur) {
                .function, .native_fn => return true,
                .proxy => |pr| {
                    cur = pr.target;
                },
                else => return false,
            }
        }
        return false;
    }

    pub fn isConstructor(self: Value) bool {
        var cur = self;
        for (0..32) |_| {
            switch (cur) {
                .function => |f| return !f.is_arrow and !f.is_async and !f.is_generator and !f.is_method,
                .native_fn => |nf| return nf.is_constructor,
                .proxy => |pr| cur = pr.target,
                else => return false,
            }
        }
        return false;
    }

    pub fn typeOf(self: Value) []const u8 {
        return switch (self) {
            .undefined => "undefined",
            .null_val => "object",
            .bool_val => "boolean",
            .number => "number",
            .bigint => "bigint",
            .string => "string",
            .symbol => "symbol",
            .function, .native_fn => "function",
            .proxy => if (self.isCallable()) "function" else "object",
            else => "object",
        };
    }

    pub fn toNumber(self: Value) f64 {
        return switch (self) {
            .undefined => std.math.nan(f64),
            .null_val => 0.0,
            .bool_val => |b| if (b) 1.0 else 0.0,
            .number => |n| n,
            .string => |s| numbers.parse(s.bytes),
            else => std.math.nan(f64),
        };
    }

    pub fn toInt32(self: Value) i32 {
        const n = self.toNumber();
        if (std.math.isNan(n) or std.math.isInf(n) or n == 0.0) return 0;
        const trunc_val = @trunc(n);
        const mod = @mod(trunc_val, 4294967296.0);
        const u: u32 = @intFromFloat(mod);
        return @bitCast(u);
    }

    pub fn toUint8Clamped(self: Value) u8 {
        const n = self.toNumber();
        if (std.math.isNan(n) or n <= 0.0) return 0;
        if (n >= 255.0) return 255;
        const f = @floor(n);
        const diff = n - f;
        if (diff < 0.5) return @intFromFloat(f);
        if (diff > 0.5) return @intFromFloat(f + 1.0);
        // Round half to even per ES spec.
        const fi: u8 = @intFromFloat(f);
        return if ((fi & 1) == 1) fi + 1 else fi;
    }

    pub fn strictEquals(a: Value, b: Value) bool {
        const ta = std.meta.activeTag(a);
        const tb = std.meta.activeTag(b);
        if (ta != tb) return false;
        return switch (a) {
            .undefined, .null_val => true,
            .bool_val => |va| va == b.bool_val,
            .number => |va| va == b.number,
            .bigint => |va| bigint.eql(va, b.bigint),
            .string => |va| std.mem.eql(u8, va.bytes, b.string.bytes),
            .symbol => |va| va.id == b.symbol.id,
            .object => |va| va == b.object,
            .array => |va| va == b.array,
            .function => |va| va == b.function,
            .native_fn => |va| va == b.native_fn,
            .map => |va| va == b.map,
            .set => |va| va == b.set,
            .promise => |va| va == b.promise,
            .regexp => |va| va == b.regexp,
            .url => |va| va == b.url,
            .url_search_params => |va| va == b.url_search_params,
            .array_buffer => |va| va == b.array_buffer,
            .data_view => |va| va == b.data_view,
            .typed_array => |va| va == b.typed_array,
            .text_encoder => |va| va == b.text_encoder,
            .text_decoder => |va| va == b.text_decoder,
            .weak_map => |va| va == b.weak_map,
            .weak_set => |va| va == b.weak_set,
            .proxy => |va| va == b.proxy,
            .generator => |va| va == b.generator,
            .async_generator => |va| va == b.async_generator,
            .err => |va| va == b.err,
        };
    }

    pub fn sameValueZero(a: Value, b: Value) bool {
        if (a == .number and b == .number and std.math.isNan(a.number) and std.math.isNan(b.number)) {
            return true;
        }
        return strictEquals(a, b);
    }

    pub fn looseEquals(a: Value, b: Value) bool {
        if (std.meta.activeTag(a) == std.meta.activeTag(b)) return strictEquals(a, b);
        if (a.isNullish() and b.isNullish()) return true;
        if (a == .symbol or b == .symbol) return false;
        if ((a == .number and b == .string) or (a == .string and b == .number)) {
            return a.toNumber() == b.toNumber();
        }
        if (a == .bool_val or b == .bool_val) {
            return a.toNumber() == b.toNumber();
        }
        return false;
    }

    pub fn formatAlloc(self: Value, allocator: std.mem.Allocator) ![]u8 {
        return switch (self) {
            .undefined => try allocator.dupe(u8, "undefined"),
            .null_val => try allocator.dupe(u8, "null"),
            .bool_val => |b| try allocator.dupe(u8, if (b) "true" else "false"),
            .number => |n| formatNumberAlloc(allocator, n),
            .bigint => |b| bigint.toString(allocator, allocator, b, 10) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => try allocator.dupe(u8, "0"),
            },
            .string => |s| try allocator.dupe(u8, s.bytes),
            .symbol => |sym| try sym.formatAlloc(allocator),
            .array => |arr| blk: {
                var out: std.ArrayListUnmanaged(u8) = .empty;
                errdefer out.deinit(allocator);
                var left: usize = max_format_elements;
                try formatArray(arr, allocator, &out, 0, &left);
                break :blk try out.toOwnedSlice(allocator);
            },
            .typed_array => |ta| blk: {
                var out: std.ArrayListUnmanaged(u8) = .empty;
                errdefer out.deinit(allocator);
                for (0..ta.len()) |i| {
                    if (i > 0) try out.append(allocator, ',');
                    const part = try ta.kind.formatAlloc(allocator, ta.at(i).?);
                    defer allocator.free(part);
                    try out.appendSlice(allocator, part);
                }
                break :blk try out.toOwnedSlice(allocator);
            },
            .err => |e| try std.fmt.allocPrint(allocator, "{s}: {s}", .{ e.name, e.message }),
            .function => try allocator.dupe(u8, "[Function]"),
            .native_fn => try allocator.dupe(u8, "[NativeFunction]"),
            .map => try allocator.dupe(u8, "[object Map]"),
            .set => try allocator.dupe(u8, "[object Set]"),
            .promise => try allocator.dupe(u8, "[object Promise]"),
            .regexp => |r| try std.fmt.allocPrint(allocator, "/{s}/{s}", .{ r.source, r.flags_str }),
            .url => |u| try u.formatHrefAlloc(allocator),
            .url_search_params => |p| try p.formatAlloc(allocator),
            .array_buffer => try allocator.dupe(u8, "[object ArrayBuffer]"),
            .data_view => try allocator.dupe(u8, "[object DataView]"),
            .text_encoder => try allocator.dupe(u8, "[object TextEncoder]"),
            .text_decoder => try allocator.dupe(u8, "[object TextDecoder]"),
            .weak_map => try allocator.dupe(u8, "[object WeakMap]"),
            .weak_set => try allocator.dupe(u8, "[object WeakSet]"),
            .proxy => try allocator.dupe(u8, "[object Object]"),
            .generator => try allocator.dupe(u8, "[object Generator]"),
            .async_generator => try allocator.dupe(u8, "[object AsyncGenerator]"),
            .object => |o| if (o.primitive()) |p|
                try p.formatAlloc(allocator)
            else
                try allocator.dupe(u8, "[object Object]"),
        };
    }
};

const max_format_depth = 64;
const max_format_elements = 100_000;

/// Append the elements of `arr`. Arrays can hold themselves, so this leaves out
/// what is nested too deep and what comes after `left` elements.
fn formatArray(arr: *const JsArray, allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), depth: usize, left: *usize) std.mem.Allocator.Error!void {
    if (depth >= max_format_depth) return;
    for (arr.items.items, 0..) |item, i| {
        if (left.* == 0) return;
        left.* -= 1;
        if (i > 0) try out.append(allocator, ',');
        if (item.isNullish()) continue;
        if (item == .array) {
            try formatArray(item.array, allocator, out, depth + 1, left);
            continue;
        }
        const part = try item.formatAlloc(allocator);
        defer allocator.free(part);
        try out.appendSlice(allocator, part);
    }
}

/// `n` truncated towards zero; NaN is 0 and values outside `T` become its limit.
pub fn saturatingInt(comptime T: type, n: f64) T {
    return std.math.lossyCast(T, @trunc(n));
}

pub const formatNumberAlloc = numbers.formatAlloc;

pub const JsString = struct {
    bytes: []const u8,
};

pub const JsSymbol = struct {
    id: u64,
    description: ?[]const u8 = null,
    /// A private name of a class. Script never gets hold of it.
    is_private: bool = false,

    pub fn formatAlloc(self: *const JsSymbol, allocator: std.mem.Allocator) ![]u8 {
        if (self.description) |desc| {
            return try std.fmt.allocPrint(allocator, "Symbol({s})", .{desc});
        }
        return try allocator.dupe(u8, "Symbol()");
    }
};

pub const Property = struct {
    key: []const u8,
    val: Value = .undefined,
    getter: ?Value = null,
    setter: ?Value = null,
    writable: bool = true,
    enumerable: bool = true,
    configurable: bool = true,

    pub fn isAccessor(self: Property) bool {
        return self.getter != null or self.setter != null;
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
fn isLongSearch(items: []const Property, key: []const u8) bool {
    return items.len > 16 or key.len > 64;
}

/// How many of `items` a search looked at that ended at `item`.
fn place(items: []const Property, item: *const Property) usize {
    return (@intFromPtr(item) - @intFromPtr(items.ptr)) / @sizeOf(Property) + 1;
}

pub const JsObject = struct {
    props: std.ArrayListUnmanaged(Property) = .empty,
    symbol_props: std.ArrayListUnmanaged(SymbolProperty) = .empty,
    proto: ?*JsObject = null,
    /// What few objects need. Kept apart, as every plain object pays for its size.
    rare: ?*Rare = null,
    /// An `arguments` object.
    is_arguments: bool = false,
    /// Whether a key that starts with a digit was ever added.
    has_index: bool = false,
    frozen: bool = false,
    sealed: bool = false,
    extensible: bool = true,

    pub const Rare = struct {
        /// Private fields, methods and accessors, keyed by private name.
        privates: std.ArrayListUnmanaged(SymbolProperty) = .empty,
        /// The primitive held by a wrapper object such as `Object(1n)`.
        primitive: ?Value = null,
        /// Set when this holds the own properties of another kind of value: that value.
        owner: ?Value = null,
        /// Set in Array Iterators.
        array_iter: ?*ArrayIterState = null,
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

    pub fn arrayIter(self: *const JsObject) ?*ArrayIterState {
        return if (self.rare) |x| x.array_iter else null;
    }

    /// Add a property that is not there yet. The object keeps the key.
    pub fn append(self: *JsObject, alloc: std.mem.Allocator, prop: Property) !void {
        if (prop.key.len > 0 and prop.key[0] >= '0' and prop.key[0] <= '9') self.has_index = true;
        try self.props.append(alloc, prop);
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
        if (self.rare) |x| if (x.owner) |owner| return owner;
        return .{ .object = self };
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
        for (self.props.items) |*p| {
            if (std.mem.eql(u8, p.key, key)) {
                return applyDescriptorToProp(p, desc);
            }
        }
        if (!self.extensible or self.frozen or self.sealed) return false;
        const k = try alloc.dupe(u8, key);
        var prop = Property{
            .key = k,
            .val = if (desc.isAccessor()) .undefined else if (desc.has_value) desc.val else .undefined,
            .getter = if (desc.has_get) desc.getter else null,
            .setter = if (desc.has_set) desc.setter else null,
            .writable = if (desc.isAccessor()) false else if (desc.has_writable) desc.writable else false,
            .enumerable = if (desc.has_enumerable) desc.enumerable else false,
            .configurable = if (desc.has_configurable) desc.configurable else false,
        };
        if (self.frozen) {
            prop.configurable = false;
            prop.writable = false;
        }
        try self.append(alloc, prop);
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
                return applyDescriptorToSymbolProp(p, desc);
            }
        }
        if (!self.extensible or self.frozen or self.sealed) return false;
        const prop = SymbolProperty{
            .sym = sym,
            .val = if (desc.isAccessor()) .undefined else if (desc.has_value) desc.val else .undefined,
            .getter = if (desc.has_get) desc.getter else null,
            .setter = if (desc.has_set) desc.setter else null,
            .writable = if (desc.isAccessor()) false else if (desc.has_writable) desc.writable else false,
            .enumerable = if (desc.has_enumerable) desc.enumerable else false,
            .configurable = if (desc.has_configurable) desc.configurable else false,
        };
        try self.symbol_props.append(alloc, prop);
        return true;
    }

    pub fn getOwnProp(self: *const JsObject, key: []const u8) ?Property {
        var compared: usize = 0;
        return self.searchOwn(key, &compared);
    }

    pub fn getProp(self: *const JsObject, key: []const u8) ?Property {
        var compared: usize = 0;
        return self.search(key, &compared);
    }

    /// `getOwnProp` that adds the number of keys it looked at to `compared`, if
    /// that was a long search.
    pub fn searchOwn(self: *const JsObject, key: []const u8, compared: *usize) ?Property {
        return if (self.locate(key, compared)) |p| p.* else null;
    }

    inline fn locate(self: *const JsObject, key: []const u8, compared: *usize) ?*const Property {
        const items = self.props.items;
        for (items) |*p| {
            if (std.mem.eql(u8, p.key, key)) {
                if (isLongSearch(items, key)) compared.* += place(items, p);
                return p;
            }
        }
        if (isLongSearch(items, key)) compared.* += items.len;
        return null;
    }

    /// `getProp` that counts like `searchOwn`.
    pub fn search(self: *const JsObject, key: []const u8, compared: *usize) ?Property {
        var cur: ?*const JsObject = self;
        var depth: usize = 0;
        while (cur) |obj| : (depth += 1) {
            if (depth >= max_proto_depth) break;
            if (obj.locate(key, compared)) |p| return p.*;
            cur = obj.proto;
        }
        return null;
    }

    /// The own property `key`, which was at `index` when its key was listed.
    pub fn searchOwnNear(self: *const JsObject, index: usize, key: []const u8, compared: *usize) ?Property {
        if (index < self.props.items.len and self.props.items[index].key.ptr == key.ptr) return self.props.items[index];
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

    /// Change an own property that holds a value and can be written. Returns false
    /// for any other, which needs a closer look. Counts like `searchOwn`.
    pub fn replaceOwn(self: *JsObject, key: []const u8, val: Value, compared: *usize) bool {
        if (self.frozen) return false;
        const items = self.props.items;
        for (items) |*p| {
            if (!std.mem.eql(u8, p.key, key)) continue;
            if (isLongSearch(items, key)) compared.* += place(items, p);
            if (!p.writable or p.isAccessor()) return false;
            p.val = val;
            return true;
        }
        compared.* += self.props.items.len;
        return false;
    }

    pub fn setChecked(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, val: Value) !bool {
        if (self.frozen) return false;
        for (self.props.items) |*p| {
            if (std.mem.eql(u8, p.key, key)) {
                if (!p.writable) return false;
                p.val = val;
                p.getter = null;
                p.setter = null;
                return true;
            }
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
        for (self.props.items) |*p| {
            if (std.mem.eql(u8, p.key, key)) {
                p.getter = getter_fn;
                p.val = .undefined;
                return;
            }
        }
        const k = try alloc.dupe(u8, key);
        try self.append(alloc, .{ .key = k, .val = .undefined, .getter = getter_fn });
    }

    pub fn setSetter(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, setter_fn: Value) !void {
        if (self.frozen) return;
        for (self.props.items) |*p| {
            if (std.mem.eql(u8, p.key, key)) {
                p.setter = setter_fn;
                p.val = .undefined;
                return;
            }
        }
        const k = try alloc.dupe(u8, key);
        try self.append(alloc, .{ .key = k, .val = .undefined, .setter = setter_fn });
    }

    pub fn delete(self: *JsObject, key: []const u8) bool {
        for (self.props.items, 0..) |p, i| {
            if (std.mem.eql(u8, p.key, key)) {
                if (!p.configurable or self.frozen or self.sealed) return false;
                _ = self.props.orderedRemove(i);
                return true;
            }
        }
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
        for (self.symbol_props.items, 1..) |p, n| {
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

/// The result of applying `desc` to an array element, or null if that is not
/// allowed. `cur` is null for a new element.
pub fn mergeElement(cur: ?Property, key: []const u8, desc: PropDescriptorInput) ?Property {
    var p = cur orelse Property{ .key = key, .val = .undefined, .writable = false, .enumerable = false, .configurable = true };
    if (!applyDescriptorToProp(&p, desc)) return null;
    if (cur == null and !desc.has_configurable) p.configurable = false;
    return p;
}

fn sameValue(a: Value, b: Value) bool {
    if (a == .number and b == .number and a.number == 0 and b.number == 0) {
        return std.math.signbit(a.number) == std.math.signbit(b.number);
    }
    return a.sameValueZero(b);
}

fn sameValueOpt(a: ?Value, b: ?Value) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    return a.?.sameValueZero(b.?);
}

fn applyDescriptorToProp(p: *Property, desc: PropDescriptorInput) bool {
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
                if (desc.has_value and !sameValue(desc.val, p.val)) return false;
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

fn applyDescriptorToSymbolProp(p: *SymbolProperty, desc: PropDescriptorInput) bool {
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
                if (desc.has_value and !sameValue(desc.val, p.val)) return false;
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

pub const JsArray = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    props: ?*JsObject = null,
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

pub const JsFunction = struct {
    name: []const u8 = "",
    chunk_index: u32,
    param_count: u16,
    is_arrow: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    is_method: bool = false,
    is_strict: bool = false,
    uses_arguments: bool = false,
    uses_new_target: bool = false,
    uses_this: bool = false,
    env: *Env,
    prototype: ?*JsObject = null,
    props: ?*JsObject = null,
    /// Of a class, and whether it extends another.
    is_class: bool = false,
    is_derived: bool = false,
    /// Set for a class that extends another or adds something to its instances.
    class: ?*ClassPart = null,
    /// The object a method belongs to, for `super`.
    home: ?*JsObject = null,
    /// The class whose constructor an arrow function is in.
    class_fn: ?*JsFunction = null,
    /// `name` and `length` have been moved into `props`.
    fields_in_props: bool = false,

    pub const ClassPart = struct {
        super_ctor: Value = .undefined,
        /// Adds the fields and private methods to an instance.
        fields_init: ?*JsFunction = null,
    };

    pub fn ensureClass(self: *JsFunction, alloc: std.mem.Allocator) !*ClassPart {
        if (self.class == null) {
            self.class = try alloc.create(ClassPart);
            self.class.?.* = .{};
        }
        return self.class.?;
    }
};

pub const NativeFnPtr = *const fn (
    vm_opaque: *anyopaque,
    ctx: ?*anyopaque,
    this_val: Value,
    args: []const Value,
) anyerror!Value;

pub const JsNativeFn = struct {
    name: []const u8,
    func: NativeFnPtr,
    ctx: ?*anyopaque = null,
    props: ?*JsObject = null,
    /// The `length` property.
    length: u8 = 0,
    /// `name` and `length` have been moved into `props`.
    fields_in_props: bool = false,
    /// Whether `new` accepts it. Functions made by an embedder are constructors.
    is_constructor: bool = true,
};

pub const MapEntry = struct {
    key: Value,
    val: Value,
};

pub const CollectionError = error{
    OutOfMemory,
    CollectionLimitExceeded,
};

fn normalizeZero(v: Value) Value {
    if (v == .number and v.number == 0.0) return .{ .number = 0.0 };
    return v;
}

pub const JsMap = struct {
    entries: std.ArrayListUnmanaged(MapEntry) = .empty,
    props: ?*JsObject = null,

    pub fn get(self: *const JsMap, key: Value) ?Value {
        for (self.entries.items) |e| {
            if (e.key.sameValueZero(key)) return e.val;
        }
        return null;
    }

    pub fn set(self: *JsMap, alloc: std.mem.Allocator, key: Value, val: Value) !void {
        self.setBounded(alloc, key, val, std.math.maxInt(usize)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CollectionLimitExceeded => unreachable,
        };
    }

    pub fn setBounded(
        self: *JsMap,
        alloc: std.mem.Allocator,
        key: Value,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        const norm_key = normalizeZero(key);
        for (self.entries.items) |*e| {
            if (e.key.sameValueZero(norm_key)) {
                e.val = val;
                return;
            }
        }
        if (self.entries.items.len >= max_entries) return error.CollectionLimitExceeded;
        try self.entries.append(alloc, .{ .key = norm_key, .val = val });
    }

    pub fn delete(self: *JsMap, key: Value) bool {
        for (self.entries.items, 0..) |e, i| {
            if (e.key.sameValueZero(key)) {
                _ = self.entries.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsSet = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    props: ?*JsObject = null,

    pub fn has(self: *const JsSet, val: Value) bool {
        for (self.items.items) |v| {
            if (v.sameValueZero(val)) return true;
        }
        return false;
    }

    pub fn add(self: *JsSet, alloc: std.mem.Allocator, val: Value) !void {
        self.addBounded(alloc, val, std.math.maxInt(usize)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CollectionLimitExceeded => unreachable,
        };
    }

    pub fn addBounded(
        self: *JsSet,
        alloc: std.mem.Allocator,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        const norm_val = normalizeZero(val);
        if (self.has(norm_val)) return;
        if (self.items.items.len >= max_entries) return error.CollectionLimitExceeded;
        try self.items.append(alloc, norm_val);
    }

    pub fn delete(self: *JsSet, val: Value) bool {
        for (self.items.items, 0..) |v, i| {
            if (v.sameValueZero(val)) {
                _ = self.items.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsWeakMap = struct {
    entries: std.ArrayListUnmanaged(MapEntry) = .empty,
    props: ?*JsObject = null,

    pub fn get(self: *const JsWeakMap, key: Value) ?Value {
        if (!key.isObjectLike()) return null;
        for (self.entries.items) |e| {
            if (e.key.strictEquals(key)) return e.val;
        }
        return null;
    }

    pub fn has(self: *const JsWeakMap, key: Value) bool {
        return self.get(key) != null;
    }

    pub fn setBounded(
        self: *JsWeakMap,
        alloc: std.mem.Allocator,
        key: Value,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        for (self.entries.items) |*e| {
            if (e.key.strictEquals(key)) {
                e.val = val;
                return;
            }
        }
        if (self.entries.items.len >= max_entries) return error.CollectionLimitExceeded;
        try self.entries.append(alloc, .{ .key = key, .val = val });
    }

    pub fn delete(self: *JsWeakMap, key: Value) bool {
        if (!key.isObjectLike()) return false;
        for (self.entries.items, 0..) |e, i| {
            if (e.key.strictEquals(key)) {
                _ = self.entries.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsWeakSet = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    props: ?*JsObject = null,

    pub fn has(self: *const JsWeakSet, val: Value) bool {
        if (!val.isObjectLike()) return false;
        for (self.items.items) |v| {
            if (v.strictEquals(val)) return true;
        }
        return false;
    }

    pub fn addBounded(
        self: *JsWeakSet,
        alloc: std.mem.Allocator,
        val: Value,
        max_entries: usize,
    ) CollectionError!void {
        if (self.has(val)) return;
        if (self.items.items.len >= max_entries) return error.CollectionLimitExceeded;
        try self.items.append(alloc, val);
    }

    pub fn delete(self: *JsWeakSet, val: Value) bool {
        if (!val.isObjectLike()) return false;
        for (self.items.items, 0..) |v, i| {
            if (v.strictEquals(val)) {
                _ = self.items.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsProxy = struct {
    target: Value,
    handler: ?Value, // null when revoked
};

pub const GeneratorState = enum {
    suspended_start,
    suspended_yield,
    executing,
    completed,
};

pub const JsGenerator = struct {
    /// What `return()` was given, while `finally` blocks run.
    return_value: Value = .undefined,
    state: GeneratorState = .suspended_start,
    chunk_index: u32,
    ip: usize = 0,
    env: *Env,
    this_val: Value,
    current_fn: ?*JsFunction,
    /// What the generator inherits from.
    proto: *JsObject,
    saved_stack: std.ArrayListUnmanaged(Value) = .empty,
    saved_try_stack: std.ArrayListUnmanaged(SavedTryHandler) = .empty,
    delegated_iter: ?Value = null,
    props: ?*JsObject = null,
};

pub const AsyncGenAwaitPhase = enum {
    none,
    expr_await,
    yield_await,
    return_await,
    yield_star_next,
    yield_star_return,
    yield_star_throw,
};

pub const AsyncGenRequestKind = enum {
    next,
    return_val,
    throw_err,
};

pub const AsyncGenRequest = struct {
    kind: AsyncGenRequestKind,
    arg: Value,
    promise: *JsPromise,
};

pub const JsAsyncGenerator = struct {
    state: GeneratorState = .suspended_start,
    chunk_index: u32,
    ip: usize = 0,
    env: *Env,
    this_val: Value,
    current_fn: ?*JsFunction,
    saved_stack: std.ArrayListUnmanaged(Value) = .empty,
    saved_try_stack: std.ArrayListUnmanaged(SavedTryHandler) = .empty,
    /// What the generator inherits from.
    proto: *JsObject,
    queue: std.ArrayListUnmanaged(AsyncGenRequest) = .empty,
    delegated_iter: ?Value = null,
    await_phase: AsyncGenAwaitPhase = .none,
    props: ?*JsObject = null,
};

pub const PromiseState = enum {
    pending,
    fulfilled,
    rejected,
};

pub const PromiseReactionKind = enum {
    then,
    finally,
    pass_through,
    async_resume,
    async_gen_resume,
};

pub const SavedTryHandler = struct {
    is_finally: bool,
    catch_ip: u32,
    rel_stack_height: usize,
    env: *Env,
};

pub const AsyncFrame = struct {
    chunk_index: u32,
    ip: usize,
    env: *Env,
    this_val: Value,
    current_fn: ?*JsFunction,
    saved_stack: std.ArrayListUnmanaged(Value) = .empty,
    saved_try_stack: std.ArrayListUnmanaged(SavedTryHandler) = .empty,
    result_promise: *JsPromise,
};

pub const PromiseReaction = struct {
    kind: PromiseReactionKind = .then,
    on_fulfilled: Value,
    on_rejected: Value,
    next_promise: *JsPromise,
    pass_fulfilled: bool = false,
    pass_arg: Value = .undefined,
    async_frame: ?*AsyncFrame = null,
    async_gen: ?*JsAsyncGenerator = null,
};

pub const JsPromise = struct {
    state: PromiseState = .pending,
    result: Value = .undefined,
    handled: bool = false,
    resolving: bool = false,
    reactions: std.ArrayListUnmanaged(PromiseReaction) = .empty,
    props: ?*JsObject = null,
};

pub const JsRegExp = struct {
    source: []const u8,
    flags_str: []const u8,
    compiled: regexp.Compiled,
    last_index: usize = 0,
    props: ?*JsObject = null,
};

pub const SearchParamEntry = struct {
    key: []const u8,
    val: []const u8,
};

pub const JsUrlSearchParams = struct {
    entries: std.ArrayListUnmanaged(SearchParamEntry) = .empty,
    props: ?*JsObject = null,

    pub fn formatAlloc(self: *const JsUrlSearchParams, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(allocator);
        for (self.entries.items, 0..) |entry, i| {
            if (i > 0) try out.append(allocator, '&');
            try url.encodeFormComponent(allocator, &out, entry.key);
            try out.append(allocator, '=');
            try url.encodeFormComponent(allocator, &out, entry.val);
        }
        return try out.toOwnedSlice(allocator);
    }
};

pub const JsUrl = struct {
    scheme: []const u8,
    username: []const u8,
    password: []const u8,
    hostname: []const u8,
    port: []const u8,
    pathname: []const u8,
    hash: []const u8,
    search_params: *JsUrlSearchParams,
    props: ?*JsObject = null,

    pub fn formatHostAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        return try url.formatHost(allocator, self.hostname, self.port);
    }

    pub fn formatOriginAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        return try url.formatOrigin(allocator, self.scheme, self.hostname, self.port);
    }

    pub fn formatSearchAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        const encoded = try self.search_params.formatAlloc(allocator);
        defer allocator.free(encoded);
        if (encoded.len == 0) return try allocator.dupe(u8, "");
        return try std.fmt.allocPrint(allocator, "?{s}", .{encoded});
    }

    pub fn formatHrefAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        const encoded = try self.search_params.formatAlloc(allocator);
        defer allocator.free(encoded);
        return try url.formatHref(
            allocator,
            self.scheme,
            self.username,
            self.password,
            self.hostname,
            self.port,
            self.pathname,
            encoded,
            self.hash,
        );
    }
};

pub const JsArrayBuffer = struct {
    /// The current contents. In a resizable buffer `max_len` bytes are allocated
    /// from this pointer on.
    bytes: []u8,
    /// Set when the buffer is resizable.
    max_len: ?usize = null,
    detached: bool = false,
    props: ?*JsObject = null,

    /// `len` must not exceed `max_len`. Bytes that come back are zero.
    pub fn resize(self: *JsArrayBuffer, len: usize) void {
        std.debug.assert(len <= self.max_len.?);
        const old = self.bytes.len;
        self.bytes = self.bytes.ptr[0..len];
        if (len > old) @memset(self.bytes[old..], 0);
    }

    pub fn detach(self: *JsArrayBuffer) void {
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

pub const JsTextEncoder = struct {
    encoding: []const u8 = "utf-8",
    props: ?*JsObject = null,
};

pub const JsTextDecoder = struct {
    encoding: []const u8 = "utf-8",
    fatal: bool = false,
    ignore_bom: bool = false,
    props: ?*JsObject = null,
};

pub const JsError = struct {
    name: []const u8,
    message: []const u8,
    errors: ?*JsArray = null,
    cause: ?Value = null,
    /// Null until script changes or inspects the own properties; from then on
    /// `props` also holds the message, cause and errors.
    props: ?*JsObject = null,
};

pub const Binding = struct {
    name: []const u8,
    val: Value,
    is_const: bool = false,
    /// Assigning to this constant is an error only in strict code.
    is_silent: bool = false,
    /// A property of the global object rather than a declared variable.
    is_deletable: bool = false,
    /// Declared by `let`, `const` or `class`, but not defined yet.
    is_uninit: bool = false,
};

pub const Env = struct {
    parent: ?*Env = null,
    bindings: std.ArrayListUnmanaged(Binding) = .empty,

    pub fn define(self: *Env, alloc: std.mem.Allocator, name: []const u8, val: Value, is_const: bool) !void {
        const owned = if (self.findOwn(name)) |b| b.name else try alloc.dupe(u8, name);
        try self.defineKept(alloc, owned, val, is_const);
    }

    /// `define` for a name that lives as long as this, as those in compiled code do.
    pub fn defineKept(self: *Env, alloc: std.mem.Allocator, name: []const u8, val: Value, is_const: bool) !void {
        for (self.bindings.items) |*b| {
            if (std.mem.eql(u8, b.name, name)) {
                b.val = val;
                b.is_const = is_const;
                b.is_deletable = false;
                b.is_uninit = false;
                return;
            }
        }
        try self.bindings.append(alloc, .{ .name = name, .val = val, .is_const = is_const });
    }

    /// Define what script sees as a property of the global object.
    pub fn defineDeletable(self: *Env, alloc: std.mem.Allocator, name: []const u8, val: Value) !void {
        try self.define(alloc, name, val, false);
        self.findOwn(name).?.is_deletable = true;
    }

    /// Declare a variable that cannot be used until it is defined.
    pub fn declareUninit(self: *Env, alloc: std.mem.Allocator, name: []const u8) !void {
        if (self.findOwn(name)) |b| {
            b.* = .{ .name = b.name, .val = .undefined, .is_uninit = true };
        } else {
            try self.bindings.append(alloc, .{ .name = name, .val = .undefined, .is_uninit = true });
        }
    }

    pub fn remove(self: *Env, name: []const u8) void {
        for (self.bindings.items, 0..) |b, i| {
            if (!std.mem.eql(u8, b.name, name)) continue;
            _ = self.bindings.orderedRemove(i);
            return;
        }
    }

    pub fn get(self: *const Env, name: []const u8) ?Value {
        var cur: ?*const Env = self;
        while (cur) |e| {
            for (e.bindings.items) |b| {
                if (std.mem.eql(u8, b.name, name)) return b.val;
            }
            cur = e.parent;
        }
        return null;
    }

    pub fn find(self: *Env, name: []const u8) ?*Binding {
        var cur: ?*Env = self;
        while (cur) |e| : (cur = e.parent) {
            if (e.findOwn(name)) |b| return b;
        }
        return null;
    }

    /// How many names `find` looks at.
    pub fn searchLength(self: *const Env, name: []const u8) usize {
        var count: usize = 0;
        var cur: ?*const Env = self;
        while (cur) |e| : (cur = e.parent) {
            for (e.bindings.items, 1..) |b, n| {
                if (std.mem.eql(u8, b.name, name)) return count + n;
            }
            count += e.bindings.items.len;
        }
        return count;
    }

    pub fn findOwn(self: *Env, name: []const u8) ?*Binding {
        for (self.bindings.items) |*b| {
            if (std.mem.eql(u8, b.name, name)) return b;
        }
        return null;
    }

    pub fn set(self: *Env, name: []const u8, val: Value) enum { ok, not_found, is_uninit, is_const_err, is_silent_const } {
        const b = self.find(name) orelse return .not_found;
        if (b.is_uninit) return .is_uninit;
        if (b.is_const) return if (b.is_silent) .is_silent_const else .is_const_err;
        b.val = val;
        return .ok;
    }
};

/// Passes allocations on and counts their size.
const Meter = struct {
    child: std.mem.Allocator,
    used: usize = 0,

    const Allocator = std.mem.Allocator;

    fn allocator(self: *Meter) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Meter = @ptrCast(@alignCast(ctx));
        const ptr = self.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.used += len;
        return ptr;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, ret_addr: usize) bool {
        const self: *Meter = @ptrCast(@alignCast(ctx));
        if (!self.child.rawResize(memory, alignment, len, ret_addr)) return false;
        self.used = self.used - memory.len + len;
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, ret_addr: usize) ?[*]u8 {
        const self: *Meter = @ptrCast(@alignCast(ctx));
        const ptr = self.child.rawRemap(memory, alignment, len, ret_addr) orelse return null;
        self.used = self.used - memory.len + len;
        return ptr;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *Meter = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
        self.used -= memory.len;
    }
};

pub const Heap = struct {
    /// Kept apart, as the heap itself is moved after it is made.
    meter: *Meter,
    arena: std.heap.ArenaAllocator,
    limits: HeapLimits,
    object_count: usize = 0,
    string_bytes: usize = 0,
    array_buffer_bytes: usize = 0,
    next_symbol_id: u64 = 1,
    /// The empty string and those of one byte, made once.
    empty: ?*JsString = null,
    chars: [256]?*JsString = @splat(null),

    pub fn init(backing: std.mem.Allocator, limits: HeapLimits) std.mem.Allocator.Error!Heap {
        const meter = try backing.create(Meter);
        meter.* = .{ .child = backing };
        return .{
            .meter = meter,
            .arena = std.heap.ArenaAllocator.init(meter.allocator()),
            .limits = limits,
        };
    }

    pub fn deinit(self: *Heap) void {
        self.arena.deinit();
        self.meter.child.destroy(self.meter);
        self.* = undefined;
    }

    pub fn alloc(self: *Heap) std.mem.Allocator {
        return self.arena.allocator();
    }

    pub fn countObj(self: *Heap) HeapError!void {
        if (self.object_count >= self.limits.max_heap_objects or self.meter.used > self.limits.max_heap_bytes) return error.HeapLimitExceeded;
        self.object_count += 1;
    }

    pub fn newString(self: *Heap, bytes: []const u8) HeapError!*JsString {
        const shared = switch (bytes.len) {
            0 => &self.empty,
            1 => &self.chars[bytes[0]],
            else => return try self.newLongString(bytes),
        };
        if (shared.* == null) shared.* = try self.newLongString(bytes);
        return shared.*.?;
    }

    fn newLongString(self: *Heap, bytes: []const u8) HeapError!*JsString {
        if (self.string_bytes + bytes.len > self.limits.max_string_bytes) {
            return error.StringLimitExceeded;
        }
        try self.countObj();
        const dup = try self.alloc().dupe(u8, bytes);
        const s = try self.alloc().create(JsString);
        s.* = .{ .bytes = dup };
        self.string_bytes += bytes.len;
        return s;
    }

    pub fn newSymbol(self: *Heap, description: ?[]const u8) HeapError!*JsSymbol {
        if (description) |d| {
            if (self.string_bytes + d.len > self.limits.max_string_bytes) {
                return error.StringLimitExceeded;
            }
        }
        try self.countObj();
        const owned_desc: ?[]const u8 = if (description) |d| blk: {
            const dup = try self.alloc().dupe(u8, d);
            self.string_bytes += d.len;
            break :blk dup;
        } else null;
        const sym = try self.alloc().create(JsSymbol);
        const id = self.next_symbol_id;
        self.next_symbol_id += 1;
        sym.* = .{ .id = id, .description = owned_desc };
        return sym;
    }

    pub fn newObject(self: *Heap, proto: ?*JsObject) HeapError!*JsObject {
        try self.countObj();
        const o = try self.alloc().create(JsObject);
        o.* = .{ .proto = proto };
        return o;
    }

    pub fn newArray(self: *Heap) HeapError!*JsArray {
        try self.countObj();
        const a = try self.alloc().create(JsArray);
        a.* = .{};
        return a;
    }

    pub fn newFunction(self: *Heap, func: JsFunction) HeapError!*JsFunction {
        try self.countObj();
        const f = try self.alloc().create(JsFunction);
        f.* = func;
        return f;
    }

    pub fn newNativeFn(self: *Heap, name: []const u8, func: NativeFnPtr, ctx: ?*anyopaque) HeapError!*JsNativeFn {
        try self.countObj();
        const f = try self.alloc().create(JsNativeFn);
        f.* = .{ .name = try self.alloc().dupe(u8, name), .func = func, .ctx = ctx };
        return f;
    }

    /// A built-in function that is not a constructor.
    pub fn newBuiltin(self: *Heap, name: []const u8, func: NativeFnPtr, ctx: ?*anyopaque, length: u8) HeapError!*JsNativeFn {
        const f = try self.newNativeFn(name, func, ctx);
        f.length = length;
        f.is_constructor = false;
        return f;
    }

    pub fn newMap(self: *Heap) HeapError!*JsMap {
        try self.countObj();
        const m = try self.alloc().create(JsMap);
        m.* = .{};
        return m;
    }

    pub fn newSet(self: *Heap) HeapError!*JsSet {
        try self.countObj();
        const s = try self.alloc().create(JsSet);
        s.* = .{};
        return s;
    }

    pub fn newWeakMap(self: *Heap) HeapError!*JsWeakMap {
        try self.countObj();
        const m = try self.alloc().create(JsWeakMap);
        m.* = .{};
        return m;
    }

    pub fn newWeakSet(self: *Heap) HeapError!*JsWeakSet {
        try self.countObj();
        const s = try self.alloc().create(JsWeakSet);
        s.* = .{};
        return s;
    }

    pub fn newProxy(self: *Heap, target: Value, handler: Value) HeapError!*JsProxy {
        try self.countObj();
        const pr = try self.alloc().create(JsProxy);
        pr.* = .{ .target = target, .handler = handler };
        return pr;
    }

    pub fn newGenerator(self: *Heap, gen: JsGenerator) HeapError!*JsGenerator {
        try self.countObj();
        const g = try self.alloc().create(JsGenerator);
        g.* = gen;
        return g;
    }

    pub fn newAsyncGenerator(self: *Heap, gen: JsAsyncGenerator) HeapError!*JsAsyncGenerator {
        try self.countObj();
        const g = try self.alloc().create(JsAsyncGenerator);
        g.* = gen;
        return g;
    }

    pub fn newPromise(self: *Heap) HeapError!*JsPromise {
        try self.countObj();
        const p = try self.alloc().create(JsPromise);
        p.* = .{};
        return p;
    }

    pub fn newAsyncFrame(self: *Heap, frame: AsyncFrame) HeapError!*AsyncFrame {
        try self.countObj();
        const f = try self.alloc().create(AsyncFrame);
        f.* = frame;
        return f;
    }

    pub fn newArrayBuffer(self: *Heap, byte_length: usize) HeapError!*JsArrayBuffer {
        return try self.allocArrayBuffer(byte_length, null);
    }

    /// A resizable buffer when there is a maximum. All of that counts as used.
    pub fn allocArrayBuffer(self: *Heap, byte_length: usize, max_len: ?usize) HeapError!*JsArrayBuffer {
        const capacity = max_len orelse byte_length;
        std.debug.assert(byte_length <= capacity);
        if (capacity > self.limits.max_single_array_buffer_bytes) {
            return error.ArrayBufferLimitExceeded;
        }
        if (self.array_buffer_bytes + capacity > self.limits.max_array_buffer_bytes) {
            return error.ArrayBufferLimitExceeded;
        }
        try self.countObj();
        const buf = try self.alloc().alloc(u8, capacity);
        @memset(buf, 0);
        const ab = try self.alloc().create(JsArrayBuffer);
        ab.* = .{ .bytes = buf[0..byte_length], .max_len = max_len };
        self.array_buffer_bytes += capacity;
        return ab;
    }

    /// Without a length the view follows the length of the buffer.
    pub fn newDataView(self: *Heap, buffer: *JsArrayBuffer, byte_offset: usize, byte_length: ?usize) HeapError!*JsDataView {
        try self.countObj();
        const dv = try self.alloc().create(JsDataView);
        dv.* = .{ .buffer = buffer, .byte_offset = byte_offset, .fixed_length = byte_length };
        return dv;
    }

    /// Without a length the array follows the length of the buffer.
    pub fn newTypedArray(
        self: *Heap,
        kind: TypedArrayKind,
        buffer: *JsArrayBuffer,
        byte_offset: usize,
        length: ?usize,
    ) HeapError!*JsTypedArray {
        try self.countObj();
        const ta = try self.alloc().create(JsTypedArray);
        ta.* = .{ .kind = kind, .buffer = buffer, .byte_offset = byte_offset, .fixed_length = length };
        return ta;
    }

    pub fn newTextEncoder(self: *Heap) HeapError!*JsTextEncoder {
        try self.countObj();
        const te = try self.alloc().create(JsTextEncoder);
        te.* = .{};
        return te;
    }

    pub fn newTextDecoder(self: *Heap, fatal: bool, ignore_bom: bool) HeapError!*JsTextDecoder {
        try self.countObj();
        const td = try self.alloc().create(JsTextDecoder);
        td.* = .{ .fatal = fatal, .ignore_bom = ignore_bom };
        return td;
    }

    pub fn newRegExp(self: *Heap, pattern: []const u8, flags_str: []const u8) (HeapError || regexp.CompileError)!*JsRegExp {
        try self.countObj();
        const compiled = try regexp.compile(self.alloc(), pattern, flags_str);
        var fbuf: [5]u8 = undefined;
        const canon = compiled.flags.formatCanonical(&fbuf);
        const src_text = if (pattern.len == 0) "(?:)" else pattern;
        const owned_src = try self.alloc().dupe(u8, src_text);
        const owned_flags = try self.alloc().dupe(u8, canon);
        const r = try self.alloc().create(JsRegExp);
        r.* = .{
            .source = owned_src,
            .flags_str = owned_flags,
            .compiled = compiled,
            .last_index = 0,
        };
        return r;
    }

    pub fn newUrlSearchParams(self: *Heap) HeapError!*JsUrlSearchParams {
        try self.countObj();
        const p = try self.alloc().create(JsUrlSearchParams);
        p.* = .{};
        return p;
    }

    pub fn newUrl(self: *Heap, parsed: *const url.ParsedUrl, params: *JsUrlSearchParams) HeapError!*JsUrl {
        try self.countObj();
        const u = try self.alloc().create(JsUrl);
        u.* = .{
            .scheme = try self.alloc().dupe(u8, parsed.scheme),
            .username = try self.alloc().dupe(u8, parsed.username),
            .password = try self.alloc().dupe(u8, parsed.password),
            .hostname = try self.alloc().dupe(u8, parsed.hostname),
            .port = try self.alloc().dupe(u8, parsed.port),
            .pathname = try self.alloc().dupe(u8, parsed.pathname),
            .hash = try self.alloc().dupe(u8, parsed.hash),
            .search_params = params,
        };
        return u;
    }

    pub fn newError(self: *Heap, name: []const u8, message: []const u8) HeapError!*JsError {
        try self.countObj();
        const e = try self.alloc().create(JsError);
        e.* = .{
            .name = try self.alloc().dupe(u8, name),
            .message = try self.alloc().dupe(u8, message),
        };
        return e;
    }

    pub fn newAggregateError(self: *Heap, errors_arr: *JsArray, message: []const u8) HeapError!*JsError {
        const e = try self.newError("AggregateError", message);
        e.errors = errors_arr;
        return e;
    }

    pub fn newEnv(self: *Heap, parent: ?*Env) HeapError!*Env {
        try self.countObj();
        const e = try self.alloc().create(Env);
        e.* = .{ .parent = parent };
        return e;
    }
};

comptime {
    std.debug.assert(@sizeOf(Value) <= 16);
}

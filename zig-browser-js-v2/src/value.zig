//! Tagged JavaScript values, lexical environments, heap objects, and budgets.

const std = @import("std");
const regexp = @import("regexp.zig");
const url = @import("url.zig");
pub const bigint = @import("bigint.zig");
pub const JsBigInt = bigint.JsBigInt;

pub const HeapLimits = struct {
    max_heap_objects: usize = 50_000,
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
            .string => |s| blk: {
                const t = std.mem.trim(u8, s.bytes, " \t\n\r\x0c\x0b");
                if (t.len == 0) break :blk 0.0;
                break :blk std.fmt.parseFloat(f64, t) catch std.math.nan(f64);
            },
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

    pub fn toUint8(self: Value) u8 {
        const n = self.toNumber();
        if (std.math.isNan(n) or std.math.isInf(n) or n == 0.0) return 0;
        const trunc_val = @trunc(n);
        const mod = @mod(trunc_val, 256.0);
        return @intFromFloat(mod);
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
                for (arr.items.items, 0..) |item, i| {
                    if (i > 0) try out.append(allocator, ',');
                    if (!item.isNullish()) {
                        const part = try item.formatAlloc(allocator);
                        defer allocator.free(part);
                        try out.appendSlice(allocator, part);
                    }
                }
                break :blk try out.toOwnedSlice(allocator);
            },
            .typed_array => |ta| blk: {
                var out: std.ArrayListUnmanaged(u8) = .empty;
                errdefer out.deinit(allocator);
                for (0..ta.length) |i| {
                    if (i > 0) try out.append(allocator, ',');
                    const part = try formatNumberAlloc(allocator, ta.getElem(i));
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
            .object => |o| if (o.bigint_data) |b|
                try (Value{ .bigint = b }).formatAlloc(allocator)
            else
                try allocator.dupe(u8, "[object Object]"),
        };
    }
};

pub fn formatNumberAlloc(allocator: std.mem.Allocator, n: f64) ![]u8 {
    if (std.math.isNan(n)) return try allocator.dupe(u8, "NaN");
    if (std.math.isPositiveInf(n)) return try allocator.dupe(u8, "Infinity");
    if (std.math.isNegativeInf(n)) return try allocator.dupe(u8, "-Infinity");
    if (n == 0.0) return try allocator.dupe(u8, "0");
    if (@trunc(n) == n and @abs(n) < 1e15) {
        const i: i64 = @intFromFloat(n);
        return try std.fmt.allocPrint(allocator, "{d}", .{i});
    }
    return try std.fmt.allocPrint(allocator, "{d}", .{n});
}

pub const JsString = struct {
    bytes: []const u8,
};

pub const JsSymbol = struct {
    id: u64,
    description: ?[]const u8 = null,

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

    pub fn isAccessor(self: PropDescriptorInput) bool {
        return self.has_get or self.has_set;
    }

    pub fn isData(self: PropDescriptorInput) bool {
        return self.has_value or self.has_writable;
    }
};

pub const JsObject = struct {
    props: std.ArrayListUnmanaged(Property) = .empty,
    symbol_props: std.ArrayListUnmanaged(SymbolProperty) = .empty,
    proto: ?*JsObject = null,
    /// `[[BigIntData]]` of a BigInt wrapper object such as `Object(1n)`.
    bigint_data: ?*JsBigInt = null,
    frozen: bool = false,
    sealed: bool = false,
    extensible: bool = true,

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
        try self.props.append(alloc, prop);
        return true;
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
        for (self.props.items) |p| {
            if (std.mem.eql(u8, p.key, key)) return p;
        }
        return null;
    }

    pub fn getProp(self: *const JsObject, key: []const u8) ?Property {
        var cur: ?*const JsObject = self;
        var depth: usize = 0;
        while (cur) |obj| : (depth += 1) {
            if (depth >= 64) break;
            if (obj.getOwnProp(key)) |p| return p;
            cur = obj.proto;
        }
        return null;
    }

    pub fn getOwn(self: *const JsObject, key: []const u8) ?Value {
        if (self.getOwnProp(key)) |p| return p.val;
        return null;
    }

    pub fn get(self: *const JsObject, key: []const u8) ?Value {
        if (self.getProp(key)) |p| return p.val;
        return null;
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
        try self.props.append(alloc, .{ .key = k, .val = val });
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
        try self.props.append(alloc, .{ .key = k, .val = .undefined, .getter = getter_fn });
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
        try self.props.append(alloc, .{ .key = k, .val = .undefined, .setter = setter_fn });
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
        for (self.symbol_props.items) |p| {
            if (p.sym.id == sym.id) return p;
        }
        return null;
    }

    pub fn getSymbolProp(self: *const JsObject, sym: *const JsSymbol) ?SymbolProperty {
        var cur: ?*const JsObject = self;
        var depth: usize = 0;
        while (cur) |obj| : (depth += 1) {
            if (depth >= 64) break;
            if (obj.getOwnSymbolProp(sym)) |p| return p;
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
                if (desc.has_value and !desc.val.sameValueZero(p.val)) return false;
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
                if (desc.has_value and !desc.val.sameValueZero(p.val)) return false;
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
};

pub const JsFunction = struct {
    name: []const u8 = "",
    chunk_index: u32,
    param_count: u16,
    has_rest: bool = false,
    is_arrow: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    env: *Env,
    prototype: ?*JsObject = null,
    props: ?*JsObject = null,
    super_ctor: ?Value = null,
    is_static_method: bool = false,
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
    state: GeneratorState = .suspended_start,
    chunk_index: u32,
    ip: usize = 0,
    env: *Env,
    this_val: Value,
    current_fn: ?*JsFunction,
    saved_stack: std.ArrayListUnmanaged(Value) = .empty,
    saved_try_stack: std.ArrayListUnmanaged(SavedTryHandler) = .empty,
    delegated_iter: ?Value = null,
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
    queue: std.ArrayListUnmanaged(AsyncGenRequest) = .empty,
    delegated_iter: ?Value = null,
    await_phase: AsyncGenAwaitPhase = .none,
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
};

pub const JsRegExp = struct {
    source: []const u8,
    flags_str: []const u8,
    compiled: regexp.Compiled,
    last_index: usize = 0,
};

pub const SearchParamEntry = struct {
    key: []const u8,
    val: []const u8,
};

pub const JsUrlSearchParams = struct {
    entries: std.ArrayListUnmanaged(SearchParamEntry) = .empty,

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
    bytes: []u8,
};

pub const JsDataView = struct {
    buffer: *JsArrayBuffer,
    byte_offset: usize,
    byte_length: usize,

    pub fn slice(self: *const JsDataView) []u8 {
        return self.buffer.bytes[self.byte_offset .. self.byte_offset + self.byte_length];
    }
};

pub const TypedArrayKind = enum {
    uint8,
    uint8_clamped,
    int32,
    float32,
    float64,

    pub fn bytesPerElement(self: TypedArrayKind) usize {
        return switch (self) {
            .uint8, .uint8_clamped => 1,
            .int32, .float32 => 4,
            .float64 => 8,
        };
    }

    pub fn tagName(self: TypedArrayKind) []const u8 {
        return switch (self) {
            .uint8 => "Uint8Array",
            .uint8_clamped => "Uint8ClampedArray",
            .int32 => "Int32Array",
            .float32 => "Float32Array",
            .float64 => "Float64Array",
        };
    }
};

pub const JsTypedArray = struct {
    kind: TypedArrayKind,
    buffer: *JsArrayBuffer,
    byte_offset: usize,
    length: usize,

    pub fn byteLength(self: *const JsTypedArray) usize {
        return self.length * self.kind.bytesPerElement();
    }

    pub fn byteSlice(self: *const JsTypedArray) []u8 {
        return self.buffer.bytes[self.byte_offset .. self.byte_offset + self.byteLength()];
    }

    pub fn getElem(self: *const JsTypedArray, idx: usize) f64 {
        const bpe = self.kind.bytesPerElement();
        const off = self.byte_offset + idx * bpe;
        const bytes = self.buffer.bytes;
        return switch (self.kind) {
            .uint8, .uint8_clamped => @floatFromInt(bytes[off]),
            .int32 => @floatFromInt(std.mem.readInt(i32, bytes[off..][0..4], .little)),
            .float32 => blk: {
                const bits = std.mem.readInt(u32, bytes[off..][0..4], .little);
                const f: f32 = @bitCast(bits);
                break :blk @floatCast(f);
            },
            .float64 => blk: {
                const bits = std.mem.readInt(u64, bytes[off..][0..8], .little);
                break :blk @bitCast(bits);
            },
        };
    }

    pub fn setElem(self: *JsTypedArray, idx: usize, val: Value) void {
        const bpe = self.kind.bytesPerElement();
        const off = self.byte_offset + idx * bpe;
        const bytes = self.buffer.bytes;
        switch (self.kind) {
            .uint8 => bytes[off] = val.toUint8(),
            .uint8_clamped => bytes[off] = val.toUint8Clamped(),
            .int32 => std.mem.writeInt(i32, bytes[off..][0..4], val.toInt32(), .little),
            .float32 => {
                const f: f32 = @floatCast(val.toNumber());
                const bits: u32 = @bitCast(f);
                std.mem.writeInt(u32, bytes[off..][0..4], bits, .little);
            },
            .float64 => {
                const bits: u64 = @bitCast(val.toNumber());
                std.mem.writeInt(u64, bytes[off..][0..8], bits, .little);
            },
        }
    }
};

pub const JsTextEncoder = struct {
    encoding: []const u8 = "utf-8",
};

pub const JsTextDecoder = struct {
    encoding: []const u8 = "utf-8",
    fatal: bool = false,
    ignore_bom: bool = false,
};

pub const JsError = struct {
    name: []const u8,
    message: []const u8,
    errors: ?*JsArray = null,
    cause: ?Value = null,
};

pub const Binding = struct {
    name: []const u8,
    val: Value,
    is_const: bool = false,
};

pub const Env = struct {
    parent: ?*Env = null,
    bindings: std.ArrayListUnmanaged(Binding) = .empty,

    pub fn define(self: *Env, alloc: std.mem.Allocator, name: []const u8, val: Value, is_const: bool) !void {
        for (self.bindings.items) |*b| {
            if (std.mem.eql(u8, b.name, name)) {
                b.val = val;
                b.is_const = is_const;
                return;
            }
        }
        const owned = try alloc.dupe(u8, name);
        try self.bindings.append(alloc, .{ .name = owned, .val = val, .is_const = is_const });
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

    pub fn set(self: *Env, name: []const u8, val: Value) enum { ok, not_found, is_const_err } {
        var cur: ?*Env = self;
        while (cur) |e| {
            for (e.bindings.items) |*b| {
                if (std.mem.eql(u8, b.name, name)) {
                    if (b.is_const) return .is_const_err;
                    b.val = val;
                    return .ok;
                }
            }
            cur = e.parent;
        }
        return .not_found;
    }
};

pub const Heap = struct {
    arena: std.heap.ArenaAllocator,
    limits: HeapLimits,
    object_count: usize = 0,
    string_bytes: usize = 0,
    array_buffer_bytes: usize = 0,
    next_symbol_id: u64 = 1,

    pub fn init(backing: std.mem.Allocator, limits: HeapLimits) Heap {
        return .{
            .arena = std.heap.ArenaAllocator.init(backing),
            .limits = limits,
        };
    }

    pub fn deinit(self: *Heap) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn alloc(self: *Heap) std.mem.Allocator {
        return self.arena.allocator();
    }

    pub fn countObj(self: *Heap) HeapError!void {
        if (self.object_count >= self.limits.max_heap_objects) return error.HeapLimitExceeded;
        self.object_count += 1;
    }

    pub fn newString(self: *Heap, bytes: []const u8) HeapError!*JsString {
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
        if (byte_length > self.limits.max_single_array_buffer_bytes) {
            return error.ArrayBufferLimitExceeded;
        }
        if (self.array_buffer_bytes + byte_length > self.limits.max_array_buffer_bytes) {
            return error.ArrayBufferLimitExceeded;
        }
        try self.countObj();
        const buf = try self.alloc().alloc(u8, byte_length);
        @memset(buf, 0);
        const ab = try self.alloc().create(JsArrayBuffer);
        ab.* = .{ .bytes = buf };
        self.array_buffer_bytes += byte_length;
        return ab;
    }

    pub fn newDataView(self: *Heap, buffer: *JsArrayBuffer, byte_offset: usize, byte_length: usize) HeapError!*JsDataView {
        try self.countObj();
        const dv = try self.alloc().create(JsDataView);
        dv.* = .{
            .buffer = buffer,
            .byte_offset = byte_offset,
            .byte_length = byte_length,
        };
        return dv;
    }

    pub fn newTypedArray(
        self: *Heap,
        kind: TypedArrayKind,
        buffer: *JsArrayBuffer,
        byte_offset: usize,
        length: usize,
    ) HeapError!*JsTypedArray {
        try self.countObj();
        const ta = try self.alloc().create(JsTypedArray);
        ta.* = .{
            .kind = kind,
            .buffer = buffer,
            .byte_offset = byte_offset,
            .length = length,
        };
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

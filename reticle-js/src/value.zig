//! Tagged JavaScript values, lexical environments, heap objects, and budgets.

const std = @import("std");
const array_mod = @import("value/array.zig");
const buffers = @import("value/buffers.zig");
const collections = @import("value/collections.zig");
const env_mod = @import("value/env.zig");
const function_mod = @import("value/function.zig");
const heap = @import("heap.zig");
const host_types = @import("value/host_types.zig");
const object_mod = @import("value/object.zig");
const property = @import("value/property.zig");
pub const string = @import("value/string.zig");
pub const internal = @import("value/internal.zig");
const suspended = @import("value/suspended.zig");

const JsTextDecoder = host_types.JsTextDecoder;
const JsTextEncoder = host_types.JsTextEncoder;
const JsWeakMap = collections.JsWeakMap;
const JsWeakSet = collections.JsWeakSet;

pub const numbers = @import("numbers.zig");
const bigint = @import("bigint.zig");
pub const HeapLimits = heap.HeapLimits;
pub const HeapError = heap.HeapError;
pub const Property = property.Property;
pub const StoredProperty = property.StoredProperty;
pub const SymbolProperty = property.SymbolProperty;
pub const PropDescriptorInput = property.PropDescriptorInput;
pub const ArrayIterState = object_mod.ArrayIterState;
pub const JsObject = object_mod.JsObject;
pub const sameKey = object_mod.sameKey;
pub const mergeElement = property.mergeElement;
pub const JsArray = array_mod.JsArray;
pub const JsFunction = function_mod.JsFunction;
pub const NativeFnPtr = function_mod.NativeFnPtr;
pub const JsNativeFn = function_mod.JsNativeFn;
pub const Cursor = collections.Cursor;
pub const Removals = collections.Removals;
pub const MapEntry = collections.MapEntry;
pub const JsMap = collections.JsMap;
pub const JsSet = collections.JsSet;
pub const JsGenerator = suspended.JsGenerator;
pub const AsyncGenAwaitPhase = suspended.AsyncGenAwaitPhase;
pub const AsyncGenRequestKind = suspended.AsyncGenRequestKind;
pub const JsAsyncGenerator = suspended.JsAsyncGenerator;
pub const PromiseReactionKind = suspended.PromiseReactionKind;
pub const AsyncFrame = suspended.AsyncFrame;
pub const PromiseReaction = suspended.PromiseReaction;
pub const JsPromise = suspended.JsPromise;
pub const JsRegExp = host_types.JsRegExp;
pub const SearchParamEntry = host_types.SearchParamEntry;
pub const JsUrlSearchParams = host_types.JsUrlSearchParams;
pub const JsUrl = host_types.JsUrl;
pub const JsArrayBuffer = buffers.JsArrayBuffer;
pub const JsDataView = buffers.JsDataView;
pub const TypedArrayKind = buffers.TypedArrayKind;
pub const JsTypedArray = buffers.JsTypedArray;
pub const Binding = env_mod.Binding;
pub const Env = env_mod.Env;
pub const Heap = heap.Heap;
pub const JsBigInt = bigint.JsBigInt;
pub const JsString = string.JsString;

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
        if (@abs(n) < 9007199254740992) return @truncate(@as(i64, @intFromFloat(n)));
        if (std.math.isNan(n) or std.math.isInf(n)) return 0;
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

    pub fn sameValue(a: Value, b: Value) bool {
        if (a == .number and b == .number and a.number == 0 and b.number == 0) {
            return std.math.signbit(a.number) == std.math.signbit(b.number);
        }
        return sameValueZero(a, b);
    }

    pub fn looseEquals(a: Value, b: Value) bool {
        if (std.meta.activeTag(a) == std.meta.activeTag(b)) return strictEquals(a, b);
        if (a.isNullish() or b.isNullish()) return a.isNullish() and b.isNullish();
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
            .array_buffer => |ab| try allocator.dupe(u8, if (ab.is_shared) "[object SharedArrayBuffer]" else "[object ArrayBuffer]"),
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

pub const JsProxy = struct {
    target: Value,
    handler: ?Value, // null when revoked
    /// Holds the private members and stands for the proxy in the `proto` of others.
    props: ?*JsObject = null,
};

pub const JsError = struct {
    name: []const u8,
    message: []const u8,
    errors: ?*JsArray = null,
    cause: ?Value = null,
    realm: u16 = 0,
    /// Null until script changes or inspects the own properties; from then on
    /// `props` also holds the message, cause and errors.
    props: ?*JsObject = null,
};

comptime {
    std.debug.assert(@sizeOf(Value) <= 16);
}

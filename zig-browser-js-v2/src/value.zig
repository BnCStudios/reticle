//! Tagged JavaScript values, lexical environments, heap objects, and budgets.

const std = @import("std");
const regexp = @import("regexp.zig");
const url = @import("url.zig");

pub const HeapLimits = struct {
    max_heap_objects: usize = 50_000,
    max_string_bytes: usize = 8 * 1024 * 1024,
};

pub const HeapError = error{
    OutOfMemory,
    HeapLimitExceeded,
    StringLimitExceeded,
};

pub const Value = union(enum) {
    undefined,
    null_val,
    bool_val: bool,
    number: f64,
    string: *JsString,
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
    err: *JsError,

    pub fn isTruthy(self: Value) bool {
        return switch (self) {
            .undefined, .null_val => false,
            .bool_val => |b| b,
            .number => |n| n != 0.0 and !std.math.isNan(n),
            .string => |s| s.bytes.len > 0,
            else => true,
        };
    }

    pub fn isNullish(self: Value) bool {
        return self == .undefined or self == .null_val;
    }

    pub fn typeOf(self: Value) []const u8 {
        return switch (self) {
            .undefined => "undefined",
            .null_val => "object",
            .bool_val => "boolean",
            .number => "number",
            .string => "string",
            .function, .native_fn => "function",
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

    pub fn strictEquals(a: Value, b: Value) bool {
        const ta = std.meta.activeTag(a);
        const tb = std.meta.activeTag(b);
        if (ta != tb) return false;
        return switch (a) {
            .undefined, .null_val => true,
            .bool_val => |va| va == b.bool_val,
            .number => |va| va == b.number,
            .string => |va| std.mem.eql(u8, va.bytes, b.string.bytes),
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
            .string => |s| try allocator.dupe(u8, s.bytes),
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
            .err => |e| try std.fmt.allocPrint(allocator, "{s}: {s}", .{ e.name, e.message }),
            .function => try allocator.dupe(u8, "[Function]"),
            .native_fn => try allocator.dupe(u8, "[NativeFunction]"),
            .map => try allocator.dupe(u8, "[object Map]"),
            .set => try allocator.dupe(u8, "[object Set]"),
            .promise => try allocator.dupe(u8, "[object Promise]"),
            .regexp => |r| try std.fmt.allocPrint(allocator, "/{s}/{s}", .{ r.source, r.flags_str }),
            .url => |u| try u.formatHrefAlloc(allocator),
            .url_search_params => |p| try p.formatAlloc(allocator),
            .object => try allocator.dupe(u8, "[object Object]"),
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

pub const Property = struct {
    key: []const u8,
    val: Value = .undefined,
    getter: ?Value = null,
    setter: ?Value = null,

    pub fn isAccessor(self: Property) bool {
        return self.getter != null or self.setter != null;
    }
};

pub const JsObject = struct {
    props: std.ArrayListUnmanaged(Property) = .empty,
    proto: ?*JsObject = null,
    frozen: bool = false,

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

    pub fn set(self: *JsObject, alloc: std.mem.Allocator, key: []const u8, val: Value) !void {
        if (self.frozen) return;
        for (self.props.items) |*p| {
            if (std.mem.eql(u8, p.key, key)) {
                p.val = val;
                p.getter = null;
                p.setter = null;
                return;
            }
        }
        const k = try alloc.dupe(u8, key);
        try self.props.append(alloc, .{ .key = k, .val = val });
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
        if (self.frozen) return false;
        for (self.props.items, 0..) |p, i| {
            if (std.mem.eql(u8, p.key, key)) {
                _ = self.props.orderedRemove(i);
                return true;
            }
        }
        return false;
    }
};

pub const JsArray = struct {
    items: std.ArrayListUnmanaged(Value) = .empty,
    props: ?*JsObject = null,
    frozen: bool = false,
};

pub const JsFunction = struct {
    name: []const u8 = "",
    chunk_index: u32,
    param_count: u16,
    has_rest: bool = false,
    is_arrow: bool = false,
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

pub const PromiseState = enum {
    pending,
    fulfilled,
    rejected,
};

pub const PromiseReactionKind = enum {
    then,
    finally,
    pass_through,
};

pub const PromiseReaction = struct {
    kind: PromiseReactionKind = .then,
    on_fulfilled: Value,
    on_rejected: Value,
    next_promise: *JsPromise,
    pass_fulfilled: bool = false,
    pass_arg: Value = .undefined,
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

pub const JsError = struct {
    name: []const u8,
    message: []const u8,
    errors: ?*JsArray = null,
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

    fn countObj(self: *Heap) HeapError!void {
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

    pub fn newPromise(self: *Heap) HeapError!*JsPromise {
        try self.countObj();
        const p = try self.alloc().create(JsPromise);
        p.* = .{};
        return p;
    }

    pub fn newRegExp(self: *Heap, pattern: []const u8, flags_str: []const u8) (HeapError || regexp.CompileError)!*JsRegExp {
        try self.countObj();
        const compiled = try regexp.compile(self.alloc(), pattern, flags_str);
        var fbuf: [4]u8 = undefined;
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

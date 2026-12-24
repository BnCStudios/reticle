const std = @import("std");
const array_mod = @import("value/array.zig");
const bigint = @import("bigint.zig");
const buffers = @import("value/buffers.zig");
const collections = @import("value/collections.zig");
const env_mod = @import("value/env.zig");
const function_mod = @import("value/function.zig");
const host_types = @import("value/host_types.zig");
const object_mod = @import("value/object.zig");
const regexp = @import("regexp.zig");
const suspended = @import("value/suspended.zig");
const string = @import("value/string.zig");
const url = @import("url.zig");
const value = @import("value.zig");

const AsyncFrame = suspended.AsyncFrame;
const Env = env_mod.Env;
const JsArray = array_mod.JsArray;
const JsArrayBuffer = buffers.JsArrayBuffer;
const JsAsyncGenerator = suspended.JsAsyncGenerator;
const JsDataView = buffers.JsDataView;
const JsError = value.JsError;
const JsFunction = function_mod.JsFunction;
const JsGenerator = suspended.JsGenerator;
const JsMap = collections.JsMap;
const JsNativeFn = function_mod.JsNativeFn;
const JsObject = object_mod.JsObject;
const JsPromise = suspended.JsPromise;
const JsProxy = value.JsProxy;
const JsRegExp = host_types.JsRegExp;
const JsSet = collections.JsSet;
const JsString = string.JsString;
const JsSymbol = value.JsSymbol;
const JsTextDecoder = host_types.JsTextDecoder;
const JsTextEncoder = host_types.JsTextEncoder;
const JsTypedArray = buffers.JsTypedArray;
const JsUrl = host_types.JsUrl;
const JsUrlSearchParams = host_types.JsUrlSearchParams;
const JsWeakMap = collections.JsWeakMap;
const JsWeakSet = collections.JsWeakSet;
const NativeFnPtr = function_mod.NativeFnPtr;
const TypedArrayKind = buffers.TypedArrayKind;
const Value = value.Value;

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

/// Passes allocations on and counts their size.
const Meter = struct {
    child: std.mem.Allocator,
    used: usize = 0,

    const Allocator = std.mem.Allocator;

    pub fn allocator(self: *Meter) Allocator {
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
    /// The empty string and those of one ASCII character, made once.
    empty: ?*JsString = null,
    chars: [128]?*JsString = @splat(null),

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

    /// A string of the characters in `bytes`, which are UTF-8 or WTF-8. What is not
    /// text in them becomes U+FFFD.
    pub fn newString(self: *Heap, bytes: []const u8) HeapError!*JsString {
        if (bytes.len > 1 or (bytes.len == 1 and bytes[0] >= 0x80)) return try self.newLongString(bytes);
        const shared = if (bytes.len == 0) &self.empty else &self.chars[bytes[0]];
        if (shared.* == null) shared.* = try self.newLongString(bytes);
        return shared.*.?;
    }

    fn newLongString(self: *Heap, bytes: []const u8) HeapError!*JsString {
        const shape = string.shapeOf(bytes);
        const text = try self.newText(shape.len);
        if (shape.changed) string.writeText(text, bytes) else @memcpy(text, bytes);
        const s = try self.alloc().create(JsString);
        s.* = .{ .bytes = text, .len = shape.units };
        return s;
    }

    /// Room for the bytes of a new string, counted as one.
    pub fn newText(self: *Heap, len: usize) HeapError![]u8 {
        if (len > self.limits.max_string_bytes -| self.string_bytes) return error.StringLimitExceeded;
        try self.countObj();
        const text = try self.alloc().alloc(u8, len);
        self.string_bytes += len;
        return text;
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
        const compiled = try self.alloc().create(regexp.Compiled);
        compiled.* = try regexp.compileWith(self.alloc(), self.meter.child, pattern, flags_str);
        var fbuf: regexp.Flags.Buffer = undefined;
        const canon = compiled.flags.formatCanonical(&fbuf);
        const owned_src = try regexp.sourceText(self.alloc(), pattern);
        const owned_flags = try self.alloc().dupe(u8, canon);
        const r = try self.alloc().create(JsRegExp);
        r.* = .{
            .source = owned_src,
            .flags_str = owned_flags,
            .compiled = compiled,
        };
        return r;
    }

    /// One with the same program, and without properties.
    pub fn copyRegExp(self: *Heap, re: *const JsRegExp) HeapError!*JsRegExp {
        try self.countObj();
        const r = try self.alloc().create(JsRegExp);
        r.* = .{ .source = re.source, .flags_str = re.flags_str, .compiled = re.compiled };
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

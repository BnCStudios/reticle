const std = @import("std");
const array_mod = @import("value/array.zig");
const bigint = @import("bigint.zig");
const buffers = @import("value/buffers.zig");
const cells_mod = @import("heap/cells.zig");
const collections = @import("value/collections.zig");
const env_mod = @import("value/env.zig");
const function_mod = @import("value/function.zig");
const keyed_list = @import("value/keyed_list.zig");
const host_types = @import("value/host_types.zig");
const object_mod = @import("value/object.zig");
const regexp = @import("regexp.zig");
const suspended = @import("value/suspended.zig");
const string = @import("value/string.zig");
const trace = @import("heap/trace.zig");
const url = @import("url.zig");
const value = @import("value.zig");

const AsyncFrame = suspended.AsyncFrame;
const Cell = cells_mod.Cell;
const Cells = cells_mod.Cells;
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
const Tracer = trace.Tracer;
const TypedArrayKind = buffers.TypedArrayKind;
const Value = value.Value;

/// These bound what is alive, together with what was not yet collected.
pub const HeapLimits = struct {
    /// Also the longest array.
    max_heap_objects: usize = 8_000_000,
    /// All memory of the heap, which includes the elements of arrays. Checked when
    /// an object is made, so one large allocation can pass it.
    max_heap_bytes: usize = 1024 * 1024 * 1024,
    max_string_bytes: usize = 8 * 1024 * 1024,
    max_array_buffer_bytes: usize = 16 * 1024 * 1024,
    max_single_array_buffer_bytes: usize = 4 * 1024 * 1024,
    max_bigint_limbs: usize = bigint.default_max_limbs,
    /// For tests: collect whenever that is possible and something was made, and
    /// overwrite what is freed. After many collections only now and then.
    stress: bool = stress_everywhere,
};

pub const HeapError = error{
    OutOfMemory,
    HeapLimitExceeded,
    StringLimitExceeded,
    ArrayBufferLimitExceeded,
};

/// Whether every test and program collects as `HeapLimits.stress` says. To run a
/// whole suite that way, change it for that run.
const stress_everywhere = false;

/// Memory is taken in blocks, so what `Heap.checkRoom` allows can be a few of them more.
const slack = 4 * cells_mod.page_len;

/// Longer texts are seldom names.
const max_name = @import("bytecode.zig").Record.max_name;

/// How much may be made before the first collection.
const first_bytes = 8 * 1024 * 1024;
const first_objects = 100_000;
/// Script that builds something up keeps most of what a collection looks at, and the next one
/// would look at it again. So when at least half of the objects and of the memory were alive, a heap
/// that is not large yet may grow by this many times that, but by no more than so many bytes or objects.
/// After any other collection it may double.
const building_growth = 4;
const max_building_bytes = 32 * 1024 * 1024;
const max_building_objects = 400_000;

pub const Heap = struct {
    /// Kept apart, as the heap itself is moved after it is made.
    cells: *Cells,
    limits: HeapLimits,
    /// The number of `Vm.realm`, which new objects get.
    realm: u16 = 0,
    /// Objects, text and buffers that are alive or not yet collected.
    object_count: usize = 0,
    string_bytes: usize = 0,
    array_buffer_bytes: usize = 0,
    /// What these and the memory in use must reach for the next collection.
    due_at: Usage,
    collections: usize = 0,
    /// `Cells.made` at the last collection.
    made_before: u64 = 0,
    /// Entries made in weak collections since the last collection.
    weak_entries: usize = 0,
    next_symbol_id: u64 = 1,
    /// The empty string and those of one unit below 256, made once.
    empty: ?*JsString = null,
    chars: [256]?*JsString = @splat(null),
    /// Names of properties that were used last, by their hash. Whoever asks for one of them gets the
    /// same text, so that comparing two names seldom looks at them. Forgotten at a collection.
    names: [256]?*JsString = @splat(null),

    /// Text of long strings that were joined last, the oldest at `next_growing`. This
    /// alone keeps none alive. See `string.concat`.
    growing: [16]string.Growing = @splat(.{}),
    next_growing: u4 = 0,

    const Usage = struct { memory: usize, objects: usize, text: usize, buffers: usize };

    pub fn init(backing: std.mem.Allocator, limits: HeapLimits) std.mem.Allocator.Error!Heap {
        const cells = try backing.create(Cells);
        cells.* = .{ .child = backing, .max_bytes = limits.max_heap_bytes +| slack };
        return .{ .cells = cells, .limits = limits, .due_at = dueAfter(limits, .{ .memory = 0, .objects = 0, .text = 0, .buffers = 0 }, false) };
    }

    pub fn deinit(self: *Heap) void {
        const backing = self.cells.child;
        self.cells.deinit();
        backing.destroy(self.cells);
        self.* = undefined;
    }

    /// Memory that is there until nothing leads to it any more. Freeing it does nothing.
    /// Without room for it there is `error.OutOfMemory`; see `reasonFor`.
    pub fn alloc(self: *Heap) std.mem.Allocator {
        self.keepLimit();
        return self.cells.allocator();
    }

    fn keepLimit(self: *Heap) void {
        self.cells.max_bytes = self.limits.max_heap_bytes +| slack;
    }

    /// `err`, or what is behind it: `error.OutOfMemory` can mean that the limit is reached.
    pub fn reasonFor(self: *Heap, err: anytype) @TypeOf(err) {
        if (err != error.OutOfMemory or !self.cells.has_refused) return err;
        self.cells.has_refused = false;
        return self.full(error.HeapLimitExceeded);
    }

    /// The string of one unit, if there was need for it before.
    pub fn knownChar(self: *const Heap, unit: u16) ?Value {
        return if (unit < self.chars.len) if (self.chars[unit]) |s| .{ .string = s } else null else null;
    }

    /// Whether enough was made since the last collection for another.
    pub fn isDue(self: *const Heap) bool {
        if (self.limits.stress) {
            @branchHint(.unlikely);
            return self.isDueUnderStress();
        }
        return self.cells.used_bytes >= self.due_at.memory or self.object_count >= self.due_at.objects or
            self.string_bytes >= self.due_at.text or self.array_buffer_bytes >= self.due_at.buffers;
    }

    /// To be called for every entry of a weak collection. Those with a dead key are
    /// in the way of others, but hardly show in the memory in use.
    pub fn noteWeak(self: *Heap) void {
        self.weak_entries += 1;
        if (self.weak_entries >= @max(4096, self.object_count / 16)) self.hurry();
    }

    /// Collect at the next chance, as something outside the heap runs out that only
    /// a collection brings back.
    pub fn hurry(self: *Heap) void {
        self.due_at.memory = 0;
    }

    fn isDueUnderStress(self: *const Heap) bool {
        const made = self.cells.made - self.made_before;
        // Long scripts would take forever.
        return made > (if (self.collections < 1000) 0 else self.collections / 4);
    }

    /// Tells how much was found alive.
    pub fn noteCollected(self: *Heap, objects: usize, string_bytes: usize, buffer_bytes: usize) void {
        // Less memory than `due_at` was in use, or hardly more. After `hurry` it is not known how much.
        const due = self.due_at.memory;
        const is_building = objects >= self.object_count / 2 and due > 0 and self.cells.used_bytes >= due / 2;
        self.object_count = objects;
        self.string_bytes = string_bytes;
        self.array_buffer_bytes = buffer_bytes;
        self.collections += 1;
        self.made_before = self.cells.made;
        self.weak_entries = 0;
        self.due_at = dueAfter(self.limits, self.usage(), is_building);
    }

    /// Put off a collection that could not be done.
    pub fn notePutOff(self: *Heap) void {
        self.made_before = self.cells.made;
        self.weak_entries = 0;
        self.due_at = dueAfter(self.limits, self.usage(), false);
    }

    fn usage(self: *const Heap) Usage {
        return .{ .memory = self.cells.used_bytes, .objects = self.object_count, .text = self.string_bytes, .buffers = self.array_buffer_bytes };
    }

    /// When as much was made as is alive, or more by a script that builds something up, or half of
    /// what a limit leaves. Never before a 32nd of the limit, as a nearly full heap would collect
    /// all the time.
    fn dueAfter(limits: HeapLimits, live: Usage, is_building: bool) Usage {
        const next = struct {
            fn next(used: usize, first: usize, building: usize, limit: usize) usize {
                const wanted = @max(used, first, @min(used *| building_growth, building));
                return used +| @min(wanted, @max((limit -| used) / 2, limit / 32));
            }
        }.next;
        return .{
            .memory = next(live.memory, first_bytes, if (is_building) max_building_bytes else 0, limits.max_heap_bytes),
            .objects = next(live.objects, first_objects, if (is_building) max_building_objects else 0, limits.max_heap_objects),
            .text = next(live.text, first_bytes, 0, limits.max_string_bytes),
            .buffers = next(live.buffers, first_bytes, 0, limits.max_array_buffer_bytes),
        };
    }

    /// The error for something that has no room, which collecting may make.
    fn full(self: *Heap, err: HeapError) HeapError {
        self.hurry();
        return err;
    }

    pub fn countObj(self: *Heap) HeapError!void {
        if (self.object_count >= self.limits.max_heap_objects or self.cells.held_bytes > self.limits.max_heap_bytes) return self.full(error.HeapLimitExceeded);
        self.object_count += 1;
    }

    /// To be called before one more element goes into `list`, a list of the heap: when
    /// nothing else is made meanwhile, `countObj` does not notice how much it takes.
    pub fn checkGrowth(self: *Heap, list: anytype) HeapError!void {
        const len = list.items.len;
        if (len < list.capacity) return;
        try self.checkRoom((len +| len / 2) *| @sizeOf(@TypeOf(list.items[0])));
    }

    /// `checkGrowth` for `bytes` that are about to be taken at once.
    pub fn checkRoom(self: *Heap, bytes: usize) HeapError!void {
        if (self.cells.held_bytes +| self.cells.temporary_bytes +| bytes > self.limits.max_heap_bytes) return self.full(error.HeapLimitExceeded);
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

    /// `newString` for what is often the name of a property.
    pub fn newName(self: *Heap, bytes: []const u8) HeapError!*JsString {
        if (bytes.len < 2 or bytes.len > max_name) return try self.newString(bytes);
        const place = &self.names[@as(u8, @truncate(keyed_list.textHash(bytes)))];
        if (place.*) |known| if (known.bytes.len == bytes.len and (known.bytes.ptr == bytes.ptr or std.mem.eql(u8, known.bytes, bytes))) return known;
        const made = try self.newLongString(bytes);
        // Bytes that are no text become others.
        if (made.bytes.len == bytes.len) place.* = made;
        return made;
    }

    /// The text of a name for a property to keep. `bytes` are those of a string.
    pub fn keepName(self: *Heap, bytes: []const u8) HeapError![]const u8 {
        return if (bytes.len <= max_name) (try self.newName(bytes)).bytes else try self.alloc().dupe(u8, bytes);
    }

    /// `newString` for what is known to be ASCII, more than one byte of it.
    pub fn newAscii(self: *Heap, bytes: []const u8) HeapError!*JsString {
        const text = try self.newText(bytes.len);
        @memcpy(text, bytes);
        const s = try self.alloc().create(JsString);
        s.* = .{ .bytes = text, .len = bytes.len };
        return s;
    }

    pub fn checkText(self: *Heap, len: usize) HeapError!void {
        if (len > self.limits.max_string_bytes -| self.string_bytes) return self.full(error.StringLimitExceeded);
    }

    /// Room for the bytes of a new string, counted as one.
    pub fn newText(self: *Heap, len: usize) HeapError![]u8 {
        try self.checkText(len);
        try self.countObj();
        return try self.takeText(len);
    }

    /// Memory for text that was checked against the limit.
    pub fn takeText(self: *Heap, len: usize) HeapError![]u8 {
        const text = try self.alloc().alloc(u8, len);
        if (len > 0) self.string_bytes += textSize(Cells.cellAt(@intFromPtr(text.ptr)), len);
        return text;
    }

    /// What `len` bytes of text in `cell` count for. Strings can share a long text and
    /// can have room behind them, so what is in a large cell counts as all of it, once.
    pub fn textSize(cell: Cell, len: usize) usize {
        return if (cell.block.cell >= string.long) cell.block.cell else len;
    }

    pub fn newSymbol(self: *Heap, description: ?[]const u8) HeapError!*JsSymbol {
        if (description) |d| {
            if (self.string_bytes + d.len > self.limits.max_string_bytes) {
                return self.full(error.StringLimitExceeded);
            }
        }
        try self.countObj();
        const owned_desc: ?[]const u8 = if (description) |d| blk: {
            const text = try self.takeText(d.len);
            @memcpy(text, d);
            break :blk text;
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
        o.* = .{ .proto = proto, .realm = self.realm };
        return o;
    }

    pub fn newArray(self: *Heap) HeapError!*JsArray {
        try self.countObj();
        const a = try self.alloc().create(JsArray);
        a.* = .{ .realm = self.realm };
        return a;
    }

    pub fn newFunction(self: *Heap, func: JsFunction) HeapError!*JsFunction {
        try self.countObj();
        const f = try self.alloc().create(JsFunction);
        f.* = func;
        f.realm = self.realm;
        return f;
    }

    pub fn newNativeFn(self: *Heap, name: []const u8, func: NativeFnPtr, ctx: ?*anyopaque) HeapError!*JsNativeFn {
        // Without its type such a context would be collected: that takes `newClosure`.
        if (std.debug.runtime_safety) if (ctx) |ptr| std.debug.assert(self.cells.find(@intFromPtr(ptr)) == null);
        try self.countObj();
        const f = try self.alloc().create(JsNativeFn);
        f.* = .{ .name = try self.alloc().dupe(u8, name), .func = func, .ctx = ctx, .realm = self.realm };
        return f;
    }

    /// A built-in function that is not a constructor.
    pub fn newBuiltin(self: *Heap, name: []const u8, func: NativeFnPtr, ctx: ?*anyopaque, length: u8) HeapError!*JsNativeFn {
        const f = try self.newNativeFn(name, func, ctx);
        f.length = length;
        f.is_constructor = false;
        return f;
    }

    /// A built-in function whose `ctx` is an object of the heap, which it keeps alive.
    pub fn newClosure(self: *Heap, name: []const u8, func: NativeFnPtr, ctx: anytype, length: u8) HeapError!*JsNativeFn {
        const f = try self.newBuiltin(name, func, null, length);
        f.ctx = @ptrCast(ctx);
        f.trace_ctx = struct {
            fn call(held: *anyopaque, tracer: *Tracer) void {
                tracer.visit(@as(@TypeOf(ctx), @ptrCast(@alignCast(held))));
            }
        }.call;
        return f;
    }

    pub fn newMap(self: *Heap) HeapError!*JsMap {
        try self.countObj();
        const m = try self.alloc().create(JsMap);
        m.* = .{ .realm = self.realm };
        return m;
    }

    pub fn newSet(self: *Heap) HeapError!*JsSet {
        try self.countObj();
        const s = try self.alloc().create(JsSet);
        s.* = .{ .realm = self.realm };
        return s;
    }

    pub fn newWeakMap(self: *Heap) HeapError!*JsWeakMap {
        try self.countObj();
        const m = try self.alloc().create(JsWeakMap);
        m.* = .{ .realm = self.realm };
        return m;
    }

    pub fn newWeakSet(self: *Heap) HeapError!*JsWeakSet {
        try self.countObj();
        const s = try self.alloc().create(JsWeakSet);
        s.* = .{ .realm = self.realm };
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
        p.* = .{ .realm = self.realm };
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
            return self.full(error.ArrayBufferLimitExceeded);
        }
        try self.countObj();
        const buf = try self.alloc().alloc(u8, capacity);
        @memset(buf, 0);
        const ab = try self.alloc().create(JsArrayBuffer);
        ab.* = .{ .bytes = buf[0..byte_length], .max_len = max_len, .realm = self.realm };
        self.array_buffer_bytes += capacity;
        return ab;
    }

    /// Without a length the view follows the length of the buffer.
    pub fn newDataView(self: *Heap, buffer: *JsArrayBuffer, byte_offset: usize, byte_length: ?usize) HeapError!*JsDataView {
        try self.countObj();
        const dv = try self.alloc().create(JsDataView);
        dv.* = .{ .buffer = buffer, .byte_offset = byte_offset, .fixed_length = byte_length, .realm = self.realm };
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
        ta.* = .{ .kind = kind, .buffer = buffer, .byte_offset = byte_offset, .fixed_length = length, .realm = self.realm };
        return ta;
    }

    pub fn newTextEncoder(self: *Heap) HeapError!*JsTextEncoder {
        try self.countObj();
        const te = try self.alloc().create(JsTextEncoder);
        te.* = .{ .realm = self.realm };
        return te;
    }

    pub fn newTextDecoder(self: *Heap, fatal: bool, ignore_bom: bool) HeapError!*JsTextDecoder {
        try self.countObj();
        const td = try self.alloc().create(JsTextDecoder);
        td.* = .{ .fatal = fatal, .ignore_bom = ignore_bom, .realm = self.realm };
        return td;
    }

    pub fn newRegExp(self: *Heap, pattern: []const u8, flags_str: []const u8) (HeapError || regexp.CompileError)!*JsRegExp {
        try self.countObj();
        const compiled = try self.alloc().create(regexp.Compiled);
        compiled.* = try regexp.compileWith(self.alloc(), self.cells.child, pattern, flags_str);
        var fbuf: regexp.Flags.Buffer = undefined;
        const canon = compiled.flags.formatCanonical(&fbuf);
        const owned_src = try regexp.sourceText(self.alloc(), pattern);
        const owned_flags = try self.alloc().dupe(u8, canon);
        const r = try self.alloc().create(JsRegExp);
        r.* = .{
            .source = owned_src,
            .flags_str = owned_flags,
            .compiled = compiled,
            .realm = self.realm,
        };
        return r;
    }

    /// One with the same program, and without properties.
    pub fn copyRegExp(self: *Heap, re: *const JsRegExp) HeapError!*JsRegExp {
        try self.countObj();
        const r = try self.alloc().create(JsRegExp);
        r.* = .{ .source = re.source, .flags_str = re.flags_str, .compiled = re.compiled, .realm = self.realm };
        return r;
    }

    pub fn newUrlSearchParams(self: *Heap) HeapError!*JsUrlSearchParams {
        try self.countObj();
        const p = try self.alloc().create(JsUrlSearchParams);
        p.* = .{ .realm = self.realm };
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
            .realm = self.realm,
        };
        return u;
    }

    pub fn newError(self: *Heap, name: []const u8, message: []const u8) HeapError!*JsError {
        try self.countObj();
        const e = try self.alloc().create(JsError);
        e.* = .{
            .name = try self.alloc().dupe(u8, name),
            .message = try self.alloc().dupe(u8, message),
            .realm = self.realm,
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

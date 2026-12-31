//! Finds everything that can still be reached. How to go on from a value follows
//! from its type: every pointer, slice, list and map in it is followed, so a new
//! field needs nothing here.

const builtin = @import("builtin");
const std = @import("std");
const bytecode = @import("../bytecode.zig");
const buffers = @import("../value/buffers.zig");
const cells_mod = @import("cells.zig");
const collections = @import("../value/collections.zig");
const function = @import("../value/function.zig");
const host_types = @import("../value/host_types.zig");
const internal = @import("../value/internal.zig");
const Module = @import("../modules.zig").Module;
const realm_mod = @import("../realm.zig");
const units_mod = @import("../vm/units.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Cell = cells_mod.Cell;
const Heap = @import("../heap.zig").Heap;
const Cells = cells_mod.Cells;
const Clock = @import("../dates/clock.zig").Clock;
const Value = value.Value;

/// What the limit on heap objects counts, as `Heap.countObj` does.
const counted = .{
    value.JsString,           value.JsSymbol,         value.JsBigInt,        value.JsObject,
    value.JsArray,            value.JsFunction,       value.JsNativeFn,      value.JsMap,
    value.JsSet,              collections.JsWeakMap,  collections.JsWeakSet, value.JsProxy,
    value.JsGenerator,        value.JsAsyncGenerator, value.JsPromise,       value.AsyncFrame,
    value.JsArrayBuffer,      value.JsDataView,       value.JsTypedArray,    host_types.JsTextEncoder,
    host_types.JsTextDecoder, value.JsRegExp,         value.JsUrl,           value.JsUrlSearchParams,
    value.JsError,            value.Env,
};

fn isCounted(comptime T: type) bool {
    inline for (counted) |C| if (T == C) return true;
    return false;
}

fn hasCode(comptime T: type) bool {
    return T == value.JsFunction or T == value.JsGenerator or T == value.JsAsyncGenerator or T == value.AsyncFrame;
}

fn isList(comptime T: type) bool {
    return @hasField(T, "items") and @hasField(T, "capacity") and @hasDecl(T, "Slice");
}

fn isMap(comptime T: type) bool {
    return @hasField(T, "metadata") and @hasDecl(T, "KV");
}

/// Whether a `T` can lead to memory of the heap.
fn holds(comptime T: type) bool {
    @setEvalBranchQuota(100_000);
    // What belongs to the engine is reached from the roots.
    if (T == *vm_mod.Vm or T == *const vm_mod.Vm or T == Clock) return false;
    return switch (@typeInfo(T)) {
        .pointer => |p| switch (p.size) {
            .one => switch (@typeInfo(p.child)) {
                .@"fn" => false,
                .@"opaque" => @compileError("what this points to must have a type, to be found when memory is collected"),
                else => true,
            },
            .slice => true,
            .many => !holds(p.child) or @compileError("a pointer without a length: " ++ @typeName(T)),
            .c => @compileError("a pointer of C"),
        },
        .optional => |o| holds(o.child),
        .array => |a| holds(a.child),
        .@"struct" => |s| s.layout != .@"packed" and (isList(T) or isMap(T) or T == std.DynamicBitSetUnmanaged or
            T == internal.Internal or for (0..s.field_names.len) |i|
        {
            if (fieldHolds(T, i)) break true;
        } else false),
        .@"union" => |u| for (u.field_types) |F| {
            if (holds(F)) break true;
        } else false,
        else => false,
    };
}

fn fieldHolds(comptime T: type, comptime i: usize) bool {
    const s = @typeInfo(T).@"struct";
    // `trace_ctx` goes on from that one.
    if (T == function.JsNativeFn and std.mem.eql(u8, s.field_names[i], "ctx")) return false;
    return !s.field_attrs[i].@"comptime" and holds(s.field_types[i]);
}

/// Whether a `T` leads to nothing but text and numbers, so that it can be done at once.
fn isShallow(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => |s| for (s.field_types, 0..) |Field, i| {
            if (!fieldHolds(T, i)) continue;
            const F = switch (@typeInfo(Field)) {
                .optional => |o| o.child,
                else => Field,
            };
            if (@typeInfo(F) != .pointer or @typeInfo(F).pointer.size == .one or holds(@typeInfo(F).pointer.child)) break false;
        } else true,
        else => false,
    };
}

pub const Tracer = struct {
    allocator: std.mem.Allocator,
    cells: *Cells,
    units: *units_mod.Units,
    chunks: []const bytecode.Chunk,
    realms: []const ?*realm_mod.Realm,
    /// Cells that are marked, but not what they lead to.
    work: std.ArrayListUnmanaged(Item) = .empty,
    /// Without memory for the lists here nothing may be swept.
    failed: bool = false,
    objects: usize = 0,
    string_bytes: usize = 0,
    buffer_bytes: usize = 0,

    weak_maps: std.ArrayListUnmanaged(*collections.JsWeakMap) = .empty,
    weak_sets: std.ArrayListUnmanaged(*collections.JsWeakSet) = .empty,
    weak_refs: std.ArrayListUnmanaged(*internal.Weak) = .empty,
    observers: std.ArrayListUnmanaged(internal.Internal) = .empty,
    /// What the objects of the host that were reached stand for, until `Host.extend` takes it.
    for_host: std.ArrayListUnmanaged(u32) = .empty,
    /// Values that count once the cell at this address is marked: a place in `waiting`.
    awaited: std.AutoHashMapUnmanaged(usize, u32) = .empty,
    waiting: std.ArrayListUnmanaged(struct { val: Value, next: ?u32 }) = .empty,
    /// The first places of values whose cell is marked by now.
    woken: std.ArrayListUnmanaged(u32) = .empty,

    const Item = struct { ptr: *const anyopaque, scan: *const fn (*Tracer, *const anyopaque) void };

    pub fn deinit(self: *Tracer) void {
        self.work.deinit(self.allocator);
        self.weak_maps.deinit(self.allocator);
        self.weak_sets.deinit(self.allocator);
        self.weak_refs.deinit(self.allocator);
        self.observers.deinit(self.allocator);
        self.for_host.deinit(self.allocator);
        self.awaited.deinit(self.allocator);
        self.waiting.deinit(self.allocator);
        self.woken.deinit(self.allocator);
        self.* = undefined;
    }

    /// `held` can still be used, and so can everything it leads to: a value, a
    /// pointer to a heap object, or any struct, list or tuple of those.
    pub fn visit(self: *Tracer, held: anytype) void {
        self.scan(@TypeOf(held), &held);
    }

    /// The code of `chunk` can still run, and with it that of its unit.
    pub fn useCode(self: *Tracer, chunk: u32) void {
        const unit = self.units.use(self.cells, chunk) orelse return;
        self.useRealm(self.chunks[unit.base].realm);
        for (self.chunks[unit.base..][0..unit.len]) |code| {
            for (code.consts) |*constant| switch (constant.*) {
                .regex => |regex| self.visit(regex.made),
                .made_string => |string| self.visit(string.made),
                .record => |record| if (record.is_made) for (record.keys) |key| self.visit(key),
                else => {},
            };
        }
    }

    inline fn useRealm(self: *Tracer, id: u16) void {
        if (!self.realms[id].?.is_used) realm_mod.use(self, id);
    }

    /// Go through everything that the visited values lead to.
    pub fn drain(self: *Tracer) void {
        while (!self.failed) {
            if (self.work.pop()) |item| {
                item.scan(self, item.ptr);
            } else {
                var place: ?u32 = self.woken.pop() orelse return;
                while (place) |i| {
                    const entry = self.waiting.items[i];
                    self.visit(entry.val);
                    place = entry.next;
                }
            }
        }
    }

    /// Whether `held`, a value or a pointer to a heap object, was reached. Final
    /// only after everything has been visited.
    pub fn isLive(self: *const Tracer, held: anytype) bool {
        _ = self;
        const address = if (@TypeOf(held) == Value) addressOf(held) orelse return true else @intFromPtr(held);
        return Cells.cellAt(address).isMarked();
    }

    /// Whether the memory at `address` was reached.
    pub fn isLiveAt(self: *const Tracer, address: usize) bool {
        const cell = self.cells.find(address) orelse return true;
        return cell.isMarked();
    }

    /// `held` can be used for as long as `key` can.
    pub fn visitWhile(self: *Tracer, key: Value, held: Value) void {
        if (addressOf(held) == null) return;
        if (self.isLive(key)) return self.visit(held);
        self.wait(addressOf(key).?, held) catch {
            self.failed = true;
        };
    }

    fn wait(self: *Tracer, address: usize, held: Value) !void {
        try self.waiting.ensureUnusedCapacity(self.allocator, 1);
        const first = try self.awaited.getOrPut(self.allocator, address);
        self.waiting.appendAssumeCapacity(.{ .val = held, .next = if (first.found_existing) first.value_ptr.* else null });
        first.value_ptr.* = @intCast(self.waiting.items.len - 1);
    }

    fn wake(self: *Tracer, address: usize) void {
        const first = self.awaited.fetchRemove(address) orelse return;
        // Not visited here: each value can be what the next one waits for.
        self.note(&self.woken, first.value);
    }

    pub fn noteForHost(self: *Tracer, number: u32) void {
        self.note(&self.for_host, number);
    }

    fn note(self: *Tracer, list: anytype, item: anytype) void {
        list.append(self.allocator, item) catch {
            self.failed = true;
        };
    }

    fn scan(self: *Tracer, comptime T: type, ptr: *const T) void {
        if (comptime !holds(T)) return;
        switch (@typeInfo(T)) {
            .pointer => |p| switch (p.size) {
                .one => self.reach(p.child, ptr.*),
                .slice => self.scanSlice(p.child, ptr.*),
                else => self.buffer(ptr.*),
            },
            .optional => |o| if (ptr.*) |*held| self.scan(o.child, held),
            .array => |a| for (ptr) |*held| self.scan(a.child, held),
            .@"union" => switch (ptr.*) {
                inline else => |*held| self.scan(@TypeOf(held.*), held),
            },
            .@"struct" => |s| {
                if (comptime isList(T)) {
                    if (ptr.capacity > 0) self.buffer(ptr.items.ptr);
                    return self.scanAll(@TypeOf(ptr.items[0]), ptr.items);
                }
                if (comptime isMap(T)) return self.scanMap(T, ptr);
                if (comptime T == std.DynamicBitSetUnmanaged) return if (ptr.bit_length > 0) self.buffer(ptr.masks);
                if (comptime T == internal.Internal) return self.scanInternal(ptr.*);
                if (comptime T == internal.Weak) return self.note(&self.weak_refs, @constCast(ptr));
                if (comptime T == collections.JsWeakMap) return self.scanWeakMap(@constCast(ptr));
                if (comptime T == collections.JsWeakSet) return self.scanWeakSet(@constCast(ptr));
                if (comptime T == buffers.JsArrayBuffer) if (!ptr.detached) self.buffer(ptr.bytes.ptr);
                if (comptime T == function.JsNativeFn) if (ptr.trace_ctx) |trace| trace(ptr.ctx.?, self);
                if (comptime isCounted(T) and @hasField(T, "realm")) self.useRealm(ptr.realm);
                if (comptime hasCode(T)) self.useCode(ptr.chunk_index);
                if (comptime T == Module) if (ptr.waitingCode()) |chunk| self.useCode(chunk);
                inline for (s.field_names, s.field_types, 0..) |name, F, i| {
                    if (comptime fieldHolds(T, i)) self.scan(F, &@field(ptr, name));
                }
            },
            else => comptime unreachable,
        }
    }

    fn scanSlice(self: *Tracer, comptime T: type, slice: []const T) void {
        if (slice.len == 0) return;
        if (T == u8) return self.longText(slice);
        self.buffer(slice.ptr);
        self.scanAll(T, slice);
    }

    fn scanAll(self: *Tracer, comptime T: type, items: []const T) void {
        if (comptime !holds(T)) return;
        for (items) |*item| self.scan(T, item);
    }

    fn scanMap(self: *Tracer, comptime T: type, map: *const T) void {
        self.buffer(map.metadata orelse return);
        var it = map.iterator();
        while (it.next()) |entry| {
            self.scan(@TypeOf(entry.key_ptr.*), entry.key_ptr);
            self.scan(@TypeOf(entry.value_ptr.*), entry.value_ptr);
        }
    }

    fn scanInternal(self: *Tracer, held: internal.Internal) void {
        if (held.kind.collected != null) self.note(&self.observers, held);
        held.kind.trace(held.data, self);
    }

    fn scanWeakMap(self: *Tracer, map: *collections.JsWeakMap) void {
        self.visit(map.props);
        const items = map.entries.items;
        if (items.capacity == 0) return;
        self.buffer(items.items.ptr);
        self.visit(map.entries.table);
        self.note(&self.weak_maps, map);
        for (items.items) |entry| self.visitWhile(entry.key, entry.val);
    }

    fn scanWeakSet(self: *Tracer, set: *collections.JsWeakSet) void {
        self.visit(set.props);
        if (set.items.items.capacity == 0) return;
        self.buffer(set.items.items.items.ptr);
        self.visit(set.items.table);
        self.note(&self.weak_sets, set);
    }

    /// Mark the memory that `ptr` points into, when it is of the heap.
    pub fn buffer(self: *Tracer, ptr: anytype) void {
        const cell = self.cells.find(@intFromPtr(ptr)) orelse return;
        _ = cell.mark();
    }

    /// Mark text, and count all of its cell the first time when strings can share it.
    fn longText(self: *Tracer, text: []const u8) void {
        const cell = self.cells.find(@intFromPtr(text.ptr)) orelse return;
        if (cell.mark() and cell.block.cell >= value.string.long) self.string_bytes += cell.block.cell;
    }

    /// Mark the text of a string or symbol, and count it as `Heap.takeText` does.
    fn countText(self: *Tracer, text: []const u8) void {
        if (text.len == 0) return;
        const cell = self.cells.find(@intFromPtr(text.ptr)) orelse return;
        if (cell.mark() or cell.block.cell < value.string.long) self.string_bytes += Heap.textSize(cell, text.len);
    }

    fn reach(self: *Tracer, comptime T: type, ptr: *const T) void {
        const address = @intFromPtr(ptr);
        // Heap objects are always in cells; anything else may belong to the host.
        const cell = if (comptime isCounted(T)) Cells.cellAt(address) else self.cells.find(address) orelse return;
        if (builtin.mode == .debug) std.debug.assert(self.cells.find(address) != null);
        if (!cell.mark()) return;
        if (comptime isCounted(T)) self.objects += 1;
        if (comptime T == value.JsSymbol) if (ptr.description) |text| self.countText(text);
        if (comptime T == value.JsString) {
            self.countText(ptr.bytes);
            if (ptr.wide) |wide| self.buffer(wide);
        }
        if (comptime T == value.JsArrayBuffer) self.buffer_bytes += ptr.max_len orelse ptr.bytes.len;
        if (self.awaited.count() > 0) self.wake(address);
        if (comptime T == value.JsString or !holds(T)) return;
        if (comptime isShallow(T)) return self.scan(T, ptr);
        self.note(&self.work, Item{ .ptr = ptr, .scan = struct {
            fn call(tracer: *Tracer, held: *const anyopaque) void {
                tracer.scan(T, @ptrCast(@alignCast(held)));
            }
        }.call });
    }
};

/// Where the object of `val` is; null for a value that is not on the heap.
fn addressOf(val: Value) ?usize {
    return switch (val) {
        inline else => |held| if (@typeInfo(@TypeOf(held)) == .pointer) @intFromPtr(held) else null,
    };
}

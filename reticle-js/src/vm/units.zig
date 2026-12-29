//! Compiled scripts. The code of one goes when no function, no suspended call and
//! no running one can get back to it.

const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const cells_mod = @import("../heap/cells.zig");
const compiler = @import("../compiler.zig");

const Allocator = std.mem.Allocator;
const Cells = cells_mod.Cells;
const Chunks = std.ArrayListUnmanaged(bytecode.Chunk);

/// The memory of one unit. It lies in cells of the heap, because names in the
/// code are also the names of variables and functions, which can outlive it.
const Memory = struct {
    cells: Allocator,
    list_allocator: Allocator,
    parts: std.ArrayListUnmanaged([*]u8) = .empty,

    fn allocator(self: *Memory) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = Allocator.noFree } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Memory = @ptrCast(@alignCast(ctx));
        self.parts.ensureUnusedCapacity(self.list_allocator, 1) catch return null;
        const part = self.cells.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.parts.appendAssumeCapacity(part);
        return part;
    }
};

const Unit = struct {
    /// The number of its first chunk.
    base: u32,
    len: u32,
    parts: std.ArrayListUnmanaged([*]u8),
    is_used: bool = false,
};

pub const Units = struct {
    allocator: Allocator,
    /// In the order of `base`.
    list: std.ArrayListUnmanaged(Unit) = .empty,
    /// Where in `list` to look for room.
    first_place: usize = 0,

    pub fn deinit(self: *Units) void {
        for (self.list.items) |*unit| unit.parts.deinit(self.allocator);
        self.list.deinit(self.allocator);
    }

    pub const Range = struct { base: u32, len: u32 };

    /// Compile a script into `chunks`; returns which of them are its own, first the script.
    pub fn add(self: *Units, chunks: *Chunks, cells: *Cells, prog: *const ast.Program, kind: compiler.Kind) compiler.Error!Range {
        var memory: Memory = .{ .cells = cells.allocator(), .list_allocator = self.allocator };
        errdefer memory.parts.deinit(self.allocator);
        const compiled = try compiler.compileAs(memory.allocator(), self.allocator, prog, kind);
        const len: u32 = @intCast(compiled.chunks.len);

        try self.list.ensureUnusedCapacity(self.allocator, 1);
        const place, const base = self.findRoom(len);
        const end = base + len;
        if (end > chunks.items.len) try chunks.resize(self.allocator, end);
        // The chunks of a unit refer to each other by number.
        for (compiled.chunks, chunks.items[base..end]) |chunk, *slot| {
            for (chunk.consts) |*constant| {
                if (constant.* == .func_proto) constant.func_proto.chunk_index += base;
            }
            slot.* = chunk;
        }
        self.list.insertAssumeCapacity(place, .{ .base = base, .len = len, .parts = memory.parts });
        self.first_place = place + 1;
        return .{ .base = base, .len = len };
    }

    /// The next gap for `len` chunks: a place in `list` and a number.
    fn findRoom(self: *const Units, len: u32) struct { usize, u32 } {
        const start = self.first_place;
        var base: u32 = if (start == 0) 0 else self.list.items[start - 1].base + self.list.items[start - 1].len;
        for (self.list.items[start..], start..) |unit, i| {
            if (unit.base - base >= len) return .{ i, base };
            base = unit.base + unit.len;
        }
        return .{ self.list.items.len, base };
    }

    /// The code of `chunk` can still run. Returns the chunks of its unit the first time.
    pub fn use(self: *Units, cells: *const Cells, chunk: u32) ?Range {
        const place = std.sort.upperBound(Unit, self.list.items, chunk, struct {
            fn order(wanted: u32, unit: Unit) std.math.Order {
                return std.math.order(wanted, unit.base);
            }
        }.order);
        const unit = &self.list.items[place - 1];
        if (unit.is_used) return null;
        unit.is_used = true;
        for (unit.parts.items) |part| _ = cells.find(@intFromPtr(part)).?.mark();
        return .{ .base = unit.base, .len = unit.len };
    }

    /// Forget what was not used, or only that it was used.
    pub fn sweep(self: *Units, chunks: *Chunks, forget: bool) void {
        var kept: usize = 0;
        for (self.list.items) |*unit| {
            if (forget and !unit.is_used) {
                unit.parts.deinit(self.allocator);
                @memset(chunks.items[unit.base..][0..unit.len], .{ .code = &.{}, .consts = &.{} });
                continue;
            }
            unit.is_used = false;
            self.list.items[kept] = unit.*;
            kept += 1;
        }
        self.list.items.len = kept;
        self.first_place = 0;
        chunks.items.len = if (kept == 0) 0 else self.list.items[kept - 1].base + self.list.items[kept - 1].len;
    }
};

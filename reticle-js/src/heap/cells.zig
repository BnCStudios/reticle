//! Memory in cells that can be marked, and that a sweep takes back when they are
//! not. Freeing one cell does nothing: script values may still share it, and only
//! the marking knows.

const std = @import("std");

const Alignment = std.mem.Alignment;
const Allocator = std.mem.Allocator;

/// Blocks start at multiples of this, which is also the size of most.
pub const page_len = 32 * 1024;
const min_cell = 16;
const max_words = page_len / min_cell / 64;
/// Multiples of 16 that fill a block well.
const sizes = [_]u16{ 16, 32, 48, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 640, 768, 1024, 1328, 2000, 2672, 4016, 8032 };
/// The class for each number of 16-byte units, so that finding it is one step.
const class_of_units = blk: {
    @setEvalBranchQuota(20_000);
    var table: [sizes[sizes.len - 1] / min_cell + 1]u8 = undefined;
    var class: u8 = 0;
    for (&table, 0..) |*entry, units| {
        while (sizes[class] < units * min_cell) class += 1;
        entry.* = class;
    }
    break :blk table;
};
/// Blocks without a live cell that a sweep always keeps for reuse: what a script fills with garbage
/// before the first collection. General allocators do not always give back again what goes to and fro.
const min_spare = 288;

const Block = struct {
    /// Address of the first cell.
    start: usize,
    /// Length of a cell.
    cell: usize,
    count: u32,
    /// Turns an offset into the number of a cell without a division.
    inverse: u32,
    /// The size class, or null when the block holds one large cell.
    class: ?u8,
    /// Length of the whole block, this header included.
    len: usize,
    /// Which block this is, of all that were ever in use.
    serial: u64,
    /// No free cell comes before this word.
    hint: u32 = 0,
    next: ?*Block = null,
    taken: [max_words]u64 = @splat(0),
    marked: [max_words]u64 = @splat(0),

    fn words(self: *const Block) usize {
        return (self.count + 63) / 64;
    }

    /// The bits of word `i` that stand for cells.
    fn valid(self: *const Block, i: usize) u64 {
        const rest = self.count - i * 64;
        return if (rest >= 64) std.math.maxInt(u64) else (@as(u64, 1) << @intCast(rest)) - 1;
    }

    fn numberOf(self: *const Block, address: usize) u32 {
        const offset = address - self.start;
        if (self.class == null) return 0;
        return @intCast((@as(u64, offset) * self.inverse) >> 32);
    }

    fn liveCount(self: *const Block) usize {
        var n: usize = 0;
        for (self.taken[0..self.words()]) |word| n += @popCount(word);
        return n;
    }
};

const header_len = std.mem.alignForward(usize, @sizeOf(Block), min_cell);
const large_header_len = std.mem.alignForward(usize, @sizeOf(Block), 64);

pub const Cell = struct {
    block: *Block,
    number: u32,

    pub fn isMarked(self: Cell) bool {
        return self.block.marked[self.number / 64] >> @intCast(self.number % 64) & 1 != 0;
    }

    /// Whether this is the first time.
    pub fn mark(self: Cell) bool {
        const word = &self.block.marked[self.number / 64];
        const bit = @as(u64, 1) << @intCast(self.number % 64);
        if (word.* & bit != 0) return false;
        word.* |= bit;
        return true;
    }
};

/// A number for the cell at `address` that no other has at the same time. Unlike the
/// address it is the same whenever the same is done.
pub fn numberAt(address: usize) u64 {
    const cell = Cells.cellAt(address);
    return cell.block.serial * (page_len / min_cell) + cell.number;
}

/// Every pointer that a collection follows is looked up by its page, so this must take no time.
const PageContext = struct {
    pub fn hash(_: PageContext, page: usize) u64 {
        const mixed = @as(u64, page) *% 0x9E3779B97F4A7C15;
        // The map takes both ends.
        return mixed ^ (mixed >> 32);
    }

    pub fn eql(_: PageContext, a: usize, b: usize) bool {
        return a == b;
    }
};

pub const Cells = struct {
    child: Allocator,
    blocks: std.ArrayListUnmanaged(*Block) = .empty,
    /// The block of every page that belongs to one.
    pages: std.HashMapUnmanaged(usize, *Block, PageContext, std.hash_map.default_max_load_percentage) = .empty,
    /// Blocks that may have a free cell, by size class.
    open: [sizes.len]?*Block = @splat(null),
    /// Blocks without a cell in use.
    spare: ?*Block = null,
    spare_count: usize = 0,
    /// Memory taken from `child` for blocks in use.
    held_bytes: usize = 0,
    /// Memory taken from `child` through `temporary`.
    temporary_bytes: usize = 0,
    /// How much both may be together.
    max_bytes: usize = std.math.maxInt(usize),
    /// Whether something had no room because of that.
    has_refused: bool = false,
    /// Length of all cells in use, garbage included.
    used_bytes: usize = 0,
    /// How many cells were ever handed out.
    made: u64 = 0,
    /// How many blocks were ever in use.
    serials: u64 = 0,

    pub fn deinit(self: *Cells) void {
        std.debug.assert(self.temporary_bytes == 0);
        for (self.blocks.items) |block| self.giveBack(block);
        while (self.spare) |block| {
            self.spare = block.next;
            self.giveBack(block);
        }
        self.blocks.deinit(self.child);
        self.pages.deinit(self.child);
        self.* = undefined;
    }

    pub fn allocator(self: *Cells) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    /// Memory outside the cells, which counts with them until it is freed.
    pub fn temporary(self: *Cells) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = allocTemporary, .resize = resizeTemporary, .remap = remapTemporary, .free = freeTemporary } };
    }

    /// Whether `len` more bytes keep to `max_bytes`.
    fn hasRoom(self: *Cells, len: usize) bool {
        if (self.held_bytes +| self.temporary_bytes +| len <= self.max_bytes) return true;
        self.has_refused = true;
        return false;
    }

    fn allocTemporary(ctx: *anyopaque, len: usize, alignment: Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Cells = @ptrCast(@alignCast(ctx));
        if (!self.hasRoom(len)) return null;
        const memory = self.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.temporary_bytes += len;
        return memory;
    }

    fn resizeTemporary(ctx: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ret_addr: usize) bool {
        const self: *Cells = @ptrCast(@alignCast(ctx));
        if (len > memory.len and !self.hasRoom(len - memory.len)) return false;
        if (!self.child.rawResize(memory, alignment, len, ret_addr)) return false;
        self.temporary_bytes = self.temporary_bytes - memory.len + len;
        return true;
    }

    fn remapTemporary(ctx: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ret_addr: usize) ?[*]u8 {
        const self: *Cells = @ptrCast(@alignCast(ctx));
        if (len > memory.len and !self.hasRoom(len - memory.len)) return null;
        const moved = self.child.rawRemap(memory, alignment, len, ret_addr) orelse return null;
        self.temporary_bytes = self.temporary_bytes - memory.len + len;
        return moved;
    }

    fn freeTemporary(ctx: *anyopaque, memory: []u8, alignment: Alignment, ret_addr: usize) void {
        const self: *Cells = @ptrCast(@alignCast(ctx));
        self.temporary_bytes -= memory.len;
        self.child.rawFree(memory, alignment, ret_addr);
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, _: usize) ?[*]u8 {
        const self: *Cells = @ptrCast(@alignCast(ctx));
        const address = if (len <= sizes[sizes.len - 1] and alignment.toByteUnits() <= min_cell)
            self.takeSmall(class_of_units[(len + min_cell - 1) / min_cell])
        else
            self.takeLarge(len, alignment);
        return @ptrFromInt(address orelse return null);
    }

    /// Whether the cell of `memory` has room for `len` bytes and is not far too big.
    fn resize(_: *anyopaque, memory: []u8, _: Alignment, len: usize, _: usize) bool {
        const block = blockAt(@intFromPtr(memory.ptr));
        return len <= block.cell and (block.class != null or len >= block.cell / 2);
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ret_addr: usize) ?[*]u8 {
        return if (resize(ctx, memory, alignment, len, ret_addr)) memory.ptr else null;
    }

    fn free(_: *anyopaque, _: []u8, _: Alignment, _: usize) void {}

    fn takeSmall(self: *Cells, class: u8) ?usize {
        while (self.open[class]) |block| {
            while (block.hint < block.words()) : (block.hint += 1) {
                const word = &block.taken[block.hint];
                const vacant = ~word.* & block.valid(block.hint);
                if (vacant == 0) continue;
                const bit = @ctz(vacant);
                word.* |= @as(u64, 1) << @intCast(bit);
                self.used_bytes += block.cell;
                self.made += 1;
                return block.start + (@as(usize, block.hint) * 64 + bit) * block.cell;
            }
            self.open[class] = block.next;
        }
        if (!self.hasRoom(page_len)) return null;
        self.blocks.ensureUnusedCapacity(self.child, 1) catch return null;
        const block = self.spareBlock() orelse self.newBlock(page_len) orelse return null;
        const cell = sizes[class];
        block.* = .{
            .start = @intFromPtr(block) + header_len,
            .cell = cell,
            .count = @intCast((page_len - header_len) / cell),
            .inverse = @intCast((@as(u64, 1) << 32) / cell + 1),
            .class = class,
            .len = page_len,
            .serial = self.nextSerial(),
        };
        self.held_bytes += page_len;
        self.blocks.appendAssumeCapacity(block);
        self.open[class] = block;
        return self.takeSmall(class);
    }

    fn takeLarge(self: *Cells, len: usize, alignment: Alignment) ?usize {
        if (alignment.toByteUnits() > 64) return null;
        const total = std.math.add(usize, len, large_header_len + 4095) catch return null;
        const block_len = std.mem.alignBackward(usize, total, 4096);
        if (!self.hasRoom(block_len)) return null;
        self.blocks.ensureUnusedCapacity(self.child, 1) catch return null;
        const block = self.newBlock(block_len) orelse return null;
        block.* = .{
            .start = @intFromPtr(block) + large_header_len,
            .cell = block_len - large_header_len,
            .count = 1,
            .inverse = 0,
            .class = null,
            .len = block_len,
            .serial = self.nextSerial(),
        };
        block.taken[0] = 1;
        self.held_bytes += block_len;
        self.used_bytes += block.cell;
        self.made += 1;
        self.blocks.appendAssumeCapacity(block);
        return block.start;
    }

    fn nextSerial(self: *Cells) u64 {
        self.serials += 1;
        return self.serials;
    }

    fn spareBlock(self: *Cells) ?*Block {
        const block = self.spare orelse return null;
        self.spare = block.next;
        self.spare_count -= 1;
        return block;
    }

    fn newBlock(self: *Cells, len: usize) ?*Block {
        const pages = std.math.divCeil(usize, len, page_len) catch unreachable;
        self.pages.ensureUnusedCapacity(self.child, std.math.cast(u32, pages) orelse return null) catch return null;
        const memory = self.child.rawAlloc(len, .fromByteUnits(page_len), @returnAddress()) orelse return null;
        const block: *Block = @ptrCast(@alignCast(memory));
        for (0..pages) |i| self.pages.putAssumeCapacityNoClobber(@intFromPtr(memory) / page_len + i, block);
        return block;
    }

    fn giveBack(self: *Cells, block: *Block) void {
        const memory: [*]u8 = @ptrCast(block);
        self.child.rawFree(memory[0..block.len], .fromByteUnits(page_len), @returnAddress());
    }

    fn release(self: *Cells, block: *Block) void {
        const pages = std.math.divCeil(usize, block.len, page_len) catch unreachable;
        for (0..pages) |i| _ = self.pages.remove(@intFromPtr(block) / page_len + i);
        self.giveBack(block);
    }

    /// The block of a cell that starts at `address`.
    fn blockAt(address: usize) *Block {
        return @ptrFromInt(std.mem.alignBackward(usize, address, page_len));
    }

    /// The cell that starts at `address`, which must be one of these.
    pub fn cellAt(address: usize) Cell {
        const block = blockAt(address);
        return .{ .block = block, .number = block.numberOf(address) };
    }

    /// The cell that `address` lies in, or null when that is other memory.
    pub fn find(self: *const Cells, address: usize) ?Cell {
        const block = self.pages.get(address / page_len) orelse return null;
        // A large block can end before its last page does.
        if (address < block.start or address >= @intFromPtr(block) + block.len) return null;
        const number = block.numberOf(address);
        return if (number < block.count) .{ .block = block, .number = number } else null;
    }

    pub fn clearMarks(self: *Cells) void {
        for (self.blocks.items) |block| @memset(&block.marked, 0);
    }

    /// Take back every cell that is not marked, and forget the marks. `spoil`
    /// overwrites those cells, so that a use of one afterwards does not go unseen.
    pub fn sweep(self: *Cells, spoil: bool) void {
        self.open = @splat(null);
        self.used_bytes = 0;
        self.held_bytes = 0;
        var kept: usize = 0;
        var empty: ?*Block = null;
        for (self.blocks.items) |block| {
            for (block.taken[0..block.words()], block.marked[0..block.words()], 0..) |*taken, *marked, i| {
                if (spoil) {
                    var dead = taken.* & ~marked.*;
                    while (dead != 0) : (dead &= dead - 1) {
                        const cell: [*]u8 = @ptrFromInt(block.start + (i * 64 + @ctz(dead)) * block.cell);
                        @memset(cell[0..block.cell], 0xd7);
                    }
                }
                taken.* &= marked.*;
                marked.* = 0;
            }
            const live = block.liveCount();
            if (live == 0) {
                block.next = empty;
                empty = block;
                continue;
            }
            self.blocks.items[kept] = block;
            kept += 1;
            self.used_bytes += live * block.cell;
            self.held_bytes += block.len;
            if (block.class) |class| if (live < block.count) {
                block.hint = 0;
                block.next = self.open[class];
                self.open[class] = block;
            };
        }
        self.blocks.items.len = kept;
        while (empty) |block| {
            empty = block.next;
            if (block.class != null and self.spare_count < min_spare + kept / 4) {
                block.next = self.spare;
                self.spare = block;
                self.spare_count += 1;
            } else self.release(block);
        }
    }
};

test "cells are found from any address in them" {
    var cells: Cells = .{ .child = std.testing.allocator };
    defer cells.deinit();
    const a = cells.allocator();
    for ([_]usize{ 1, 16, 17, 100, 512, 513, 3000, 8032, 8033, 40_000, 200_000 }) |len| {
        for (0..3) |_| {
            const memory = try a.alloc(u8, len);
            @memset(memory, 1);
            const first = cells.find(@intFromPtr(memory.ptr)).?;
            try std.testing.expectEqual(first, Cells.cellAt(@intFromPtr(memory.ptr)));
            try std.testing.expectEqual(first, cells.find(@intFromPtr(&memory[len - 1])).?);
            try std.testing.expectEqual(first, cells.find(@intFromPtr(&memory[len / 2])).?);
        }
    }
    var other: u8 = 0;
    try std.testing.expectEqual(null, cells.find(@intFromPtr(&other)));
    try std.testing.expectEqual(null, cells.find(1));
    // What follows a large block in its last page belongs to someone else.
    const large = try a.alloc(u8, 9000);
    const block = Cells.cellAt(@intFromPtr(large.ptr)).block;
    try std.testing.expect(block.len < page_len);
    try std.testing.expectEqual(null, cells.find(@intFromPtr(block) + block.len));
    try std.testing.expect(cells.find(@intFromPtr(block) + block.len - 1) != null);
}

test "a sweep keeps marked cells and uses the others again" {
    var cells: Cells = .{ .child = std.testing.allocator };
    defer cells.deinit();
    const a = cells.allocator();
    var kept: [500]*u64 = undefined;
    for (0..20) |round| {
        for (&kept, 0..) |*slot, i| {
            for (0..20) |_| _ = try a.create([3]u64);
            slot.* = try a.create(u64);
            slot.*.* = round * 1000 + i;
        }
        _ = try a.alloc(u8, 100_000);
        for (kept) |ptr| try std.testing.expect(Cells.cellAt(@intFromPtr(ptr)).mark());
        try std.testing.expect(!Cells.cellAt(@intFromPtr(kept[0])).mark());
        cells.sweep(true);
        for (kept, 0..) |ptr, i| try std.testing.expectEqual(round * 1000 + i, ptr.*);
        try std.testing.expectEqual(500 * 16, cells.used_bytes);
        try std.testing.expectEqual(page_len, cells.held_bytes);
    }
    cells.sweep(false);
    try std.testing.expectEqual(0, cells.held_bytes);
    try std.testing.expect(cells.spare_count <= min_spare);
}

fn cellsUnderPressure(child: Allocator) !void {
    var cells: Cells = .{ .child = child };
    defer cells.deinit();
    const a = cells.allocator();
    for ([_]usize{ 8, 9000, 100, 90_000 }) |len| _ = try a.alloc(u8, len);
    cells.sweep(true);
    _ = try a.alloc(u8, 300);
}

test "running out of memory leaks nothing" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, cellsUnderPressure, .{});
}

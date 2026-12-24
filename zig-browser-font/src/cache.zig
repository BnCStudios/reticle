//! Glyph masks that were drawn before, up to a number and a size in bytes; the
//! ones not used for longest go first.

const std = @import("std");
const glyph = @import("glyph.zig");

pub const Key = struct {
    face: u16,
    glyph: u16,
    /// The size's bits, so that equal sizes are equal keys.
    size: u32,
    offset: u2,
    oblique: bool,
    bold: bool,
    whole: bool,
};

const none = std.math.maxInt(u32);

const Entry = struct {
    key: Key,
    mask: glyph.Mask,
    newer: u32 = none,
    older: u32 = none,
};

pub const GlyphCache = struct {
    max_entries: u32,
    max_bytes: usize,
    bytes: usize = 0,
    entries: std.ArrayList(Entry) = .empty,
    free: std.ArrayList(u32) = .empty,
    map: std.AutoHashMapUnmanaged(Key, u32) = .empty,
    newest: u32 = none,
    oldest: u32 = none,

    pub fn deinit(self: *GlyphCache, allocator: std.mem.Allocator) void {
        var it = self.map.valueIterator();
        while (it.next()) |slot| self.entries.items[slot.*].mask.deinit(allocator);
        self.map.deinit(allocator);
        self.entries.deinit(allocator);
        self.free.deinit(allocator);
        self.* = undefined;
    }

    pub fn count(self: *const GlyphCache) usize {
        return self.map.count();
    }

    pub fn get(self: *GlyphCache, key: Key) ?*const glyph.Mask {
        const slot = self.map.get(key) orelse return null;
        if (self.newest != slot) {
            self.detach(slot);
            self.attach(slot);
        }
        return &self.entries.items[slot].mask;
    }

    pub fn fits(self: *const GlyphCache, mask: glyph.Mask) bool {
        return mask.pixels.len <= self.max_bytes / 8;
    }

    /// Takes the mask over. It must fit, and the key must be new. The result is
    /// valid until the next `put`.
    pub fn put(self: *GlyphCache, allocator: std.mem.Allocator, key: Key, mask: glyph.Mask) error{OutOfMemory}!*const glyph.Mask {
        std.debug.assert(self.fits(mask));
        try self.map.ensureUnusedCapacity(allocator, 1);
        try self.entries.ensureUnusedCapacity(allocator, 1);
        while (self.oldest != none and (self.map.count() >= self.max_entries or self.bytes + mask.pixels.len > self.max_bytes)) {
            try self.free.ensureUnusedCapacity(allocator, 1);
            const slot = self.oldest;
            const entry = &self.entries.items[slot];
            self.detach(slot);
            _ = self.map.remove(entry.key);
            self.bytes -= entry.mask.pixels.len;
            entry.mask.deinit(allocator);
            self.free.appendAssumeCapacity(slot);
        }
        const slot = self.free.pop() orelse blk: {
            _ = self.entries.addOneAssumeCapacity();
            break :blk @as(u32, @intCast(self.entries.items.len - 1));
        };
        self.entries.items[slot] = .{ .key = key, .mask = mask };
        self.map.putAssumeCapacity(key, slot);
        self.bytes += mask.pixels.len;
        self.attach(slot);
        return &self.entries.items[slot].mask;
    }

    fn detach(self: *GlyphCache, slot: u32) void {
        const entry = &self.entries.items[slot];
        if (entry.newer != none) self.entries.items[entry.newer].older = entry.older else self.newest = entry.older;
        if (entry.older != none) self.entries.items[entry.older].newer = entry.newer else self.oldest = entry.newer;
    }

    fn attach(self: *GlyphCache, slot: u32) void {
        const entry = &self.entries.items[slot];
        entry.newer = none;
        entry.older = self.newest;
        if (self.newest != none) self.entries.items[self.newest].newer = slot else self.oldest = slot;
        self.newest = slot;
    }
};

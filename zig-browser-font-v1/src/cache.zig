const std = @import("std");
const ttf = @import("ttf.zig");
const raster = @import("raster.zig");

pub const GlyphKey = struct {
    codepoint: u21,
    px_size_quarter_pt: u16,
};

pub const Rgba = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,
};

pub const TextMetrics = struct {
    width: f32,
    ascent: f32,
    descent: f32,
    line_height: f32,
};

pub const CacheError = error{
    InvalidBudget,
    GlyphTooLarge,
} || ttf.Error || raster.Error;

const invalid_slot: usize = std.math.maxInt(usize);

const Entry = struct {
    key: GlyphKey,
    bitmap: raster.Bitmap,
    prev: usize = invalid_slot,
    next: usize = invalid_slot,
};

pub const GlyphCache = struct {
    allocator: std.mem.Allocator,
    max_entries: usize,
    max_bytes: usize,
    bytes_used: usize = 0,
    evictions: usize = 0,
    hits: usize = 0,
    misses: usize = 0,
    entries: std.ArrayList(Entry) = .empty,
    free_slots: std.ArrayList(usize) = .empty,
    map: std.AutoHashMapUnmanaged(GlyphKey, usize) = .empty,
    head: usize = invalid_slot,
    tail: usize = invalid_slot,

    pub fn init(allocator: std.mem.Allocator, max_entries: usize, max_bytes: usize) CacheError!GlyphCache {
        if (max_entries == 0 or max_bytes == 0) return error.InvalidBudget;
        return .{
            .allocator = allocator,
            .max_entries = max_entries,
            .max_bytes = max_bytes,
        };
    }

    pub fn deinit(self: *GlyphCache) void {
        var it = self.map.valueIterator();
        while (it.next()) |slot_ptr| {
            self.entries.items[slot_ptr.*].bitmap.deinit(self.allocator);
        }
        self.map.deinit(self.allocator);
        self.entries.deinit(self.allocator);
        self.free_slots.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn count(self: *const GlyphCache) usize {
        return self.map.count();
    }

    pub fn get(self: *GlyphCache, key: GlyphKey) ?*const raster.Bitmap {
        const slot = self.map.get(key) orelse return null;
        self.hits += 1;
        self.moveToFront(slot);
        return &self.entries.items[slot].bitmap;
    }

    pub fn getOrRasterize(self: *GlyphCache, font: ttf.Font, key: GlyphKey) CacheError!*const raster.Bitmap {
        if (self.map.get(key)) |slot| {
            self.hits += 1;
            self.moveToFront(slot);
            return &self.entries.items[slot].bitmap;
        }
        self.misses += 1;

        const gid = font.glyphIndex(key.codepoint);
        const hmetric = try font.horizontalMetrics(gid);
        var outline = try font.decodeGlyph(self.allocator, gid);
        defer outline.deinit(self.allocator);

        var bitmap = try raster.rasterizeOutline(
            self.allocator,
            outline,
            font.head.units_per_em,
            hmetric.advance_width,
            key.px_size_quarter_pt,
        );
        errdefer bitmap.deinit(self.allocator);

        const byte_cost = bitmap.pixels.len;
        if (byte_cost > self.max_bytes) return error.GlyphTooLarge;

        try self.map.ensureUnusedCapacity(self.allocator, 1);

        while (self.map.count() >= self.max_entries or self.bytes_used + byte_cost > self.max_bytes) {
            if (self.tail == invalid_slot) break;
            try self.free_slots.ensureUnusedCapacity(self.allocator, 1);
            self.evictTail();
        }

        const slot = try self.allocSlot(key, bitmap);
        self.map.putAssumeCapacity(key, slot);
        self.bytes_used += byte_cost;
        self.pushFront(slot);
        return &self.entries.items[slot].bitmap;
    }

    fn allocSlot(self: *GlyphCache, key: GlyphKey, bitmap: raster.Bitmap) !usize {
        if (self.free_slots.pop()) |slot| {
            self.entries.items[slot] = .{ .key = key, .bitmap = bitmap };
            return slot;
        }
        const slot = self.entries.items.len;
        try self.entries.append(self.allocator, .{ .key = key, .bitmap = bitmap });
        return slot;
    }

    fn detach(self: *GlyphCache, slot: usize) void {
        const entry = &self.entries.items[slot];
        if (entry.prev != invalid_slot) {
            self.entries.items[entry.prev].next = entry.next;
        } else if (self.head == slot) {
            self.head = entry.next;
        }
        if (entry.next != invalid_slot) {
            self.entries.items[entry.next].prev = entry.prev;
        } else if (self.tail == slot) {
            self.tail = entry.prev;
        }
        entry.prev = invalid_slot;
        entry.next = invalid_slot;
    }

    fn pushFront(self: *GlyphCache, slot: usize) void {
        const entry = &self.entries.items[slot];
        entry.prev = invalid_slot;
        entry.next = self.head;
        if (self.head != invalid_slot) {
            self.entries.items[self.head].prev = slot;
        } else {
            self.tail = slot;
        }
        self.head = slot;
    }

    fn moveToFront(self: *GlyphCache, slot: usize) void {
        if (self.head == slot) return;
        self.detach(slot);
        self.pushFront(slot);
    }

    fn evictTail(self: *GlyphCache) void {
        const slot = self.tail;
        if (slot == invalid_slot) return;
        self.detach(slot);
        const key = self.entries.items[slot].key;
        const byte_cost = self.entries.items[slot].bitmap.pixels.len;
        self.entries.items[slot].bitmap.deinit(self.allocator);
        _ = self.map.remove(key);
        self.bytes_used -= byte_cost;
        self.evictions += 1;
        self.free_slots.appendAssumeCapacity(slot);
    }
};

pub fn measureText(font: ttf.Font, text: []const u8, px_size_quarter_pt: u16) TextMetrics {
    const lm = font.lineMetrics(px_size_quarter_pt);
    if (text.len == 0 or px_size_quarter_pt == 0) {
        return .{
            .width = 0,
            .ascent = lm.ascent,
            .descent = lm.descent,
            .line_height = lm.line_height,
        };
    }

    const px_size: f32 = @as(f32, @floatFromInt(px_size_quarter_pt)) * 0.25;
    const scale: f32 = px_size / @as(f32, @floatFromInt(font.head.units_per_em));

    var width: f32 = 0;
    var prev_gid: ?u16 = null;
    var i: usize = 0;
    while (i < text.len) {
        const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
            i += 1;
            prev_gid = null;
            continue;
        };
        if (i + seq_len > text.len) break;
        const cp = std.unicode.utf8Decode(text[i .. i + seq_len]) catch {
            i += 1;
            prev_gid = null;
            continue;
        };
        i += seq_len;

        const gid = font.glyphIndex(cp);
        if (prev_gid) |pg| {
            const kern_fu = font.kerning(pg, gid);
            width += @as(f32, @floatFromInt(kern_fu)) * scale;
        }
        if (font.horizontalMetrics(gid)) |hm| {
            width += @as(f32, @floatFromInt(hm.advance_width)) * scale;
        } else |_| {}
        prev_gid = gid;
    }

    return .{
        .width = width,
        .ascent = lm.ascent,
        .descent = lm.descent,
        .line_height = lm.line_height,
    };
}

/// Alpha-blends an 8-bit glyph bitmap onto an RGBA8888 surface.
/// Out-of-bounds coordinates are safely clipped.
pub fn blitGlyphRgba(
    surface: []u8,
    surface_width: u32,
    surface_height: u32,
    stride_bytes: usize,
    dst_x: i32,
    dst_y: i32,
    glyph: raster.Bitmap,
    color: Rgba,
) void {
    if (glyph.isEmpty() or surface_width == 0 or surface_height == 0) return;
    if (stride_bytes < @as(usize, surface_width) * 4) return;

    const color_a: f32 = @as(f32, @floatFromInt(color.a)) / 255.0;
    const sw: i64 = surface_width;
    const sh: i64 = surface_height;
    const gw: usize = glyph.width;

    var gy: u32 = 0;
    while (gy < glyph.height) : (gy += 1) {
        const py: i64 = @as(i64, dst_y) + @as(i64, gy);
        if (py < 0 or py >= sh) continue;
        const row_base = @as(usize, @intCast(py)) * stride_bytes;
        if (row_base >= surface.len) continue;

        var gx: u32 = 0;
        while (gx < glyph.width) : (gx += 1) {
            const cov = glyph.pixels[@as(usize, gy) * gw + @as(usize, gx)];
            if (cov == 0) continue;
            const px: i64 = @as(i64, dst_x) + @as(i64, gx);
            if (px < 0 or px >= sw) continue;
            const off = row_base + @as(usize, @intCast(px)) * 4;
            if (off + 4 > surface.len) continue;

            const sa = (@as(f32, @floatFromInt(cov)) / 255.0) * color_a;
            const inv_sa = 1.0 - sa;

            const dr: f32 = @floatFromInt(surface[off]);
            const dg: f32 = @floatFromInt(surface[off + 1]);
            const db: f32 = @floatFromInt(surface[off + 2]);
            const da: f32 = @as(f32, @floatFromInt(surface[off + 3])) / 255.0;

            const out_a = sa + da * inv_sa;
            surface[off] = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(color.r)) * sa + dr * inv_sa, 0.0, 255.0)));
            surface[off + 1] = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(color.g)) * sa + dg * inv_sa, 0.0, 255.0)));
            surface[off + 2] = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(color.b)) * sa + db * inv_sa, 0.0, 255.0)));
            surface[off + 3] = @intFromFloat(@round(std.math.clamp(out_a * 255.0, 0.0, 255.0)));
        }
    }
}

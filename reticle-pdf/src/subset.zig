//! A TrueType font with only the glyphs that a document uses, without instructions, as a reader fits
//! them to its pixels itself.

const std = @import("std");
const font_mod = @import("font");

const Allocator = std.mem.Allocator;
const ttf = font_mod.ttf;

/// The parts of a glyph that is made of others.
const Parts = struct {
    glyph: []const u8,
    at: usize = 10,
    more: bool = true,

    const Part = struct { flags: usize, index: usize, glyph: u16 };

    const words = 0x1;
    const scaled = 0x8;
    const follows = 0x20;
    const scaled_twice = 0x40;
    const turned = 0x80;
    const instructed = 0x100;

    fn next(self: *Parts) ttf.Error!?Part {
        if (!self.more) return null;
        const flags = try ttf.readU16(self.glyph, self.at);
        const part: Part = .{ .flags = self.at, .index = self.at + 2, .glyph = try ttf.readU16(self.glyph, self.at + 2) };
        self.at += 4 + @as(usize, if (flags & words != 0) 4 else 2);
        self.at += if (flags & scaled != 0) 2 else if (flags & scaled_twice != 0) 4 else if (flags & turned != 0) 8 else @as(usize, 0);
        if (self.at > self.glyph.len) return error.Truncated;
        self.more = flags & follows != 0;
        return part;
    }
};

/// The glyphs in the order of their new numbers. The first one stands for what the font lacks.
pub const Glyphs = std.AutoArrayHashMapUnmanaged(u16, void);

/// Adds the parts of those in `glyphs` to it. The caller frees the font.
pub fn make(gpa: Allocator, font: ttf.Font, glyphs: *Glyphs) error{OutOfMemory}![]u8 {
    var outlines: std.ArrayList(u8) = .empty;
    defer outlines.deinit(gpa);
    var places: std.ArrayList(u32) = .empty;
    defer places.deinit(gpa);
    var widths: std.ArrayList(u8) = .empty;
    defer widths.deinit(gpa);
    var i: usize = 0;
    while (i < glyphs.count()) : (i += 1) {
        const glyph = glyphs.keys()[i];
        try places.append(gpa, @intCast(outlines.items.len));
        const before = outlines.items.len;
        const drawn = addOutline(gpa, font, glyph, glyphs, &outlines) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            // Nothing is painted for it either.
            else => false,
        };
        if (!drawn) outlines.shrinkRetainingCapacity(before);
        try outlines.appendNTimes(gpa, 0, (4 - outlines.items.len % 4) % 4);
        const metric = font.horizontalMetrics(glyph) catch ttf.HMetric{ .advance_width = 0, .left_side_bearing = 0 };
        try appendInt(gpa, &widths, u16, metric.advance_width);
        try appendInt(gpa, &widths, i16, metric.left_side_bearing);
    }
    try places.append(gpa, @intCast(outlines.items.len));
    for (places.items) |*place| place.* = std.mem.nativeToBig(u32, place.*);

    const count: u16 = @intCast(glyphs.count());
    var head: [54]u8 = @splat(0);
    copy(&head, font.lookupTable("head".*));
    @memset(head[8..12], 0);
    std.mem.writeInt(u16, head[50..52], 1, .big);
    var hhea: [36]u8 = @splat(0);
    copy(&hhea, font.lookupTable("hhea".*));
    std.mem.writeInt(u16, hhea[34..36], count, .big);
    var maxp: [32]u8 = @splat(0);
    copy(&maxp, font.lookupTable("maxp".*));
    std.mem.writeInt(u32, maxp[0..4], 0x10000, .big);
    std.mem.writeInt(u16, maxp[4..6], count, .big);
    // What instructions would need.
    @memset(maxp[14..28], 0);
    std.mem.writeInt(u16, maxp[14..16], 1, .big);

    return assemble(gpa, &.{
        .{ "glyf".*, outlines.items },
        .{ "head".*, &head },
        .{ "hhea".*, &hhea },
        .{ "hmtx".*, widths.items },
        .{ "loca".*, std.mem.sliceAsBytes(places.items) },
        .{ "maxp".*, &maxp },
    });
}

/// False for a glyph that draws nothing.
fn addOutline(gpa: Allocator, font: ttf.Font, glyph: u16, glyphs: *Glyphs, out: *std.ArrayList(u8)) (ttf.Error || error{OutOfMemory})!bool {
    var outline = try font.decodeGlyph(gpa, glyph);
    defer outline.deinit(gpa);
    if (outline.isEmpty()) return false;
    const data = try font.glyphRange(glyph);
    const start = out.items.len;
    const contours = try ttf.readI16(data, 0);
    if (contours >= 0) {
        const instructions = 10 + @as(usize, @intCast(contours)) * 2;
        const after = instructions + 2 + try ttf.readU16(data, instructions);
        if (after > data.len) return error.Truncated;
        try out.appendSlice(gpa, data[0..instructions]);
        try out.appendSlice(gpa, &.{ 0, 0 });
        try out.appendSlice(gpa, data[after..]);
        return true;
    }
    var parts: Parts = .{ .glyph = data };
    while (try parts.next()) |_| {}
    try out.appendSlice(gpa, data[0..parts.at]);
    parts = .{ .glyph = data };
    while (try parts.next()) |part| {
        if (glyphs.getIndex(part.glyph) == null and glyphs.count() == std.math.maxInt(u16)) return error.InvalidGlyphId;
        const number: u16 = @intCast((try glyphs.getOrPut(gpa, part.glyph)).index);
        std.mem.writeInt(u16, out.items[start + part.index ..][0..2], number, .big);
        out.items[start + part.flags] &= ~@as(u8, Parts.instructed >> 8);
    }
    return true;
}

fn copy(to: []u8, from: ?[]const u8) void {
    const table = from orelse return;
    const len = @min(to.len, table.len);
    @memcpy(to[0..len], table[0..len]);
}

fn appendInt(gpa: Allocator, out: *std.ArrayList(u8), comptime T: type, value: T) error{OutOfMemory}!void {
    std.mem.writeInt(T, try out.addManyAsArray(gpa, @sizeOf(T)), value, .big);
}

const Table = struct { [4]u8, []const u8 };

fn assemble(gpa: Allocator, tables: []const Table) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try appendInt(gpa, &out, u32, 0x10000);
    const count: u16 = @intCast(tables.len);
    const power = std.math.log2_int(u16, count);
    const range = @as(u16, 16) << power;
    for ([_]u16{ count, range, power, count * 16 - range }) |value| try appendInt(gpa, &out, u16, value);
    var start: usize = 12 + tables.len * 16;
    for (tables) |table| {
        try out.appendSlice(gpa, &table[0]);
        try appendInt(gpa, &out, u32, checksum(table[1]));
        try appendInt(gpa, &out, u32, @intCast(start));
        try appendInt(gpa, &out, u32, @intCast(table[1].len));
        start += std.mem.alignForward(usize, table[1].len, 4);
    }
    var head: usize = 0;
    for (tables) |table| {
        if (std.mem.eql(u8, &table[0], "head")) head = out.items.len;
        try out.appendSlice(gpa, table[1]);
        try out.appendNTimes(gpa, 0, (4 - out.items.len % 4) % 4);
    }
    std.mem.writeInt(u32, out.items[head + 8 ..][0..4], 0xB1B0AFBA -% checksum(out.items), .big);
    return out.toOwnedSlice(gpa);
}

fn checksum(bytes: []const u8) u32 {
    var sum: u32 = 0;
    var i: usize = 0;
    while (i < bytes.len) : (i += 4) {
        var word: [4]u8 = @splat(0);
        const rest = bytes[i..@min(bytes.len, i + 4)];
        @memcpy(word[0..rest.len], rest);
        sum +%= std.mem.readInt(u32, &word, .big);
    }
    return sum;
}

test make {
    const gpa = std.testing.allocator;
    const bytes = try font_mod.synthetic.build(gpa, .{ .instructions = .{ .box = &.{0x4F} } });
    defer gpa.free(bytes);
    const font: ttf.Font = try .parse(bytes);
    var glyphs: Glyphs = .empty;
    defer glyphs.deinit(gpa);
    // C is made of the glyph of A.
    try glyphs.put(gpa, 0, {});
    try glyphs.put(gpa, font.glyphIndex('C'), {});
    const made = try make(gpa, font, &glyphs);
    defer gpa.free(made);
    try std.testing.expect(glyphs.count() > 2);
    try std.testing.expectEqual(0xB1B0AFBA, checksum(made));
    // A reader of documents needs no characters, but this one does.
    const cmap = font.lookupTable("cmap".*).?;
    var tables: [7]Table = undefined;
    tables[0] = .{ "cmap".*, cmap };
    for (tables[1..], 0..) |*table, i| {
        const entry = made[12 + i * 16 ..][0..16];
        table.* = .{ entry[0..4].*, made[std.mem.readInt(u32, entry[8..12], .big)..][0..std.mem.readInt(u32, entry[12..16], .big)] };
    }
    const readable = try assemble(gpa, &tables);
    defer gpa.free(readable);
    const small: ttf.Font = try .parse(readable);
    try std.testing.expectEqual(glyphs.count(), small.num_glyphs);
    for (glyphs.keys(), 0..) |old, new| {
        var before = try font.decodeGlyph(gpa, old);
        defer before.deinit(gpa);
        var after = try small.decodeGlyph(gpa, @intCast(new));
        defer after.deinit(gpa);
        try std.testing.expectEqualDeep(before, after);
        try std.testing.expectEqualDeep(try font.horizontalMetrics(old), try small.horizontalMetrics(@intCast(new)));
    }
}

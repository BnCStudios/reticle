//! Text to glyphs: which glyph stands for each character and where it goes.
//! Measuring and painting both use this, so they always agree.

const std = @import("std");
const library_mod = @import("library.zig");
const shape = @import("shape.zig");

const Library = library_mod.Library;

pub const Glyph = struct {
    use: library_mod.Use,
    glyph: u16,
    /// Pixels from the start of the text.
    x: f32,
    advance: f32,
    /// The bytes of the text that it stands for.
    start: usize,
    end: usize,
    visible: bool,
    /// Continues the character before it.
    joined: bool,
};

pub const Shaper = struct {
    library: *Library,
    choice: u32,
    size: f32,
    text: []const u8,
    at: usize = 0,
    x: f32 = 0,
    ahead: [shape.max_components]Item = undefined,
    ahead_count: usize = 0,
    previous: ?Item = null,

    const Item = struct {
        found: Library.Found,
        start: usize,
        end: usize,
        kind: Kind,
    };

    const Kind = enum { letter, mark, tab, invisible };

    const tab_spaces = 8;

    /// Null at the end of the text. Text without a usable font has no glyphs.
    pub fn next(self: *Shaper) error{OutOfMemory}!?Glyph {
        if (!try self.fill(1)) return null;
        var item = self.ahead[0];
        var taken: usize = 1;
        const loaded = try self.library.loadedFace(item.found.use.face) orelse return null;
        if (item.kind == .letter and loaded.tables.ligatures[0].len > 0) {
            _ = try self.fill(self.ahead.len);
            var glyphs: [shape.max_components]u16 = undefined;
            var count: usize = 0;
            for (self.ahead[0..self.ahead_count]) |other| {
                if (other.kind != .letter or !std.meta.eql(other.found.use, item.found.use)) break;
                glyphs[count] = other.found.glyph;
                count += 1;
            }
            if (loaded.tables.ligature(glyphs[0..count])) |l| {
                taken = l.components;
                item.found.glyph = l.glyph;
                item.end = self.ahead[taken - 1].end;
            }
        }
        std.mem.copyForwards(Item, self.ahead[0 .. self.ahead_count - taken], self.ahead[taken..self.ahead_count]);
        self.ahead_count -= taken;

        const units_per_em: f32 = @floatFromInt(loaded.font.head.units_per_em);
        if (item.kind == .letter) {
            if (self.previous) |before| if (before.kind == .letter and std.meta.eql(before.found.use, item.found.use)) {
                self.x += @as(f32, @floatFromInt(loaded.tables.kern(before.found.glyph, item.found.glyph))) * self.size / units_per_em;
            };
        }
        // Glyphs are sized in whole 1/64 pixels, and their advances with them.
        const scale = @floor(self.size * 64.0) / 64.0 / units_per_em;
        const units: f32 = if (loaded.font.horizontalMetrics(item.found.glyph)) |m| @floatFromInt(m.advance_width) else |_| 0;
        const advance = switch (item.kind) {
            .letter => units * scale,
            .tab => units * scale * tab_spaces,
            .mark, .invisible => 0,
        };
        const glyph: Glyph = .{
            .use = item.found.use,
            .glyph = item.found.glyph,
            .x = self.x,
            .advance = advance,
            .start = item.start,
            .end = item.end,
            .visible = item.kind == .letter or item.kind == .mark,
            .joined = item.kind == .mark or item.kind == .invisible,
        };
        self.x += advance;
        // A mark or an invisible character does not come between two letters.
        if (item.kind == .letter or item.kind == .tab) self.previous = item;
        return glyph;
    }

    /// Reads ahead until `count` items are there; false when there is none.
    fn fill(self: *Shaper, count: usize) error{OutOfMemory}!bool {
        while (self.ahead_count < count and self.at < self.text.len) {
            const start = self.at;
            const character = self.decode();
            const kind: Kind = if (character == '\t') .tab else if (isInvisible(character)) .invisible else if (isMark(character)) .mark else .letter;
            const shown: u21 = if (kind == .tab or kind == .invisible) ' ' else character;
            self.ahead[self.ahead_count] = .{
                .found = try self.library.find(self.choice, shown) orelse return false,
                .start = start,
                .end = self.at,
                .kind = kind,
            };
            self.ahead_count += 1;
        }
        return self.ahead_count > 0;
    }

    fn decode(self: *Shaper) u21 {
        const rest = self.text[self.at..];
        if (rest[0] < 0x80) {
            self.at += 1;
            return rest[0];
        }
        const len = std.unicode.utf8ByteSequenceLength(rest[0]) catch 1;
        if (len > 1 and len <= rest.len) if (std.unicode.utf8Decode(rest[0..len])) |character| {
            self.at += len;
            return character;
        } else |_| {};
        self.at += 1;
        return std.unicode.replacement_character;
    }
};

fn isInvisible(c: u21) bool {
    return switch (c) {
        0...8,
        0x0A...0x1F,
        0x7F...0x9F,
        0xAD,
        0x34F,
        0x61C,
        0x180B...0x180F,
        0x200B...0x200F,
        0x202A...0x202E,
        0x2060...0x206F,
        0xFE00...0xFE0F,
        0xFEFF,
        0xE0000...0xE0FFF,
        => true,
        else => false,
    };
}

fn isMark(c: u21) bool {
    return switch (c) {
        0x300...0x34E, 0x350...0x36F, 0x483...0x489, 0x1AB0...0x1AFF, 0x1DC0...0x1DFF, 0x20D0...0x20FF, 0xFE20...0xFE2F => true,
        else => false,
    };
}

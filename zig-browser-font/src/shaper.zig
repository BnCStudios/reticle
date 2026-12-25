//! Text to glyphs: which glyph stands for each character and where it goes.
//! Measuring and painting both use this, so they always agree.

const std = @import("std");
const library_mod = @import("library.zig");
const shape = @import("shape.zig");
const bidi_tables = @import("bidi_tables.zig");

const Library = library_mod.Library;

pub const Glyph = struct {
    use: library_mod.Use,
    glyph: u16,
    /// Pixels from the start of the text to the start of the glyph.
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
    /// Whether the text runs from right to left. Glyphs still come in the order
    /// of the text, and `x` then counts from the right.
    rtl: bool = false,
    /// Pixels after every character, and after every space.
    letter_spacing: f32 = 0,
    word_spacing: f32 = 0,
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
        if (item.kind == .letter and self.letter_spacing == 0 and loaded.startsLigature(item.found.glyph)) {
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
                const closer = @as(f32, @floatFromInt(loaded.kern(before.found.glyph, item.found.glyph))) * self.size / units_per_em;
                self.x += if (item.found.use.whole) @round(closer) else closer;
            };
        }
        const advance = switch (item.kind) {
            .letter => try self.library.advance(item.found.use, item.found.glyph, self.size) + self.spacingAfter(item),
            .tab => try self.library.advance(item.found.use, item.found.glyph, self.size) * tab_spaces,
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

    fn spacingAfter(self: *const Shaper, item: Item) f32 {
        if (self.letter_spacing == 0 and self.word_spacing == 0) return 0;
        const text = self.text[item.start..item.end];
        const is_space = std.mem.eql(u8, text, " ") or std.mem.eql(u8, text, "\u{A0}");
        return self.letter_spacing + if (is_space) self.word_spacing else 0;
    }

    /// Reads ahead until `count` items are there; false when there is none.
    fn fill(self: *Shaper, count: usize) error{OutOfMemory}!bool {
        while (self.ahead_count < count and self.at < self.text.len) {
            const start = self.at;
            const character = self.decode();
            const kind: Kind = if (character == '\t') .tab else if (isInvisible(character)) .invisible else if (isMark(character)) .mark else .letter;
            const shown: u21 = if (kind == .tab or kind == .invisible) ' ' else if (self.rtl) bidi_tables.mirrored(character) else character;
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
        0x300...0x34E, 0x350...0x36F, 0x483...0x489, 0x591...0x5BD, 0x5BF, 0x5C1...0x5C2, 0x5C4...0x5C5, 0x5C7, 0x1AB0...0x1AFF, 0x1DC0...0x1DFF, 0x20D0...0x20FF, 0xFE20...0xFE2F => true,
        else => false,
    };
}

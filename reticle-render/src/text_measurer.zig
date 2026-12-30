//! Measures text with real fonts. Painting uses the same glyph positions.

const std = @import("std");
const font_mod = @import("font");
const layout_mod = @import("layout");

const Library = font_mod.Library;
const TextFont = layout_mod.TextFont;

const fallback: layout_mod.FallbackMeasurer = .{};

pub fn of(fonts: ?*Library) layout_mod.TextMeasurer {
    const library = fonts orelse return fallback.measurer();
    return .{ .ctx = library, .measure_fn = measure, .cluster_fn = cluster, .levels_fn = levels };
}

fn libraryOf(ctx: *const anyopaque) *Library {
    return @ptrCast(@alignCast(@constCast(ctx)));
}

fn measure(ctx: *const anyopaque, text: []const u8, font: TextFont) layout_mod.TextMetrics {
    const library = libraryOf(ctx);
    const line = lineOf(library, font) orelse return fallback.measurer().measure(text, font);
    return .{
        .width = shapedCluster(library, text, font, .{ .index = text.len }).x,
        .ascent = line.ascent,
        .descent = line.descent,
        .line_height = line.ascent + line.descent + line.line_gap,
    };
}

/// Null without a usable font. Painting then draws the simple built-in letters,
/// which are as wide as `fallback` says.
fn lineOf(library: *Library, font: TextFont) ?Library.LineMetrics {
    return library.lineMetrics(font.id, font.size) catch {
        library.out_of_memory = true;
        return null;
    };
}

fn cluster(ctx: *const anyopaque, text: []const u8, font: TextFont, query: layout_mod.ClusterQuery) layout_mod.ClusterPosition {
    const library = libraryOf(ctx);
    if (lineOf(library, font) == null) {
        const m = fallback.measurer();
        return m.cluster_fn(m.ctx, text, font, query);
    }
    return shapedCluster(library, text, font, query);
}

/// A stretch of vertical text whose letters all stand upright, or all lie on their side.
pub const Stretch = struct { text: []const u8, upright: bool };

/// Splits vertical text into such stretches.
pub const Stretches = struct {
    text: []const u8,
    letters: layout_mod.Letters,
    at: usize = 0,

    pub fn next(self: *Stretches) ?Stretch {
        return self.nextThrough(self.text.len);
    }

    fn nextThrough(self: *Stretches, limit: usize) ?Stretch {
        const start = self.at;
        if (start >= self.text.len) return null;
        const upright = self.step();
        self.extend(upright, limit);
        return .{ .text = self.text[start..self.at], .upright = upright };
    }

    fn extend(self: *Stretches, upright: bool, limit: usize) void {
        while (self.at < @min(limit, self.text.len)) {
            const before = self.at;
            if (self.step() == upright) continue;
            self.at = before;
            break;
        }
    }

    fn step(self: *Stretches) bool {
        const len = std.unicode.utf8ByteSequenceLength(self.text[self.at]) catch 1;
        const end = @min(self.text.len, self.at + len);
        const character = std.unicode.utf8Decode(self.text[self.at..end]) catch 0;
        self.at = end;
        return self.letters == .upright or self.letters == .mixed and layout_mod.isUprightLetter(character);
    }
};

/// How far the line goes on after an upright letter.
pub fn uprightAdvance(line: Library.LineMetrics) f32 {
    return line.ascent + line.descent;
}

fn standingCluster(library: *Library, text: []const u8, font: TextFont, query: layout_mod.ClusterQuery) layout_mod.ClusterPosition {
    var lying = font;
    lying.letters = .along;
    const advance = uprightAdvance(lineOf(library, font) orelse return .{ .index = 0, .x = 0 });
    var at: layout_mod.ClusterPosition = .{ .index = 0, .x = 0 };
    var done: f32 = 0;
    var before: usize = 0;
    var stretches: Stretches = .{ .text = text, .letters = font.letters };
    // Grow a stretch as its glyphs are consumed. Keep the same shaper
    // across chunks so kerning, ligatures and combining marks survive.
    const chunk = 64;
    while (stretches.nextThrough(before + chunk)) |stretch| {
        var glyphs = shaper(library, stretch.text, lying);
        const start = done;
        var ended = false;
        while (true) {
            // A glyph can look ahead this many four-byte characters.
            if (!ended and glyphs.text.len - glyphs.at < 4 * glyphs.ahead.len) {
                const limit = stretches.at + chunk;
                stretches.extend(stretch.upright, limit);
                ended = stretches.at < limit;
                glyphs.text = text[before..stretches.at];
            }
            const glyph = (glyphs.next() catch {
                library.out_of_memory = true;
                return at;
            }) orelse break;
            if (glyph.joined) continue;
            const x = if (stretch.upright) done else start + glyph.x;
            if (past(query, before + glyph.start, x)) return at;
            at = .{ .index = before + glyph.start, .x = x };
            if (stretch.upright) done += advance + font.spacingAfter(glyphs.text[glyph.start]);
        }
        if (!stretch.upright) done = start + glyphs.x;
        before = stretches.at;
        if (past(query, before, done)) return at;
        at = .{ .index = before, .x = done };
    }
    return at;
}

fn levels(_: *const anyopaque, allocator: std.mem.Allocator, text: []const u8, rtl: bool) error{OutOfMemory}!?[]u8 {
    if (rtl) return try font_mod.bidi.levels(allocator, text, .right_to_left);
    return if (font_mod.bidi.isNeeded(text)) try font_mod.bidi.levels(allocator, text, .left_to_right) else null;
}

/// The glyphs of a text, as they are measured and painted.
pub fn shaper(library: *Library, text: []const u8, font: TextFont) font_mod.shaper.Shaper {
    var out = library.shaper(font.id, font.size, text);
    out.rtl = font.rtl;
    out.letter_spacing = font.letter_spacing;
    out.word_spacing = font.word_spacing;
    return out;
}

fn shapedCluster(library: *Library, text: []const u8, font: TextFont, query: layout_mod.ClusterQuery) layout_mod.ClusterPosition {
    if (font.letters != .along) return standingCluster(library, text, font, query);
    var at: layout_mod.ClusterPosition = .{ .index = 0, .x = 0 };
    var glyphs = shaper(library, text, font);
    while (glyphs.next() catch {
        library.out_of_memory = true;
        return at;
    }) |glyph| {
        if (glyph.joined) continue;
        if (past(query, glyph.start, glyph.x)) return at;
        at = .{ .index = glyph.start, .x = glyph.x };
    }
    return if (past(query, text.len, glyphs.x)) at else .{ .index = text.len, .x = glyphs.x };
}

fn past(query: layout_mod.ClusterQuery, index: usize, x: f32) bool {
    return switch (query) {
        .index => |wanted| index > wanted,
        .x => |wanted| x > wanted,
    };
}

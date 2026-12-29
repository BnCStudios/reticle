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

fn levels(_: *const anyopaque, allocator: std.mem.Allocator, text: []const u8) error{OutOfMemory}!?[]u8 {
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

//! The words, white space and boxes of a paragraph, before they are put on lines.

const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const text_measure = @import("text_measure.zig");

const LayoutStyle = style_mod.LayoutStyle;
const TextFont = text_measure.TextFont;
const TextMeasurer = text_measure.TextMeasurer;

pub const InlineItem = struct {
    node_id: box.NodeId,
    is_text: bool,
    is_hard_break: bool = false,
    /// Beside which floats the line after a hard break may not start.
    clear: style_mod.Clear = .none,
    /// White space of any kind.
    is_space: bool = false,
    /// White space that goes away where a line starts or ends.
    collapsible_ws: bool = false,
    /// White space that takes no room at the end of a line, but is still there.
    hangs: bool = false,
    /// Hangs at the end of its line.
    trails: bool = false,
    /// Reaches to the next tab stop.
    is_tab: bool = false,
    can_wrap: bool = true,
    break_word: bool = false,
    break_all: bool = false,
    /// No line may end before it.
    glued: bool = false,
    /// How many boxes out of flow come before it in the paragraph.
    boxes_before: u32 = 0,
    /// The same for floats.
    floats_before: u32 = 0,
    /// Items of an odd level run from right to left.
    level: u8 = 0,
    text: []const u8 = "",
    width: f32,
    /// The part of the line that it takes, above and below the baseline.
    above: f32,
    below: f32,
    /// The painted box, which for text does not depend on the line height.
    ascent: f32,
    descent: f32,
    font: TextFont,
    color: box.Color,
    vertical_align: style_mod.VerticalAlign,
    /// How far it stands above the baseline of the line, which the four sizes count.
    raised: f32 = 0,

    pub fn raise(self: *InlineItem, by: f32) void {
        if (self.vertical_align != .baseline) return;
        self.raised += by;
        self.above += by;
        self.below -= by;
        self.ascent += by;
        self.descent -= by;
    }

    pub fn height(self: *const InlineItem) f32 {
        return self.above + self.below;
    }

    /// Text whose width follows from its letters.
    pub fn hasLetters(self: *const InlineItem) bool {
        return self.is_text and !self.is_tab;
    }

    /// Whether a line may end between two neighbours.
    fn mayPart(self: *const InlineItem, next: *const InlineItem) bool {
        if (self.is_hard_break or next.is_hard_break) return true;
        if (next.is_space and (next.hangs or next.collapsible_ws or !(self.is_space or self.letsLineEnd()))) return false;
        if (self.letsLineEnd()) return true;
        if (self.is_space) return self.can_wrap;
        if (!next.is_text) return next.can_wrap;
        if (!self.is_text) return self.can_wrap;
        return self.break_all and next.break_all;
    }

    /// Ends in an invisible space after which a new line may start.
    fn letsLineEnd(self: *const InlineItem) bool {
        return self.can_wrap and std.mem.endsWith(u8, self.text, text_measure.zero_width_space);
    }
};

pub fn append(allocator: std.mem.Allocator, items: *std.ArrayList(InlineItem), item: InlineItem) box.LayoutError!void {
    if (items.items.len >= box.max_inline_items) return;
    var it = item;
    it.glued = items.items.len > 0 and !items.items[items.items.len - 1].mayPart(&it);
    try items.append(allocator, it);
}

/// Text metrics together with the CSS line height.
pub const LineBox = struct {
    metrics: text_measure.TextMetrics,
    above: f32,
    below: f32,

    pub fn init(style: *const LayoutStyle, measurer: TextMeasurer) LineBox {
        var m = measurer.measure("", style.textFont());
        if (style.hasMiddleBaseline()) {
            const size = m.ascent + m.descent;
            m.descent = @floor(size / 2);
            m.ascent = size - m.descent;
        }
        const height = style.line_height orelse m.line_height;
        // Lines keep whole-pixel distances from the baseline. The small term
        // keeps a whole number whole that rounding made slightly less.
        const above = m.ascent + @floor((height - m.ascent - m.descent) * 0.5 + 0.001);
        if (style.flipsLines()) {
            std.mem.swap(f32, &m.ascent, &m.descent);
            return .{ .metrics = m, .above = height - above, .below = above };
        }
        return .{ .metrics = m, .above = above, .below = height - above };
    }
};

pub fn appendText(
    allocator: std.mem.Allocator,
    node_id: box.NodeId,
    text: []const u8,
    style: *const LayoutStyle,
    measurer: TextMeasurer,
    items: *std.ArrayList(InlineItem),
) box.LayoutError!void {
    if (text.len == 0) return;
    const line: LineBox = .init(style, measurer);
    const ws = style.white_space;
    const can_wrap = ws.wraps();
    const common: InlineItem = .{
        .node_id = node_id,
        .is_text = true,
        .can_wrap = can_wrap,
        .width = 0,
        .above = line.above,
        .below = line.below,
        .ascent = line.metrics.ascent,
        .descent = line.metrics.descent,
        .font = style.textFont(),
        .color = style.color,
        .vertical_align = style.alignmentInLine(),
    };

    var pieces: text_measure.Pieces = .init(text, ws);
    while (pieces.next()) |piece| {
        var item = common;
        switch (piece.kind) {
            .newline => {
                item.is_hard_break = true;
                item.clear = style.clear;
                if (!ws.keepsSpaces()) dropSpacesAtEnd(items);
                try append(allocator, items, item);
                continue;
            },
            .space => {
                item.is_space = true;
                item.collapsible_ws = !ws.keepsSpaces();
                item.hangs = ws == .pre_wrap;
                item.is_tab = !item.collapsible_ws and piece.text[0] == '\t';
                // White space of two neighbours is one space, too.
                if (items.items.len > 0) {
                    const before = &items.items[items.items.len - 1];
                    if (item.collapsible_ws and before.collapsible_ws) continue;
                    // A line may end after a word that wraps, whatever its white space belongs to.
                    if (before.is_text and !before.is_space and before.can_wrap and (item.collapsible_ws or !before.letsLineEnd())) item.can_wrap = true;
                }
            },
            .word => {
                if (can_wrap and std.mem.eql(u8, piece.text, text_measure.zero_width_space)) if (spaceOnLine(items.items)) |space| {
                    space.can_wrap = true;
                    continue;
                };
                item.break_all = can_wrap and style.word_break == .break_all;
                item.break_word = can_wrap and style.overflow_wrap == .break_word and !item.break_all;
            },
        }
        var rest = piece.text;
        while (rest.len > 0) {
            const len = if (item.break_all) utf8Step(rest, 0) else rest.len;
            item.text = rest[0..len];
            if (!item.is_tab) item.width = measurer.measure(item.text, item.font).width;
            try append(allocator, items, item);
            rest = rest[len..];
        }
    }
}

/// The space that the text so far ends with, if it takes no room at the end of
/// a line. Not one that goes away because a line starts with it.
fn spaceOnLine(items: []InlineItem) ?*InlineItem {
    if (items.len == 0) return null;
    const last = &items[items.len - 1];
    if (last.hangs) return last;
    if (items.len < 2 or items[items.len - 2].is_hard_break) return null;
    return if (last.collapsible_ws) last else null;
}

fn dropSpacesAtEnd(items: *std.ArrayList(InlineItem)) void {
    while (items.items.len > 0 and items.items[items.items.len - 1].collapsible_ws) _ = items.pop();
}

pub fn utf8Step(s: []const u8, pos: usize) usize {
    if (pos >= s.len) return 0;
    const seq_len = std.unicode.utf8ByteSequenceLength(s[pos]) catch return 1;
    return if (pos + seq_len <= s.len) seq_len else s.len - pos;
}

/// As much of `text` as fits, but at least one cluster.
pub fn splitWordPrefix(text: []const u8, font: TextFont, max_w: f32, measurer: TextMeasurer) usize {
    const fits = measurer.clusterBefore(text, max_w + 0.001, font);
    if (fits > 0) return fits;
    var end = utf8Step(text, 0);
    // Nothing advances within a cluster.
    while (end < text.len and measurer.clusterX(text, end, font) <= 0) end += utf8Step(text, end);
    return end;
}

/// The width of a line while it is filled.
pub const LineWidth = struct {
    measurer: TextMeasurer,
    done: f32 = 0,
    open: ?InlineItem = null,
    /// The widths of the words alone, which differ a little from that of the
    /// text as a whole.
    rough: f32 = 0,

    pub fn add(self: *LineWidth, it: *const InlineItem) void {
        self.rough += it.width;
        if (self.open) |*open| {
            if (joinable(open, it)) |text| {
                open.text = text;
                return;
            }
            const own = self.widthOf(open);
            self.done += if (open.is_tab or sameText(open, it)) own else text_measure.ceilUnit(own);
        }
        self.open = it.*;
    }

    pub fn width(self: *const LineWidth) f32 {
        return self.done + if (self.open) |*open| self.widthOf(open) else 0;
    }

    /// Where a tab starts, which counts as a text of its own together with its neighbours.
    pub fn tabStart(self: *const LineWidth) f32 {
        const open = &(self.open orelse return self.done);
        return self.done + if (open.is_tab) open.width else text_measure.ceilUnit(self.widthOf(open));
    }

    pub fn hasRoom(self: *const LineWidth, it: *const InlineItem, available: f32) bool {
        if (self.rough + it.width <= available) return true;
        if (!it.hasLetters()) return false;
        var longer = self.*;
        longer.add(it);
        return longer.width() <= available;
    }

    /// Whether the line, with its texts joined, does not fit.
    pub fn exceeds(measurer: TextMeasurer, line: []const InlineItem, available: f32) bool {
        var rounded: f32 = 0;
        for (line) |*it| rounded += if (it.trails) 0 else it.width;
        if (rounded <= available) return false;
        var exact: f32 = 0;
        for (line) |*it| {
            if (it.trails) continue;
            exact += if (it.hasLetters()) measurer.measure(it.text, it.font).width else it.width;
        }
        return exact > available;
    }

    fn widthOf(self: *const LineWidth, it: *const InlineItem) f32 {
        return if (it.hasLetters()) self.measurer.measure(it.text, it.font).width else it.width;
    }
};

fn joinable(a: *const InlineItem, b: *const InlineItem) ?[]const u8 {
    if (!a.hasLetters() or !b.hasLetters() or !sameText(a, b)) return null;
    return text_measure.joined(a.text, b.text);
}

fn sameText(a: *const InlineItem, b: *const InlineItem) bool {
    return a.node_id == b.node_id and a.level == b.level and a.trails == b.trails and a.is_tab == b.is_tab;
}

/// Makes one item of neighbouring words, so that they are painted as they were
/// measured, and gives every text its final width.
pub fn joinText(line: *std.ArrayList(InlineItem), measurer: TextMeasurer) void {
    var kept: usize = 0;
    for (line.items) |it| {
        if (kept > 0) if (joinable(&line.items[kept - 1], &it)) |text| {
            line.items[kept - 1].text = text;
            continue;
        };
        line.items[kept] = it;
        kept += 1;
    }
    line.shrinkRetainingCapacity(kept);
    for (line.items, 0..) |*it, i| {
        if (!it.hasLetters()) continue;
        it.width = measurer.measure(it.text, it.font).width;
        if (i + 1 == kept or !sameText(it, &line.items[i + 1])) it.width = text_measure.ceilUnit(it.width);
    }
}

/// Widens the spaces of a line until it is as wide as `available`.
pub fn justify(line: []InlineItem, line_w: f32, available: f32, measurer: TextMeasurer) void {
    // Text before a tab stays where it is.
    var first: usize = 0;
    for (line, 0..) |*it, i| if (it.is_tab) {
        first = i + 1;
    };
    var count: usize = 0;
    for (line[first..]) |*it| {
        if (it.hasLetters() and !it.trails) count += text_measure.countSpaces(it.text);
    }
    // Nothing grows at the end of the line.
    if (line.len > 0) {
        const last = &line[line.len - 1];
        if (last.hasLetters() and !last.trails and text_measure.endsInSpace(last.text)) count -|= 1;
    }
    if (count == 0 or available <= line_w) return;
    const each = @trunc((available - line_w) / @as(f32, @floatFromInt(count)) * 65536) / 65536;
    for (line[first..]) |*it| {
        if (!it.hasLetters() or it.trails or text_measure.countSpaces(it.text) == 0) continue;
        it.font.word_spacing += each;
        it.width = text_measure.ceilUnit(measurer.measure(it.text, it.font).width);
    }
}

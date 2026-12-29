//! Lines whose text runs in both directions: cuts text where its direction
//! changes, and puts the parts of a line in the order in which they are seen.

const std = @import("std");
const box = @import("box.zig");
const InlineItem = @import("inline_items.zig").InlineItem;
const TextMeasurer = @import("text_measure.zig").TextMeasurer;

/// Stands for a box between the text.
const object = "\u{FFFC}";

/// Gives every item its level. Text of several levels becomes several items.
pub fn split(allocator: std.mem.Allocator, items: *std.ArrayList(InlineItem), measurer: TextMeasurer, rtl: bool) box.LayoutError!void {
    if (measurer.levels_fn == null or !rtl and !mayTurn(items.items)) return withoutLevels(items.items, rtl);
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(allocator);
    for (items.items) |*it| try text.appendSlice(allocator, written(it));
    const levels = try measurer.levels(allocator, text.items, rtl) orelse return withoutLevels(items.items, rtl);
    defer allocator.free(levels);

    var parts: std.ArrayList(InlineItem) = .empty;
    errdefer parts.deinit(allocator);
    var at: usize = 0;
    all: for (items.items) |*it| {
        const own = levels[at..][0..written(it).len];
        at += own.len;
        var start: usize = 0;
        while (start < own.len) {
            var end = start + 1;
            while (end < own.len and own[end] == own[start]) end += 1;
            if (parts.items.len >= box.max_inline_items) break :all;
            var part = it.*;
            part.level = own[start];
            if (it.is_text and !it.is_hard_break) {
                part.font.rtl = part.level % 2 == 1;
                part.text = it.text[start..end];
                part.glued = start > 0 or it.glued;
                if (part.font.rtl or part.text.len < it.text.len) part.width = measurer.measure(part.text, part.font).width;
            }
            try parts.append(allocator, part);
            start = end;
        }
    }
    items.deinit(allocator);
    items.* = parts;
}

/// Text of one direction that nobody knows more about, and boxes between it.
fn withoutLevels(items: []InlineItem, rtl: bool) void {
    if (rtl) for (items) |*it| {
        it.level = if (it.is_text) 2 else 1;
    };
}

fn written(it: *const InlineItem) []const u8 {
    if (it.is_hard_break) return "\n";
    return if (it.is_text) it.text else object;
}

/// Letters from right to left and the marks for them start after U+0580.
fn mayTurn(items: []const InlineItem) bool {
    for (items) |*it| for (it.text) |b| if (b >= 0xD6) return true;
    return false;
}

/// The width of the items after the first that no line may part from it,
/// without white space at their end.
pub fn gluedWidth(items: []const InlineItem) f32 {
    var width: f32 = 0;
    var with_spaces: f32 = 0;
    for (items[1..]) |*it| {
        if (!it.glued) break;
        with_spaces += it.width;
        if (!it.collapsible_ws and !it.hangs) width = with_spaces;
    }
    return width;
}

/// Where the last item starts that may be the first of a line.
pub fn lastWord(items: []const InlineItem) usize {
    var i = items.len;
    while (i > 0) {
        i -= 1;
        if (!items[i].glued) break;
    }
    return i;
}

/// White space at the end of a line stands where the line ends.
pub fn settleEnd(line: []InlineItem, rtl: bool) void {
    var i = line.len;
    while (i > 0) {
        i -= 1;
        const it = &line[i];
        if (!it.is_text or std.mem.trim(u8, it.text, " \t").len > 0) return;
        it.level = @intFromBool(rtl);
        it.font.rtl = rtl;
    }
}

/// From the order of reading to that from left to right.
pub fn arrange(line: []InlineItem) void {
    var highest: u8 = 0;
    for (line) |*it| highest = @max(highest, it.level);
    var level = highest;
    while (level > 0) : (level -= 1) {
        var i: usize = 0;
        while (i < line.len) : (i += 1) {
            const start = i;
            while (i < line.len and line[i].level >= level) i += 1;
            std.mem.reverse(InlineItem, line[start..i]);
        }
    }
}

//! The text of text fields: its lines, where a position in it is on the screen, and painting it
//! with its selection and caret. Positions are UTF-16 offsets into the value, as scripts count.
//!
//! A field is two boxes: the control, and in it the editor, which clips the text and scrolls it.
//! `box_tree` makes the editor empty; `layoutFields` fills it once the control has its size.

const std = @import("std");
const css_mod = @import("css");
const html_mod = @import("html");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");
const stacking = @import("stacking.zig");
const box_tree = @import("box_tree.zig");
const convert = @import("style/convert.zig");
const field_buttons = @import("field_buttons.zig");

const Color = layout_mod.Color;
const DomId = html_mod.tree.NodeId;
const LayoutError = layout_mod.LayoutError;
const NodeId = layout_mod.NodeId;
const PageContext = page_mod.PageContext;
const Rect = layout_mod.Rect;
const TextFont = layout_mod.TextFont;
const TextMeasurer = layout_mod.TextMeasurer;

/// What the focused field shows besides its text.
pub const Edit = struct {
    field: DomId,
    start: u32 = 0,
    end: u32 = 0,
    /// Where the caret is; null for a field that shows none.
    caret: ?Position = null,
};

/// Where a line wraps, the end of one line and the start of the next are the same offset.
pub const Position = struct {
    offset: u32 = 0,
    /// At the end of the line before the wrap.
    upstream: bool = false,
};

const caret_width: f32 = 1;
const tab_columns: f32 = 8;
const placeholder_color: Color = .{ .r = 117, .g = 117, .b = 117 };
/// Chrome's selection colour on Linux. It is translucent, so that what is behind it shows.
const selection_color: Color = .{ .r = 0, .g = 65, .b = 198, .a = 204 };
const selected_text_color = Color.white;

/// A stretch of text without a line break in it. `end` leaves out the line feed that ends it.
pub const Line = struct {
    start: usize,
    end: usize,
    /// UTF-16 offset of `start`.
    units: u32,
    width: f32,
    /// The text goes on in the next line without a line feed between them.
    wraps: bool = false,
};

pub const Field = struct {
    dom: DomId,
    control: NodeId,
    editor: NodeId,
    /// What is shown: the value, a bullet for each of its characters, or the placeholder.
    text: []const u8,
    /// For a password, the value; the bullets stand for its characters.
    masked: ?[]const u8 = null,
    is_placeholder: bool,
    multiline: bool,
    color: Color,
    caret_color: Color,
    ellipsis: bool,
    buttons: field_buttons.Kind = .none,
    /// Whether the buttons can be seen and pressed.
    buttons_shown: bool = false,
    pressed_button: ?field_buttons.Button = null,
    lines: []const Line = &.{},
};

/// Whether an `input` shows its value as text that can be edited.
fn isTextInput(type_attribute: ?[]const u8) bool {
    const kind = std.mem.trim(u8, type_attribute orelse return true, " \t\r\n\x0c");
    const others = [_][]const u8{ "checkbox", "radio", "submit", "button", "reset", "image", "file", "hidden", "range", "color" };
    for (others) |other| {
        if (std.ascii.eqlIgnoreCase(kind, other)) return false;
    }
    return true;
}

pub fn isTextField(doc: *const html_mod.Document, id: DomId) bool {
    const tag = doc.get(id).htmlTag();
    if (std.mem.eql(u8, tag, "textarea")) return true;
    return std.mem.eql(u8, tag, "input") and isTextInput(doc.getAttr(id, "type"));
}

fn bullets(arena: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error![]const u8 {
    var count: usize = 0;
    for (value) |c| count += @intFromBool(c & 0xc0 != 0x80);
    const out = try arena.alloc([3]u8, count);
    @memset(out, std.unicode.utf8EncodeComptime(box_tree.password_bullet));
    return std.mem.sliceAsBytes(out);
}

fn childText(page: *PageContext, id: DomId) std.mem.Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var child = page.doc.get(id).first_child;
    while (child != html_mod.tree.none) : (child = page.doc.get(child).next_sibling) {
        const n = page.doc.get(child);
        if (n.kind == .text) try out.appendSlice(page.text_arena.allocator(), n.text);
    }
    return out.items;
}

/// Adds the editor of a control that is in the tree already.
pub fn build(
    page: *PageContext,
    dom: DomId,
    control: NodeId,
    style: layout_mod.LayoutStyle,
    extra: page_mod.NodePaintExtra,
    computed: ?*const css_mod.ComputedStyle,
) page_mod.RenderError!void {
    const multiline = std.mem.eql(u8, page.doc.get(dom).tag, "textarea");
    const value = if (multiline) try childText(page, dom) else page.doc.getAttr(dom, "value") orelse "";
    const placeholder = page.doc.getAttr(dom, "placeholder") orelse "";
    const masked = !multiline and std.ascii.eqlIgnoreCase(std.mem.trim(u8, page.doc.getAttr(dom, "type") orelse "", " \t\r\n\x0c"), "password");
    const caret_color = if (computed) |cs| cs.getColorForScheme("caret-color", extra.color_scheme) else null;

    const line_height = lineHeight(page, &style);
    var inner: layout_mod.LayoutStyle = .{
        .display = .block,
        .height = .{ .px = line_height * if (multiline) rows(page.doc.getAttr(dom, "rows")) else 1 },
        .overflow_x = .auto,
        .overflow_y = .auto,
    };
    inner.font_size = style.font_size;
    inner.font = style.font;
    inner.line_height = style.line_height;
    inner.color = style.color;
    inner.visible = style.visible;
    inner.pointer_events = style.pointer_events;
    inner.text_align = style.text_align;

    const editor = try page.tree.addNode(.element, inner);
    try box_tree.appendNodeMeta(page, dom, .{ .text_decoration = extra.text_decoration, .text_shadows = extra.text_shadows });
    page.tree.nodes.items[editor].interactive = true;
    try page.tree.appendChild(control, editor);
    if (!multiline) {
        // Gives the control the baseline of its text, also when it is empty.
        var strut = inner;
        strut.height = .auto;
        strut.overflow_x = .visible;
        strut.overflow_y = .visible;
        strut.visible = false;
        const id = try page.tree.addText("x", strut);
        try box_tree.appendNodeMeta(page, dom, .{});
        try page.tree.appendChild(editor, id);
    }

    const is_placeholder = value.len == 0;
    try page.fields.append(page.allocator, .{
        .dom = dom,
        .control = control,
        .editor = editor,
        .text = if (is_placeholder) placeholder else if (masked) try bullets(page.text_arena.allocator(), value) else value,
        .masked = if (masked and !is_placeholder) value else null,
        .is_placeholder = is_placeholder,
        .multiline = multiline,
        .color = if (is_placeholder and style.color.isVisible()) placeholder_color else style.color,
        .caret_color = if (caret_color) |c| convert.resolveColorValue(c, style.color) else style.color,
        .ellipsis = extra.text_overflow == .ellipsis,
        .buttons = if (multiline) .none else .ofInput(page.doc.getAttr(dom, "type") orelse ""),
    });
}

fn rows(attribute: ?[]const u8) f32 {
    const count = std.fmt.parseInt(u16, std.mem.trim(u8, attribute orelse return 2, " \t\r\n\x0c"), 10) catch return 2;
    return if (count == 0) 2 else @floatFromInt(count);
}

fn lineHeight(page: *const PageContext, style: *const layout_mod.LayoutStyle) f32 {
    if (style.line_height > 0 and std.math.isFinite(style.line_height)) return style.line_height;
    return page.textMeasurer().measure("", style.textFont()).line_height;
}

/// Measures the text of a field, like the painter in whole runs, because characters next to each
/// other can change each other's width. A run ends at a tab, which reaches to the next multiple of
/// eight spaces from the start of the line.
pub const Ruler = struct {
    measurer: TextMeasurer,
    font: TextFont,
    line_height: f32,
    tab: f32,

    fn of(page: *const PageContext, field: *const Field) Ruler {
        const style = &page.tree.nodes.items[field.editor].style;
        return .init(page.textMeasurer(), style.textFont(), lineHeight(page, style));
    }

    pub fn init(measurer: TextMeasurer, font: TextFont, line_height: f32) Ruler {
        var self: Ruler = .{ .measurer = measurer, .font = font, .line_height = line_height, .tab = 0 };
        self.tab = @max(1, self.xInRun(" ", 1) * tab_columns);
        return self;
    }

    /// Where the character at `at` starts, from the start of its run; the length of the run is its end.
    fn xInRun(self: Ruler, run: []const u8, at: usize) f32 {
        return self.measurer.clusterX(run, at, self.font);
    }

    /// Where the letters are in a line. They are whole pixels away from its top, as in other text.
    pub fn vertical(self: Ruler) struct { top: f32, height: f32, baseline: f32 } {
        const metrics = self.measurer.measure("", self.font);
        const height = metrics.ascent + metrics.descent;
        const top = @floor((self.line_height - height) * 0.5 + 0.001);
        return .{ .top = top, .height = height, .baseline = top + metrics.ascent };
    }

    fn afterTab(self: Ruler, x: f32) f32 {
        return (@floor(x / self.tab + 0.001) + 1) * self.tab;
    }

    /// Where the character at `at` of a line starts; the length of the line is its end.
    fn xOf(self: Ruler, line: []const u8, at: usize) f32 {
        var x: f32 = 0;
        var start: usize = 0;
        while (true) {
            const end = std.mem.indexOfScalarPos(u8, line, start, '\t') orelse line.len;
            if (at <= end) return x + self.xInRun(line[start..end], at - start);
            x = self.afterTab(x + self.xInRun(line[start..end], end - start));
            start = end + 1;
        }
    }

    fn width(self: Ruler, line: []const u8) f32 {
        return self.xOf(line, line.len);
    }

    /// The last cluster of a line, from `from` up to `to`, that starts at or before `x`, or `to` if
    /// all of them end before it.
    fn characterAt(self: Ruler, line: []const u8, from: usize, to: usize, x: f32) usize {
        var run_x: f32 = 0;
        var start: usize = 0;
        while (start < to) {
            const end = std.mem.indexOfScalarPos(u8, line, start, '\t') orelse line.len;
            const run = line[start..end];
            const before = self.measurer.clusterBefore(run, x - run_x, self.font);
            if (before < run.len) return std.math.clamp(start + before, from, to);
            run_x = self.afterTab(run_x + self.xInRun(run, run.len));
            if (end < line.len and run_x > x) return std.math.clamp(end, from, to);
            start = end + 1;
        }
        return to;
    }

    /// How much of `text` fits into `room`, at least one character. Measures only about as much as fits.
    fn fitting(self: Ruler, text: []const u8, room: f32) usize {
        var reach = characterStart(text, 0, 64, text.len);
        while (reach < text.len and self.width(text[0..reach]) <= room) reach = characterStart(text, reach, reach * 2, text.len);
        const fits = self.characterAt(text[0..reach], 0, reach, room);
        return if (fits == 0) characterStart(text, 0, 1, text.len) else fits;
    }
};

/// Length of the character at `at`; a byte that starts none stands alone.
fn characterLength(text: []const u8, at: usize) usize {
    const len = std.unicode.utf8ByteSequenceLength(text[at]) catch return 1;
    return if (at + len <= text.len) len else 1;
}

/// The first start of a character from `at` on, after `from`, or `to`.
fn characterStart(text: []const u8, from: usize, at: usize, to: usize) usize {
    var i = @max(at, from + 1);
    while (i < to and text[i] & 0xc0 == 0x80) i += 1;
    return @min(i, to);
}

fn unitsOf(c: u8) u32 {
    return if (c >= 0xf0) 2 else @intFromBool(c & 0xc0 != 0x80);
}

fn countUnits(text: []const u8) u32 {
    var units: u32 = 0;
    for (text) |c| units += unitsOf(c);
    return units;
}

/// The byte offset of a UTF-16 offset. One that splits a character is before it.
fn byteOffset(text: []const u8, units: u32) usize {
    var passed: u32 = 0;
    for (text, 0..) |c, i| {
        if (c & 0xc0 == 0x80) continue;
        if (passed + unitsOf(c) > units) return i;
        passed += unitsOf(c);
    }
    return text.len;
}

/// Offset in the value of an offset in the shown text, which has one bullet for each character.
fn valueUnits(field: *const Field, shown: u32) u32 {
    const value = field.masked orelse return shown;
    var characters: u32 = 0;
    var units: u32 = 0;
    for (value) |c| {
        if (c & 0xc0 == 0x80) continue;
        if (characters == shown) break;
        characters += 1;
        units += unitsOf(c);
    }
    return units;
}

fn shownUnits(field: *const Field, units: u32) u32 {
    const value = field.masked orelse return units;
    var characters: u32 = 0;
    for (value[0..byteOffset(value, units)]) |c| characters += @intFromBool(c & 0xc0 != 0x80);
    return characters;
}

/// Splits text into lines no wider than `room`, or only at line feeds when it is null.
pub fn breakLines(allocator: std.mem.Allocator, text: []const u8, ruler: Ruler, room: ?f32) std.mem.Allocator.Error![]const Line {
    var breaker: Breaker = .{ .allocator = allocator, .text = text, .ruler = ruler };
    var at: usize = 0;
    // Where the word at or before `at` ends.
    var end: usize = 0;
    while (at < text.len) {
        if (text[at] == '\n') {
            try breaker.end(at, false);
            at += 1;
            breaker.start = at;
            breaker.units += 1;
            continue;
        }
        if (end <= at) end = std.mem.indexOfAnyPos(u8, text, at, if (room == null) "\n" else " \t\n") orelse text.len;
        // Spaces after the last word of a line hang over its end.
        const limit = (room orelse {
            at = end;
            continue;
        }) + 0.01;
        if (end == at) {
            at += 1;
            continue;
        }
        const fits = ruler.fitting(text[breaker.start..end], limit);
        if (breaker.start + fits == end) {
            at = end;
            continue;
        }
        // A word wider than the field breaks anywhere.
        if (at == breaker.start) at += fits;
        try breaker.end(at, true);
    }
    try breaker.end(text.len, false);
    return breaker.lines.toOwnedSlice(allocator);
}

const Breaker = struct {
    allocator: std.mem.Allocator,
    text: []const u8,
    ruler: Ruler,
    lines: std.ArrayList(Line) = .empty,
    start: usize = 0,
    units: u32 = 0,

    fn end(self: *Breaker, at: usize, wraps: bool) std.mem.Allocator.Error!void {
        const text = self.text[self.start..at];
        try self.lines.append(self.allocator, .{ .start = self.start, .end = at, .units = self.units, .width = self.ruler.width(text), .wraps = wraps });
        self.units += countUnits(text);
        self.start = at;
    }
};

/// Places the editors in their controls and breaks their text into lines.
pub fn layoutFields(page: *PageContext) std.mem.Allocator.Error!void {
    for (page.fields.items) |*field| {
        const control = page.tree.nodes.items[field.control].geom;
        const style = &page.tree.nodes.items[field.editor].style;
        // As in Chrome, a line that leaves room in a field of one line is as high as the font wants.
        if (!field.multiline and lineHeight(page, style) < control.content.h) style.line_height = 0;
        const line_height = lineHeight(page, style);
        const room = control.content.w;
        field.lines = try breakLines(page.text_arena.allocator(), field.text, .of(page, field), if (field.multiline) @max(1, room) else null);

        const text_height = line_height * @as(f32, @floatFromInt(field.lines.len));
        var box = control.content;
        const padding = control.padding.h - control.content.h;
        if (field.multiline) {
            // The whole padding box shows text that is scrolled.
            box = control.padding;
        } else {
            box.y += @floor((control.content.h - line_height) / 2 + 0.5);
            box.h = line_height;
            box.w = @max(0, box.w - field_buttons.roomFor(field.buttons, style.font_size));
        }
        page.tree.syncBoxes(field.editor, box);
        const geom = &page.tree.nodes.items[field.editor].geom;
        geom.scroll_size = if (field.multiline)
            .{ .w = box.w, .h = @max(box.h, text_height + padding) }
        else
            .{ .w = @max(box.w, @round(field.lines[0].width)), .h = box.h };
    }
}

/// The field of a control, by its layout node.
pub fn find(page: *const PageContext, control: NodeId) ?*const Field {
    const index = std.sort.binarySearch(Field, page.fields.items, control, struct {
        fn order(id: NodeId, field: Field) std.math.Order {
            return std.math.order(id, field.control);
        }
    }.order) orelse return null;
    return &page.fields.items[index];
}

/// A field on a laid out page, for finding and moving through the positions in its text.
pub const View = struct {
    page: *PageContext,
    field: *const Field,

    pub fn of(page: *PageContext, control: NodeId) ?View {
        return .{ .page = page, .field = find(page, control) orelse return null };
    }

    fn editor(self: View) *layout_mod.LayoutNode {
        return &self.page.tree.nodes.items[self.field.editor];
    }

    /// Where line 0 starts, with the text not scrolled.
    fn origin(self: View) [2]f32 {
        const box = self.editor().geom.content;
        if (!self.field.multiline) return .{ box.x, box.y };
        const content = self.page.tree.nodes.items[self.field.control].geom.content;
        return .{ content.x, content.y };
    }

    /// The width that a line of text has.
    fn room(self: View) f32 {
        if (!self.field.multiline) return self.editor().geom.content.w;
        return self.page.tree.nodes.items[self.field.control].geom.content.w;
    }

    fn buttonsArea(self: View) ?Rect {
        const letters = Ruler.of(self.page, self.field).vertical();
        const content = self.page.tree.nodes.items[self.field.control].geom.content;
        return field_buttons.area(self.field.buttons, content, self.editor().style.font_size, letters.height);
    }

    /// The button at a point of the viewport, if the field shows it.
    pub fn buttonAt(self: View, x: f32, y: f32) ?field_buttons.Button {
        if (!self.field.buttons_shown) return null;
        const box = self.buttonsArea() orelse return null;
        const shown = layout_mod.getBoundingClientRect(&self.page.tree, self.field.editor) orelse return null;
        const own = self.editor().geom.border;
        return field_buttons.at(self.field.buttons, box, x - shown.x + own.x, y - shown.y + own.y);
    }

    fn lineIndent(self: View, line: Line) f32 {
        const free = @max(0, self.room() - line.width);
        return switch (self.editor().style.text_align) {
            .left => 0,
            .center => free / 2,
            .right => if (self.field.is_placeholder) free else @max(0, free - caret_width),
        };
    }

    /// The line of a shown offset, the later one where the text wraps unless `upstream`.
    fn lineAt(self: View, shown: u32, upstream: bool) usize {
        const lines = self.field.lines;
        var low: usize = 0;
        var high = lines.len;
        while (high - low > 1) {
            const middle = low + (high - low) / 2;
            if (lines[middle].units <= shown) low = middle else high = middle;
        }
        return if (upstream and low > 0 and lines[low].units == shown and lines[low - 1].wraps) low - 1 else low;
    }

    fn textOf(self: View, line: Line) []const u8 {
        return self.field.text[line.start..line.end];
    }

    /// Where the character at `at` of a line starts.
    fn xAt(self: View, line: Line, at: usize) f32 {
        return Ruler.of(self.page, self.field).xOf(self.textOf(line), at);
    }

    fn lineCount(self: View) usize {
        return if (self.field.is_placeholder) 1 else self.field.lines.len;
    }

    /// The caret at a position, relative to the start of the text. It is as high as the font.
    fn caretAt(self: View, position: Position) Rect {
        const ruler: Ruler = .of(self.page, self.field);
        const letters = ruler.vertical();
        if (self.field.is_placeholder) {
            const empty: Line = .{ .start = 0, .end = 0, .units = 0, .width = 0 };
            return .{ .x = self.lineIndent(empty), .y = letters.top, .w = caret_width, .h = letters.height };
        }
        const shown = shownUnits(self.field, position.offset);
        const index = self.lineAt(shown, position.upstream);
        const line = self.field.lines[index];
        const byte = byteOffset(self.textOf(line), shown - line.units);
        // It stays inside at the end, also where spaces hang over the end of a line.
        const end = if (self.field.multiline) self.room() else @max(self.room(), line.width);
        const x = @min(self.lineIndent(line) + self.xAt(line, byte), @max(0, end - caret_width));
        return .{ .x = x, .y = ruler.line_height * @as(f32, @floatFromInt(index)) + letters.top, .w = caret_width, .h = letters.height };
    }

    fn positionIn(self: View, index: usize, x: f32) Position {
        if (self.field.is_placeholder) return .{};
        const line = self.field.lines[index];
        const text = self.textOf(line);
        const target = x - self.lineIndent(line);
        var low = Ruler.of(self.page, self.field).characterAt(text, 0, text.len, target);
        if (low < text.len) {
            var next = low + characterLength(text, low);
            while (next < text.len and self.xAt(line, next) <= self.xAt(line, low)) next += characterLength(text, next);
            if (target > (self.xAt(line, low) + self.xAt(line, next)) / 2) low = next;
        }
        const shown = line.units + countUnits(text[0..low]);
        return .{ .offset = valueUnits(self.field, shown), .upstream = line.wraps and low == text.len };
    }

    /// The position nearest to a point of the viewport.
    pub fn positionAt(self: View, x: f32, y: f32) Position {
        const box = layout_mod.getBoundingClientRect(&self.page.tree, self.field.editor) orelse return .{};
        const start = self.origin();
        const own = self.editor().geom.content;
        const local_x = x - box.x + (own.x - start[0]) + self.editor().scroll_x;
        const local_y = y - box.y + (own.y - start[1]) + self.editor().scroll_y;
        const line = std.math.clamp(@floor(local_y / Ruler.of(self.page, self.field).line_height), 0, @as(f32, @floatFromInt(self.lineCount() - 1)));
        if (!std.math.isFinite(line) or !std.math.isFinite(local_x)) return .{};
        return self.positionIn(@intFromFloat(line), local_x);
    }

    /// How far from the start of the text the caret is, to come back to when it moves up and down.
    pub fn columnOf(self: View, position: Position) f32 {
        return self.caretAt(position).x;
    }

    /// `lines` lines further down, or up when negative. Past either end it is that end of the text.
    pub fn vertical(self: View, position: Position, lines: i64, column: f32) Position {
        if (self.field.is_placeholder) return .{};
        const from: i64 = @intCast(self.lineAt(shownUnits(self.field, position.offset), position.upstream));
        const to = from +| lines;
        if (to < 0) return .{};
        if (to >= self.field.lines.len) return .{ .offset = valueUnits(self.field, countUnits(self.field.text)) };
        return self.positionIn(@intCast(to), column);
    }

    /// Lines that Page Up and Page Down pass over.
    pub fn pageLines(self: View) i64 {
        const height = self.page.tree.nodes.items[self.field.control].geom.content.h;
        const lines = @floor(height * 0.875 / Ruler.of(self.page, self.field).line_height);
        return @intFromFloat(std.math.clamp(lines, 1, 10_000));
    }

    pub fn heightOf(self: View, lines: i64) f32 {
        return Ruler.of(self.page, self.field).line_height * @as(f32, @floatFromInt(lines));
    }

    /// How many lines away the paragraph before or after this one begins; 0 when there is none.
    pub fn linesOutOfParagraph(self: View, position: Position, backward: bool) i64 {
        if (self.field.is_placeholder) return 0;
        const lines = self.field.lines;
        const from = self.lineAt(shownUnits(self.field, position.offset), position.upstream);
        var at = from;
        if (backward) {
            while (at > 0 and lines[at - 1].wraps) at -= 1;
            return if (at == 0) 0 else @intCast(from - at + 1);
        }
        while (lines[at].wraps) at += 1;
        return if (at + 1 == lines.len) 0 else @intCast(at + 1 - from);
    }

    pub fn lineStart(self: View, position: Position) Position {
        if (self.field.is_placeholder) return .{};
        const line = self.field.lines[self.lineAt(shownUnits(self.field, position.offset), position.upstream)];
        return .{ .offset = valueUnits(self.field, line.units) };
    }

    pub fn lineEnd(self: View, position: Position) Position {
        if (self.field.is_placeholder) return .{};
        const line = self.field.lines[self.lineAt(shownUnits(self.field, position.offset), position.upstream)];
        const shown = line.units + countUnits(self.field.text[line.start..line.end]);
        return .{ .offset = valueUnits(self.field, shown), .upstream = line.wraps };
    }

    pub fn scroll(self: View) [2]f32 {
        return .{ self.editor().scroll_x, self.editor().scroll_y };
    }

    /// The least scrolling from `current` that shows the caret.
    pub fn scrollToShow(self: View, current: [2]f32, position: Position) [2]f32 {
        const caret = self.caretAt(position);
        const box = self.editor().geom.content;
        const start = self.origin();
        const x = caret.x + start[0] - box.x;
        const y = caret.y + start[1] - box.y;
        const below = start[1] - box.y;
        const bottom = @ceil(y + caret.h);
        return self.limit(.{
            if (x < current[0]) @round(x) else if (x + caret.w > current[0] + box.w) @round(x + caret.w - box.w) else current[0],
            if (@floor(y) < current[1]) @floor(y) - below else if (bottom > current[1] + box.h) bottom + below - box.h else current[1],
        });
    }

    fn limit(self: View, wanted: [2]f32) [2]f32 {
        const geom = self.editor().geom;
        return .{
            std.math.clamp(wanted[0], 0, @max(0, geom.scroll_size.w - geom.content.w)),
            std.math.clamp(wanted[1], 0, @max(0, geom.scroll_size.h - geom.content.h)),
        };
    }

    /// Scrolls as far as the text goes and returns how far that is. The render list shows it once it
    /// is built again.
    pub fn setScroll(self: View, wanted: [2]f32) [2]f32 {
        const node = self.editor();
        const to = self.limit(wanted);
        node.scroll_x = to[0];
        node.scroll_y = to[1];
        node.geom.scroll_offset = .{ .w = to[0], .h = to[1] };
        return to;
    }
};

/// Puts the text of every field into the render list, inside the clip of its editor.
pub fn paint(page: *PageContext) LayoutError!void {
    if (page.fields.items.len == 0) return;
    var list = stacking.RenderDisplayList.init(page.allocator);
    errdefer list.deinit();
    try list.commands.ensureTotalCapacity(page.allocator, page.render_list.commands.items.len);
    for (page.render_list.commands.items) |cmd| {
        const view = editorAt(page, cmd) orelse {
            try list.push(cmd);
            continue;
        };
        // The buttons are next to the editor, outside of its clip.
        if (view.field.buttons_shown) if (view.buttonsArea()) |area| {
            const box = view.editor().geom.content;
            try field_buttons.paint(page.allocator, view.field.buttons, .{ .x = @round(area.x + cmd.rect.x - box.x), .y = @round(area.y + cmd.rect.y - box.y), .w = area.w, .h = area.h }, view.field.pressed_button, view.field.control, &list);
        };
        try list.push(cmd);
        try paintField(view, cmd.rect, &list);
    }
    page.render_list.deinit();
    page.render_list = list;
}

/// The field whose visible editor a command starts to clip.
fn editorAt(page: *PageContext, cmd: stacking.RenderCommand) ?View {
    if (cmd.kind != .push_clip) return null;
    const node = page.tree.nodes.items[cmd.node_id];
    const field = find(page, node.parent) orelse return null;
    if (field.editor != cmd.node_id or !node.style.visible) return null;
    return .{ .page = page, .field = field };
}

fn paintField(view: View, clip: Rect, list: *stacking.RenderDisplayList) LayoutError!void {
    const field = view.field;
    const node = view.editor();
    const edit: ?Edit = if (view.page.edit) |shown| (if (shown.field == field.dom) shown else null) else null;
    const start = view.origin();
    // `clip` is where the scrolling of the boxes around the field put the editor.
    const x0 = clip.x + start[0] - node.geom.content.x - node.scroll_x;
    const y0 = clip.y + start[1] - node.geom.content.y - node.scroll_y;

    var selected: [2]usize = .{ 0, 0 };
    if (edit) |e| if (!field.is_placeholder and e.end > e.start) {
        selected = .{ byteOffset(field.text, shownUnits(field, e.start)), byteOffset(field.text, shownUnits(field, e.end)) };
    };
    const ruler: Ruler = .of(view.page, field);
    const line_height = ruler.line_height;
    const baseline = ruler.vertical().baseline;

    const first: usize = @intFromFloat(std.math.clamp(@floor((clip.y - y0) / line_height), 0, @as(f32, @floatFromInt(field.lines.len))));
    for (field.lines[first..], first..) |line, index| {
        const y = y0 + line_height * @as(f32, @floatFromInt(index));
        if (y >= clip.bottom()) break;
        const row: Row = .{ .view = view, .ruler = ruler, .line = line, .x = x0 + view.lineIndent(line), .y = y, .baseline = y + baseline, .clip = clip, .ellipsis = field.ellipsis and edit == null, .list = list };
        const from = std.math.clamp(selected[0], line.start, line.end) - line.start;
        const to = std.math.clamp(selected[1], line.start, line.end) - line.start;
        // The line feed after a selected line counts as a space.
        const newline = !line.wraps and selected[0] <= line.end and selected[1] > line.end;
        if (from < to or newline) {
            const left = row.x + view.xAt(line, from);
            const right = row.x + view.xAt(line, to) + if (newline) ruler.tab / tab_columns else 0;
            const area = (Rect{ .x = left, .y = y, .w = right - left, .h = line_height }).intersect(clip);
            if (area.w > 0 and area.h > 0) try list.push(.{ .kind = .fill_rect, .node_id = field.editor, .rect = area, .color = selection_color });
        }
        try row.draw(0, from, field.color);
        try row.draw(from, to, selected_text_color);
        try row.draw(to, line.end - line.start, field.color);
    }

    const position = (edit orelse return).caret orelse return;
    if (!field.caret_color.isVisible()) return;
    var caret = view.caretAt(position);
    caret.x = @floor(caret.x + x0);
    caret.y = y0 + caret.y;
    const area = caret.intersect(clip);
    if (area.w > 0 and area.h > 0) try list.push(.{ .kind = .fill_rect, .node_id = field.editor, .rect = area, .color = field.caret_color });
}

const Row = struct {
    view: View,
    ruler: Ruler,
    line: Line,
    x: f32,
    y: f32,
    baseline: f32,
    clip: Rect,
    ellipsis: bool,
    list: *stacking.RenderDisplayList,

    /// Draws one part of the line, without what lies outside the clip.
    fn draw(self: Row, from: usize, to: usize, color: Color) LayoutError!void {
        const text = self.view.textOf(self.line);
        const shown = self.visible(text, from, to);
        var at = if (self.ellipsis) from else shown[0];
        while (at < shown[1]) {
            // Tabs draw nothing.
            if (text[at] == '\t') {
                at += 1;
                continue;
            }
            const end = std.mem.indexOfScalarPos(u8, text[0..shown[1]], at, '\t') orelse shown[1];
            defer at = end;
            const left = self.x + self.ruler.xOf(text, at);
            const right = self.x + self.ruler.xOf(text, end);
            if (right <= left) continue;
            try self.list.push(.{
                .kind = .draw_text,
                .node_id = self.view.field.editor,
                .rect = .{ .x = left, .y = self.y, .w = right - left, .h = self.ruler.line_height },
                .color = color,
                .text = text[at..end],
                .font = self.ruler.font,
                .baseline = self.baseline,
                .ellipsis_max_x = if (self.ellipsis) self.clip.right() else null,
            });
        }
    }

    /// The part of the text that reaches into the clip, with a character more at the end.
    fn visible(self: Row, text: []const u8, from: usize, to: usize) [2]usize {
        const start = self.ruler.characterAt(text, from, to, self.clip.x - self.x);
        const end = self.ruler.characterAt(text, start, to, self.clip.right() - self.x);
        return .{ start, if (end < to) @min(to, end + characterLength(text, end)) else to };
    }
};

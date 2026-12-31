//! What a `<select>` shows while its list is closed: the label of the chosen option and an arrow. Its
//! options have no boxes then, but the widest of them decides how wide it is.

const std = @import("std");
const css_mod = @import("css");
const html_mod = @import("html");
const layout_mod = @import("layout");
const box_tree = @import("box_tree.zig");
const page_mod = @import("page.zig");

const DomId = html_mod.tree.NodeId;
const Document = html_mod.Document;
const LayoutStyle = layout_mod.LayoutStyle;
const NodePaintExtra = page_mod.NodePaintExtra;
const PageContext = page_mod.PageContext;
const RenderError = page_mod.RenderError;
const none = html_mod.tree.none;

/// The space that Chrome leaves before the label and for the arrow.
const label_gap: f32 = 4;
const arrow_room: f32 = 16;
const arrow_reach: f32 = 4;

/// Whether the element is a `<select>` that opens a list. Others show their options all the time.
pub fn isDropDown(doc: *const Document, id: DomId) bool {
    if (!std.mem.eql(u8, doc.get(id).htmlTag(), "select") or doc.hasAttr(id, "multiple")) return false;
    const size = std.fmt.parseInt(u32, css_mod.parser.trimCss(doc.getAttr(id, "size") orelse ""), 10) catch 0;
    return size <= 1;
}

/// Puts the label and the arrow beside each other, in the middle of the control.
pub fn shape(style: *LayoutStyle) void {
    style.inline_level = style.inline_level or style.display == .inline_block or style.display == .inline_flow;
    style.display = .flex;
    style.align_items = .center;
}

/// Goes through the options of a `<select>` in the order of the document.
const Options = struct {
    doc: *const Document,
    select: DomId,
    at: DomId,

    fn of(doc: *const Document, select: DomId) Options {
        return .{ .doc = doc, .select = select, .at = select };
    }

    fn next(self: *Options) ?DomId {
        while (true) {
            // Options are in the select or in a group of it, and nothing in an option is one.
            const node = self.doc.get(self.at);
            const tag = node.htmlTag();
            const is_open = self.at == self.select or std.mem.eql(u8, tag, "optgroup");
            if (is_open and node.first_child != none) {
                self.at = node.first_child;
            } else {
                while (self.at != self.select and self.doc.get(self.at).next_sibling == none) self.at = self.doc.get(self.at).parent;
                if (self.at == self.select) return null;
                self.at = self.doc.get(self.at).next_sibling;
            }
            if (std.mem.eql(u8, self.doc.get(self.at).htmlTag(), "option")) return self.at;
        }
    }
};

/// HTML, "ask for a reset": the last that is chosen, or the first that can be. A live page says `checked`
/// of the option that a person or script chose.
fn chosen(doc: *const Document, select: DomId) ?DomId {
    if (doc.hasAttr(select, "data-zbe-no-choice")) return null;
    var by_choice: ?DomId = null;
    var by_markup: ?DomId = null;
    var first: ?DomId = null;
    var options: Options = .of(doc, select);
    while (options.next()) |id| {
        if (doc.hasAttr(id, "checked")) by_choice = id;
        if (doc.hasAttr(id, "selected")) by_markup = id;
        if (first == null and !doc.hasAttr(id, "disabled")) first = id;
    }
    return by_choice orelse by_markup orelse first;
}

/// The label of an option, with single spaces.
fn labelOf(page: *PageContext, option: DomId) std.mem.Allocator.Error![]const u8 {
    const a = page.text_arena.allocator();
    const doc = &page.doc;
    if (doc.getAttr(option, "label")) |label| if (label.len > 0) return label;
    var out: std.ArrayList(u8) = .empty;
    var at = option;
    while (true) {
        const node = doc.get(at);
        if (node.kind == .text) {
            var words = std.mem.tokenizeAny(u8, node.text, " \t\r\n\x0c");
            const starts_apart = node.text.len > 0 and std.ascii.isWhitespace(node.text[0]);
            var is_first = true;
            while (words.next()) |word| : (is_first = false) {
                const needs_space = !is_first or starts_apart;
                if (out.items.len > 0 and needs_space and out.items[out.items.len - 1] != ' ') try out.append(a, ' ');
                try out.appendSlice(a, word);
            }
            if (out.items.len > 0 and node.text.len > 0 and std.ascii.isWhitespace(node.text[node.text.len - 1]) and out.items[out.items.len - 1] != ' ') try out.append(a, ' ');
        }
        if (node.first_child != none) {
            at = node.first_child;
            continue;
        }
        while (at != option and doc.get(at).next_sibling == none) at = doc.get(at).parent;
        if (at == option) break;
        at = doc.get(at).next_sibling;
    }
    return std.mem.trimEnd(u8, out.items, " ");
}

/// Adds what is in the control, which is in the tree already. `style` is that of the element.
pub fn build(page: *PageContext, dom: DomId, control: layout_mod.NodeId, style: LayoutStyle, extra: NodePaintExtra, has_arrow: bool) RenderError!void {
    const text = box_tree.textStyle(style);
    const measurer = page.textMeasurer();
    const font = style.textFont();
    var width: f32 = 0;
    var options: Options = .of(&page.doc, dom);
    while (options.next()) |id| width = @max(width, measurer.measure(try labelOf(page, id), font).width);

    var label = text;
    label.display = .block;
    // It gives way when the page makes the control narrower.
    label.width = .{ .px = width };
    label.height = .{ .px = style.line_height orelse measurer.measure("", font).line_height };
    label.flex_grow = 1;
    label.white_space = .pre;
    label.overflow_x = .hidden;
    label.overflow_y = .hidden;
    if (has_arrow) label.margin.left = label_gap;
    const box = try add(page, dom, control, label, .{ .text_decoration = extra.text_decoration, .text_shadows = extra.text_shadows });
    if (chosen(&page.doc, dom)) |id| {
        const shown = try labelOf(page, id);
        if (shown.len > 0) {
            var line = box_tree.textStyle(label);
            line.white_space = .pre;
            const inner = try page.tree.addText(shown, line);
            try box_tree.appendNodeMeta(page, dom, .{ .text_decoration = extra.text_decoration, .text_shadows = extra.text_shadows });
            page.tree.nodes.items[inner].interactive = true;
            try page.tree.appendChild(box, inner);
        }
    }
    if (!has_arrow) return;

    // The arrow is a corner of the border of a box without content.
    var arrow = text;
    arrow.display = .block;
    arrow.flex_shrink = 0;
    arrow.width = .{ .px = 0 };
    arrow.height = .{ .px = 0 };
    arrow.margin = .{ .left = arrow_room / 2 - arrow_reach, .right = arrow_room / 2 - arrow_reach };
    arrow.border = .{ .left = arrow_reach, .right = arrow_reach, .top = arrow_reach + 1 };
    arrow.border_color = style.color;
    var look: NodePaintExtra = .{};
    look.border_styles = .{ .left = .solid, .right = .solid, .top = .solid };
    look.border_widths = .{ .left = arrow_reach, .right = arrow_reach, .top = arrow_reach + 1 };
    look.border_colors = .{ .left = .transparent, .right = .transparent, .top = style.color };
    _ = try add(page, dom, control, arrow, look);
}

fn add(page: *PageContext, dom: DomId, parent: layout_mod.NodeId, style: LayoutStyle, extra: NodePaintExtra) RenderError!layout_mod.NodeId {
    const id = try page.tree.addNode(.element, style);
    try box_tree.appendNodeMeta(page, dom, extra);
    page.tree.nodes.items[id].interactive = true;
    try page.tree.appendChild(parent, id);
    return id;
}

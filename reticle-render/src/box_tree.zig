const std = @import("std");
const css_mod = @import("css");
const html_mod = @import("html");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");
const style_map = @import("style_map.zig");
const table_boxes = @import("table_boxes.zig");
const page_images = @import("page_images.zig");
const replaced_elements = @import("replaced_elements.zig");
const text_field = @import("text_field.zig");
const drop_down = @import("drop_down.zig");
const effects = @import("style/effects.zig");
const counters_mod = @import("counters.zig");
const content_parts = @import("content_parts.zig");

const PageContext = page_mod.PageContext;
const RenderOptions = page_mod.RenderOptions;
const NodePaintExtra = page_mod.NodePaintExtra;
const RenderError = page_mod.RenderError;
const mapComputedStyle = style_map.mapComputedStyle;
const MappedStyle = style_map.MappedStyle;
const loadImageFromSrc = page_images.loadImageFromSrc;
const serializeDomToXml = page_images.serializeDomToXml;

/// What a password field shows for each character.
pub const password_bullet: u21 = 0x2022;

/// The styles of the pseudo-elements of an element.
pub const PseudoStyles = std.EnumArray(css_mod.PseudoElement, ?*const css_mod.StyleSet.Shared);

/// What the style of a pseudo-element puts into it. Without parts there is none.
const Content = struct {
    parts: ?[]const content_parts.Part,
    quotes: []const [2][]const u8,
};

pub const BuildCtx = struct {
    in_word: bool = false,
    page: *PageContext,
    dom_to_elem: []const ?usize,
    computed: []const ?*const css_mod.StyleSet.Shared,
    /// By element. Empty when none has any.
    pseudos: []const PseudoStyles,
    counters: counters_mod.Counters,
    /// The changes of a style that has some.
    changes: std.AutoHashMapUnmanaged(*const css_mod.StyleSet.Shared, counters_mod.Changes) = .empty,
    contents: std.AutoHashMapUnmanaged(*const css_mod.StyleSet.Shared, Content) = .empty,
    /// What a shared style means for boxes. The page keeps its parts, so they are shared too.
    mapped: std.AutoHashMapUnmanaged(*const css_mod.StyleSet.Shared, MappedStyle) = .empty,
    arena: std.mem.Allocator,
    options: RenderOptions,
    vp_w: f32,
    vp_h: f32,

    pub fn buildSubtree(
        self: *BuildCtx,
        dom_id: html_mod.tree.NodeId,
        parent_layout: layout_mod.NodeId,
        parent_style: layout_mod.LayoutStyle,
        parent_extra: NodePaintExtra,
        depth: usize,
    ) RenderError!void {
        if (depth >= layout_mod.box.max_depth or self.page.tree.isFull()) return;
        const dn = self.page.doc.get(dom_id);

        switch (dn.kind) {
            .text => {
                if (isAllWhitespace(dn.text) and !separates(&self.page.tree, parent_layout, parent_style)) return;
                return self.addText(dom_id, parent_layout, dn.text, textStyle(parent_style), parent_extra);
            },
            .element => {},
            else => return,
        }

        const tag = dn.htmlTag();
        // What belongs in an <svg> has no box outside of one.
        const is_svg = dn.namespace == .svg and std.mem.eql(u8, dn.tag, "svg");
        if (isSkippedTag(tag) or (dn.namespace == .svg and !is_svg)) return;

        const ei = self.dom_to_elem[dom_id] orelse return;
        const shared = self.computed[ei] orelse return;
        // The same style has the same parent style, so what it inherits is the same.
        const mapped = try self.mappedOf(shared, parent_style, parent_extra);
        var style = mapped.style;
        var extra = mapped.extra;

        if (style.display == .none) return;
        try self.countWith(shared, depth);
        if (parent_layout == self.page.tree.root) style.holds_fixed = effects.holdsFixed(&shared.style, true);
        if (mapped.contents) return self.buildChildren(dom_id, parent_layout, style, extra, depth);
        const detached = style.position == .absolute or style.position == .fixed or style.float != .none;
        const separate = detached or style.display != .inline_flow;
        const previous = self.in_word;
        if (separate) self.in_word = false;
        defer if (separate) {
            self.in_word = detached and previous;
        };
        if (style.display == .table_cell) {
            style.colspan = spanAttr(self.page.doc.getAttr(dom_id, "colspan"), 1, 1000);
            style.rowspan = spanAttr(self.page.doc.getAttr(dom_id, "rowspan"), 0, 65534);
        } else if (style.display.isColumn()) {
            style.colspan = spanAttr(self.page.doc.getAttr(dom_id, "span"), 1, 1000);
        }

        // Inline <svg>: serialize subtree and rasterize via svg_mod.
        if (is_svg) {
            try self.buildSvgElement(dom_id, parent_layout, style, extra, &shared.style);
            return;
        }

        // Replaced <img>: decode from data: URI or preloaded resource map.
        if (std.mem.eql(u8, tag, "img")) {
            try self.buildImgElement(dom_id, parent_layout, style, extra, &shared.style, mapped.replacement);
            return;
        }
        if (mapped.replacement) |image| if (parent_layout != self.page.tree.root) {
            return self.addReplaced(dom_id, parent_layout, image.id, page_images.naturalSize(&image), replacedStyle(style), extra);
        };

        if (replaced_elements.isEmptyEmbed(&self.page.doc, dom_id)) return;
        if (replaced_elements.naturalSize(&self.page.doc, dom_id)) |natural| {
            var replaced = replacedStyle(style);
            replaced_elements.applySizeAttributes(&replaced, &shared.style, &self.page.doc, dom_id);
            return self.addReplaced(dom_id, parent_layout, 0, natural, replaced, extra);
        }

        if (std.mem.eql(u8, tag, "input")) {
            const kind = self.page.doc.getAttr(dom_id, "type") orelse "";
            if (std.ascii.eqlIgnoreCase(kind, "checkbox") or std.ascii.eqlIgnoreCase(kind, "radio")) {
                style.stands_on_border = true;
                drawToggle(&style, &extra);
            } else drawField(&style, &extra);
        }

        const is_drop_down = drop_down.isDropDown(&self.page.doc, dom_id);
        if (is_drop_down) drop_down.shape(&style);

        const is_interactive = std.mem.eql(u8, tag, "a") or
            std.mem.eql(u8, tag, "input") or
            std.mem.eql(u8, tag, "button") or
            std.mem.eql(u8, tag, "select") or
            std.mem.eql(u8, tag, "textarea") or
            self.page.doc.hasAttr(dom_id, "onclick") or
            self.page.doc.hasAttr(dom_id, "tabindex");

        const lid = try self.page.tree.addNode(.element, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.own_boxes[dom_id] = lid;
        self.page.tree.nodes.items[lid].interactive = is_interactive;
        try self.page.tree.appendChild(parent_layout, lid);

        if (text_field.isTextField(&self.page.doc, dom_id)) return text_field.build(self.page, dom_id, lid, style, extra, &shared.style);

        if (is_drop_down) {
            const has_arrow = !std.mem.eql(u8, shared.style.getOrInitial("appearance"), "none");
            return drop_down.build(self.page, dom_id, lid, style, extra, has_arrow);
        }

        // The buttons among the inputs carry their label in the value attribute.
        if (std.mem.eql(u8, tag, "input")) {
            const label = self.page.doc.getAttr(dom_id, "value") orelse "";
            if (label.len > 0) try self.addText(dom_id, lid, label, textStyle(style), extra);
            return;
        }
        // What is in these is for browsers that do not know them.
        if (std.mem.eql(u8, tag, "progress") or std.mem.eql(u8, tag, "meter")) return;
        if (std.mem.eql(u8, tag, "br") or std.mem.eql(u8, tag, "wbr")) {
            // Chrome gives them the font and line height of the text around
            // them, and lets a line end at <wbr> whatever white-space says.
            var ts = textStyle(parent_style);
            ts.white_space = .pre_line;
            ts.clear = style.clear;
            return self.addText(dom_id, lid, if (tag.len == 2) "\n" else layout_mod.zero_width_space, ts, extra);
        }

        try self.buildChildren(dom_id, lid, style, extra, depth);
        try table_boxes.complete(self.page, self.arena, dom_id, lid, style, extra);
    }

    fn mappedOf(self: *BuildCtx, shared: *const css_mod.StyleSet.Shared, parent_style: layout_mod.LayoutStyle, parent_extra: NodePaintExtra) RenderError!MappedStyle {
        const known = try self.mapped.getOrPut(self.arena, shared);
        if (!known.found_existing) {
            errdefer self.mapped.removeByPtr(known.key_ptr);
            known.value_ptr.* = try mapComputedStyle(self.page, self.options, &shared.style, parent_style.pointer_events, self.vp_w, self.vp_h, parent_extra);
            const changes: counters_mod.Changes = try .of(self.arena, &shared.style, &self.counters.room);
            if (changes.cost > 0) try self.changes.put(self.arena, shared, changes);
            if (try content_parts.onlyImage(self.arena, shared.style.get("content") orelse "")) |url| {
                known.value_ptr.replacement = try page_images.styleImage(self.page, &self.options, url);
            }
        }
        return known.value_ptr.*;
    }

    fn countWith(self: *BuildCtx, shared: *const css_mod.StyleSet.Shared, depth: usize) RenderError!void {
        if (self.changes.count() > 0) if (self.changes.getPtr(shared)) |changes| try self.counters.apply(changes, depth);
    }

    /// Adds the box of a pseudo-element. It belongs to its element, but is not that one's own box.
    /// `style` is that of the element.
    fn buildPseudo(self: *BuildCtx, dom_id: html_mod.tree.NodeId, which: css_mod.PseudoElement, parent: layout_mod.NodeId, parent_style: layout_mod.LayoutStyle, parent_extra: NodePaintExtra, depth: usize) RenderError!void {
        const shared = self.pseudos[self.dom_to_elem[dom_id] orelse return].get(which) orelse return;
        const content = try self.contentOf(shared);
        if (content.parts == null) return;
        const mapped = try self.mappedOf(shared, parent_style, parent_extra);
        if (mapped.style.display == .none or self.page.tree.isFull()) return;

        try self.countWith(shared, depth);
        if (mapped.contents) return self.addContent(dom_id, parent, content, mapped.style, mapped.extra);
        const detached = mapped.style.position == .absolute or mapped.style.position == .fixed or mapped.style.float != .none;
        const separate = detached or mapped.style.display != .inline_flow;
        const previous = self.in_word;
        if (separate) self.in_word = false;
        defer if (separate) {
            self.in_word = detached and previous;
        };
        const id = try self.page.tree.addNode(.element, mapped.style);
        try appendNodeMeta(self.page, dom_id, mapped.extra);
        self.page.tree.nodes.items[id].interactive = self.page.tree.nodes.items[parent].interactive;
        try self.page.tree.appendChild(parent, id);
        try self.addContent(dom_id, id, content, mapped.style, mapped.extra);
        try table_boxes.complete(self.page, self.arena, dom_id, id, mapped.style, mapped.extra);
    }

    /// Adds the text and the images of a pseudo-element in their order. `style` is that of its box.
    fn addContent(self: *BuildCtx, dom_id: html_mod.tree.NodeId, parent: layout_mod.NodeId, content: Content, style: layout_mod.LayoutStyle, extra: NodePaintExtra) RenderError!void {
        const inner = textStyle(style);
        var text: std.ArrayList(u8) = .empty;
        for (content.parts.?) |part| switch (part) {
            .items => |items| if (!try self.generate(dom_id, &text, items, content.quotes)) break,
            .image => |url| {
                // One that did not come takes no place.
                const image = try page_images.styleImage(self.page, &self.options, url) orelse continue;
                if (text.items.len > 0) try self.addText(dom_id, parent, text.items, inner, extra);
                text = .empty;
                if (self.page.tree.isFull()) return;
                const id = try self.page.tree.addReplaced(image.id, page_images.naturalSize(&image), replacedStyle(inner));
                try appendNodeMeta(self.page, dom_id, .{ .image_rendering = extra.image_rendering });
                self.page.tree.nodes.items[id].interactive = self.page.tree.nodes.items[parent].interactive;
                try self.page.tree.appendChild(parent, id);
            },
        };
        if (text.items.len > 0 and !self.page.tree.isFull()) try self.addText(dom_id, parent, text.items, inner, extra);
    }

    fn contentOf(self: *BuildCtx, shared: *const css_mod.StyleSet.Shared) RenderError!Content {
        const known = try self.contents.getOrPut(self.arena, shared);
        if (!known.found_existing) {
            errdefer self.contents.removeByPtr(known.key_ptr);
            const content = shared.style.getOrInitial("content");
            const quotes = shared.style.getOrInitial("quotes");
            const fits = self.counters.room.take(content.len + quotes.len);
            known.value_ptr.* = .{
                .parts = if (fits) try content_parts.of(self.arena, content) else null,
                .quotes = if (fits) try css_mod.generated_content.marksOf(self.arena, quotes) else &.{},
            };
        }
        return known.value_ptr.*;
    }

    /// Adds the text of `items` to `out`. Returns false once that is too much.
    fn generate(self: *BuildCtx, dom_id: html_mod.tree.NodeId, out: *std.ArrayList(u8), items: []const css_mod.generated_content.Item, quotes: []const [2][]const u8) RenderError!bool {
        const a = self.page.text_arena.allocator();
        for (items) |item| {
            const before = out.items.len;
            const fits = switch (item) {
                .text => |text| try self.counters.add(a, out, text),
                .attribute => |attribute| blk: {
                    const doc = &self.page.doc;
                    // Letter case counts only in XML.
                    const is_html = doc.get(dom_id).namespace == .html and !doc.has_exact_names;
                    const value = doc.getAttr(dom_id, if (is_html) attribute.lower_name else attribute.name);
                    break :blk try self.counters.add(a, out, value orelse attribute.fallback);
                },
                .counter => |counter| try self.counters.write(a, out, counter),
                .quote => |quote| try self.counters.quote(a, out, quote, quotes),
            };
            if (!fits) {
                out.shrinkRetainingCapacity(before);
                return false;
            }
        }
        return true;
    }

    fn addText(
        self: *BuildCtx,
        dom_id: html_mod.tree.NodeId,
        parent: layout_mod.NodeId,
        text: []const u8,
        style: layout_mod.LayoutStyle,
        extra: NodePaintExtra,
    ) RenderError!void {
        const shown = try extra.text_transform.applyInFlow(self.page.text_arena.allocator(), text, &self.in_word);
        const id = try self.page.tree.addText(shown, style);
        try appendNodeMeta(self.page, dom_id, .{ .text_decoration = extra.text_decoration, .text_shadows = extra.text_shadows });
        self.page.tree.nodes.items[id].interactive = self.page.tree.nodes.items[parent].interactive;
        try self.page.tree.appendChild(parent, id);
    }

    fn buildChildren(
        self: *BuildCtx,
        dom_id: html_mod.tree.NodeId,
        layout: layout_mod.NodeId,
        style: layout_mod.LayoutStyle,
        extra: NodePaintExtra,
        depth: usize,
    ) RenderError!void {
        const doc = &self.page.doc;
        var count: usize = 0;
        var counted = self.page.flat.childrenOf(doc, dom_id);
        while (counted.next()) |id| {
            const n = doc.get(id);
            count += @intFromBool(n.kind == .element or n.kind == .text and !isAllWhitespace(n.text));
        }
        const has_pseudos = self.pseudos.len > 0;
        try self.page.tree.reserveChildren(layout, count + 2 * @as(usize, @intFromBool(has_pseudos)));
        defer self.counters.leave(depth);
        if (has_pseudos) try self.buildPseudo(dom_id, .before, layout, style, extra, depth + 1);
        // A closed <details> only shows its first <summary>.
        const closed = std.mem.eql(u8, doc.get(dom_id).htmlTag(), "details") and !doc.hasAttr(dom_id, "open");
        var children = self.page.flat.childrenOf(doc, dom_id);
        while (children.next()) |child| {
            if (closed and !std.mem.eql(u8, doc.get(child).htmlTag(), "summary")) continue;
            try self.buildSubtree(child, layout, style, extra, depth + 1);
            if (closed) break;
        }
        if (has_pseudos) try self.buildPseudo(dom_id, .after, layout, style, extra, depth + 1);
    }

    fn addReplaced(self: *BuildCtx, dom_id: html_mod.tree.NodeId, parent: layout_mod.NodeId, image_id: u32, natural: layout_mod.Natural, style: layout_mod.LayoutStyle, extra: NodePaintExtra) RenderError!void {
        const id = try self.page.tree.addReplaced(image_id, natural, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.own_boxes[dom_id] = id;
        self.page.tree.nodes.items[id].interactive = self.page.tree.nodes.items[parent].interactive;
        try self.page.tree.appendChild(parent, id);
    }

    fn buildImgElement(
        self: *BuildCtx,
        dom_id: html_mod.tree.NodeId,
        parent_layout: layout_mod.NodeId,
        in_style: layout_mod.LayoutStyle,
        extra: NodePaintExtra,
        computed: *const css_mod.ComputedStyle,
        replacement: ?page_mod.DecodedImage,
    ) RenderError!void {
        var style = replacedStyle(in_style);
        const attr_w = parseAttrFloat(self.page.doc.getAttr(dom_id, "width"));
        const attr_h = parseAttrFloat(self.page.doc.getAttr(dom_id, "height"));
        replaced_elements.applySizeAttributes(&style, computed, &self.page.doc, dom_id);

        var img_id: u32 = 0;
        var natural: layout_mod.Natural = .of(attr_w orelse 0, attr_h orelse 0);

        const decoded = replacement orelse found: {
            if (self.options.pictures) |pictures| switch (pictures.of(&self.page.doc, dom_id)) {
                .item => |picture| break :found try page_images.addPicture(self.page, self.options, picture, attr_w, attr_h),
                .unknown => break :found null,
                .none => {},
            };
            const src = self.page.doc.getAttr(dom_id, "src") orelse break :found null;
            break :found try loadImageFromSrc(self.page, self.options, src, attr_w, attr_h);
        };
        if (decoded) |image| {
            img_id = image.id;
            natural = page_images.naturalSize(&image);
        }
        return self.addReplaced(dom_id, parent_layout, img_id, natural, style, extra);
    }

    fn buildSvgElement(
        self: *BuildCtx,
        dom_id: html_mod.tree.NodeId,
        parent_layout: layout_mod.NodeId,
        in_style: layout_mod.LayoutStyle,
        extra: NodePaintExtra,
        computed: *const css_mod.ComputedStyle,
    ) RenderError!void {
        var style = replacedStyle(in_style);
        const w = replaced_elements.svgLength(self.page.doc.getAttr(dom_id, "width"), style.font_size);
        const h = replaced_elements.svgLength(self.page.doc.getAttr(dom_id, "height"), style.font_size);
        if (computed.get("width") == null) style.width = w orelse .auto;
        if (computed.get("height") == null) style.height = h orelse .auto;

        var xml_buf: std.ArrayList(u8) = .empty;
        defer xml_buf.deinit(self.page.allocator);
        try serializeDomToXml(self.page.allocator, &self.page.doc, &self.options, dom_id, &xml_buf, 0);

        var natural: layout_mod.Natural = .{};
        var img_id: u32 = 0;
        if (xml_buf.items.len > 0) {
            if (try page_images.addSvg(self.page, &self.options, xml_buf.items, page_images.sizeHint(pixelsOf(style.width)), page_images.sizeHint(pixelsOf(style.height)))) |image| {
                img_id = image.id;
                natural = image.natural.?;
            }
        }
        // A length in the attributes can depend on the font.
        if (w) |v| natural.w = pixelsOf(v);
        if (h) |v| natural.h = pixelsOf(v);
        return self.addReplaced(dom_id, parent_layout, img_id, natural, style, extra);
    }
};

fn pixelsOf(length: layout_mod.Length) ?f32 {
    return if (length == .px) length.px else null;
}

/// The style of text in a box with the given style.
pub fn textStyle(style: layout_mod.LayoutStyle) layout_mod.LayoutStyle {
    var out = style;
    // How a cell places its content says nothing of the text in its lines.
    if (style.display != .inline_flow) out.vertical_align = .baseline;
    out.display = .inline_flow;
    out.inline_level = false;
    out.background_color = layout_mod.Color.transparent;
    out.border_color = layout_mod.Color.transparent;
    out.border = .{};
    out.padding = .{};
    out.margin = .{};
    out.width = .auto;
    out.height = .auto;
    out.min_width = .auto;
    out.max_width = .auto;
    out.min_height = .auto;
    out.max_height = .auto;
    out.position = .static;
    out.float = .none;
    out.clear = .none;
    out.z_index = null;
    out.opacity = 1.0;
    out.overflow_x = .visible;
    out.overflow_y = .visible;
    out.relative_edges = null;
    out.aspect_ratio = null;
    out.prefers_natural_ratio = false;
    out.flex_grow = 0;
    out.flex_shrink = 1;
    out.flex_basis = .auto;
    out.order = 0;
    out.align_self = .auto;
    out.justify_self = .auto;
    out.safe = .{};
    out.grid_column_start = 0;
    out.grid_column_end = 0;
    out.grid_column_span = 0;
    out.grid_row_start = 0;
    out.grid_row_end = 0;
    out.grid_row_span = 0;
    out.grid_line_names = null;
    out.container_type = .normal;
    return out;
}

/// Whether white space alone, as the next child of `parent`, can be seen.
fn separates(tree: *const layout_mod.LayoutTree, parent: layout_mod.NodeId, style: layout_mod.LayoutStyle) bool {
    const p = &tree.nodes.items[parent];
    switch (p.style.display) {
        .block, .inline_block, .table_cell, .table_caption => {},
        .inline_flow => return true,
        else => return false,
    }
    if (style.white_space.keepsNewlines()) return true;
    if (p.children.items.len == 0) return false;
    const before = &tree.nodes.items[p.children.items[p.children.items.len - 1]];
    if (before.style.float != .none or before.style.position == .absolute or before.style.position == .fixed) return true;
    return before.kind == .text or before.style.display == .inline_flow or before.style.isInlineAtomic();
}

/// The look of a check box or radio button that the page does not style itself. It is not a part
/// of the computed style, and takes no space from the page.
fn drawToggle(style: *layout_mod.LayoutStyle, extra: *NodePaintExtra) void {
    if (style.background_color.isVisible() or !std.meta.eql(style.border, .{})) return;
    if (style.box_sizing != .border_box) return;
    const line: layout_mod.Color = .{ .r = 118, .g = 118, .b = 118, .a = 255 };
    style.background_color = .{ .r = 255, .g = 255, .b = 255, .a = 255 };
    style.border_color = line;
    inline for (.{ "top", "right", "bottom", "left" }) |side| {
        @field(style.border, side) = 1;
        @field(extra.border_styles, side) = .solid;
        @field(extra.border_widths, side) = 1;
        @field(extra.border_colors, side) = line;
    }
}

/// The browser paints the frame of a field that the page does not style as a flat one, although the
/// style says `inset`.
fn drawField(style: *const layout_mod.LayoutStyle, extra: *NodePaintExtra) void {
    if (!std.meta.eql(style.background_color, .white)) return;
    const own: layout_mod.Color = .{ .r = 118, .g = 118, .b = 118, .a = 255 };
    inline for (.{ "top", "right", "bottom", "left" }) |side| {
        if (@field(extra.border_styles, side) != .inset or @field(style.border, side) != 2) return;
        if (!std.meta.eql(@field(extra.border_colors, side), @as(?layout_mod.Color, own))) return;
    }
    extra.border_styles = .{};
}

/// Layout places an inline image like an inline block. An image is no part of a table either.
fn replacedStyle(style: layout_mod.LayoutStyle) layout_mod.LayoutStyle {
    var out = style;
    if (out.display == .inline_flow or table_boxes.isPart(out.display)) out.display = .inline_block;
    return out;
}

pub fn appendNodeMeta(page: *PageContext, dom_id: html_mod.tree.NodeId, extra: NodePaintExtra) RenderError!void {
    try page.layout_to_dom.append(page.allocator, dom_id);
    try page.node_extras.append(page.allocator, extra);
}

fn spanAttr(raw: ?[]const u8, min: u16, max: u16) u16 {
    const s = css_mod.parser.trimCss(raw orelse return 1);
    const v = std.fmt.parseInt(u32, s, 10) catch return 1;
    return @intCast(std.math.clamp(v, min, max));
}

fn parseAttrFloat(raw: ?[]const u8) ?f32 {
    const s = css_mod.parser.trimCss(raw orelse return null);
    if (s.len == 0) return null;
    const stripped = if (std.mem.endsWith(u8, s, "px")) s[0 .. s.len - 2] else s;
    const v = std.fmt.parseFloat(f32, stripped) catch return null;
    if (!std.math.isFinite(v) or v <= 0) return null;
    return v;
}

pub fn isAllWhitespace(s: []const u8) bool {
    for (s) |c| {
        if (c != ' ' and c != '\t' and c != '\n' and c != '\r' and c != '\x0c') return false;
    }
    return true;
}

fn isSkippedTag(tag: []const u8) bool {
    const skipped = [_][]const u8{
        "head", "style", "script", "meta", "link", "title", "noscript", "template",
    };
    for (skipped) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

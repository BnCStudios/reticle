const std = @import("std");
const css_mod = @import("css");
const html_mod = @import("html");
const layout_mod = @import("layout");
const svg_mod = @import("svg");
const page_mod = @import("page.zig");
const style_map = @import("style_map.zig");
const page_images = @import("page_images.zig");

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

fn bullets(arena: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error![]const u8 {
    var count: usize = 0;
    for (value) |c| count += @intFromBool(c & 0xc0 != 0x80);
    const out = try arena.alloc([3]u8, count);
    @memset(out, std.unicode.utf8EncodeComptime(password_bullet));
    return std.mem.sliceAsBytes(out);
}

pub const BuildCtx = struct {
    page: *PageContext,
    dom_to_elem: []const ?usize,
    computed: []const ?css_mod.ComputedStyle,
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
        if (depth >= layout_mod.box.max_depth) return;
        const dn = self.page.doc.get(dom_id);

        switch (dn.kind) {
            .text => {
                if (isAllWhitespace(dn.text)) return;
                var ts = parent_style;
                ts.display = .inline_flow;
                ts.background_color = layout_mod.Color.transparent;
                ts.border_color = layout_mod.Color.transparent;
                ts.border = .{};
                ts.padding = .{};
                ts.margin = .{};
                ts.width = .auto;
                ts.height = .auto;
                ts.min_width = .auto;
                ts.max_width = .auto;
                ts.min_height = .auto;
                ts.max_height = .auto;
                ts.position = .static;
                ts.float = .none;
                ts.z_index = null;
                ts.opacity = 1.0;
                const tid = try self.page.tree.addText(dn.text, ts);
                const text_extra: NodePaintExtra = .{
                    .text_decoration = parent_extra.text_decoration,
                    .text_shadows = parent_extra.text_shadows,
                };
                try appendNodeMeta(self.page, dom_id, text_extra);
                self.page.tree.nodes.items[tid].interactive = self.page.tree.nodes.items[parent_layout].interactive;
                try self.page.tree.appendChild(parent_layout, tid);
                return;
            },
            .element => {},
            else => return,
        }

        if (isSkippedTag(dn.tag)) return;

        const ei = self.dom_to_elem[dom_id] orelse return;
        const cs_ptr: ?*const css_mod.ComputedStyle = if (self.computed[ei]) |*cs| cs else null;
        const mapped = if (cs_ptr) |cs|
            try mapComputedStyle(self.page, self.options, cs, parent_style.font_size, parent_style.pointer_events, self.vp_w, self.vp_h, parent_extra)
        else
            MappedStyle{};
        const style = mapped.style;
        const extra = mapped.extra;

        if (style.display == .none) return;

        // Inline <svg>: serialize subtree and rasterize via svg_mod.
        if (std.mem.eql(u8, dn.tag, "svg")) {
            try self.buildSvgElement(dom_id, parent_layout, style, extra);
            return;
        }

        // Replaced <img>: decode from data: URI or preloaded resource map.
        if (std.mem.eql(u8, dn.tag, "img")) {
            try self.buildImgElement(dom_id, parent_layout, style, extra);
            return;
        }

        const is_interactive = std.mem.eql(u8, dn.tag, "a") or
            std.mem.eql(u8, dn.tag, "input") or
            std.mem.eql(u8, dn.tag, "button") or
            std.mem.eql(u8, dn.tag, "select") or
            std.mem.eql(u8, dn.tag, "textarea") or
            self.page.doc.hasAttr(dom_id, "onclick") or
            self.page.doc.hasAttr(dom_id, "tabindex");

        const lid = try self.page.tree.addNode(.element, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.tree.nodes.items[lid].interactive = is_interactive;
        try self.page.tree.appendChild(parent_layout, lid);

        // Form controls (<input>) carry display text in value/placeholder attributes.
        if (std.mem.eql(u8, dn.tag, "input")) {
            const value = self.page.doc.getAttr(dom_id, "value");
            const is_password = std.ascii.eqlIgnoreCase(self.page.doc.getAttr(dom_id, "type") orelse "", "password");
            const label = if (value != null and is_password)
                try bullets(self.page.text_arena.allocator(), value.?)
            else
                value orelse self.page.doc.getAttr(dom_id, "placeholder") orelse "";
            if (label.len > 0) {
                var ts = style;
                ts.display = .inline_flow;
                ts.background_color = layout_mod.Color.transparent;
                ts.border_color = layout_mod.Color.transparent;
                ts.border = .{};
                ts.padding = .{};
                ts.margin = .{};
                ts.width = .auto;
                ts.height = .auto;
                ts.position = .static;
                ts.float = .none;
                ts.z_index = null;
                ts.opacity = 1.0;
                const tid = try self.page.tree.addText(label, ts);
                try appendNodeMeta(self.page, dom_id, .{
                    .text_decoration = extra.text_decoration,
                    .text_shadows = extra.text_shadows,
                });
                self.page.tree.nodes.items[tid].interactive = true;
                try self.page.tree.appendChild(lid, tid);
            }
            return;
        }

        var child = dn.first_child;
        while (child != html_mod.tree.none) {
            try self.buildSubtree(child, lid, style, extra, depth + 1);
            child = self.page.doc.get(child).next_sibling;
        }
    }

    fn buildImgElement(
        self: *BuildCtx,
        dom_id: html_mod.tree.NodeId,
        parent_layout: layout_mod.NodeId,
        in_style: layout_mod.LayoutStyle,
        extra: NodePaintExtra,
    ) RenderError!void {
        var style = in_style;
        const attr_w = parseAttrFloat(self.page.doc.getAttr(dom_id, "width"));
        const attr_h = parseAttrFloat(self.page.doc.getAttr(dom_id, "height"));
        if (style.width == .auto) {
            if (attr_w) |w| style.width = .{ .px = w };
        }
        if (style.height == .auto) {
            if (attr_h) |h| style.height = .{ .px = h };
        }

        var img_id: u32 = 0;
        var iw: f32 = attr_w orelse 0;
        var ih: f32 = attr_h orelse 0;

        if (self.page.doc.getAttr(dom_id, "src")) |src| {
            if (try loadImageFromSrc(self.page, self.options, src, attr_w, attr_h)) |decoded| {
                img_id = decoded.id;
                iw = @floatFromInt(decoded.width);
                ih = @floatFromInt(decoded.height);
            }
        }

        const lid = try self.page.tree.addImage(img_id, iw, ih, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.tree.nodes.items[lid].interactive = self.page.tree.nodes.items[parent_layout].interactive;
        try self.page.tree.appendChild(parent_layout, lid);
    }

    fn buildSvgElement(
        self: *BuildCtx,
        dom_id: html_mod.tree.NodeId,
        parent_layout: layout_mod.NodeId,
        in_style: layout_mod.LayoutStyle,
        extra: NodePaintExtra,
    ) RenderError!void {
        const style = in_style;
        const attr_w = parseAttrFloat(self.page.doc.getAttr(dom_id, "width"));
        const attr_h = parseAttrFloat(self.page.doc.getAttr(dom_id, "height"));
        const opt_w: ?u32 = resolveOptionalU32(style.width, attr_w);
        const opt_h: ?u32 = resolveOptionalU32(style.height, attr_h);

        var xml_buf: std.ArrayList(u8) = .empty;
        defer xml_buf.deinit(self.page.allocator);
        try serializeDomToXml(self.page.allocator, &self.page.doc, dom_id, &xml_buf, 0);

        var img_id: u32 = 0;
        var iw: f32 = attr_w orelse 32;
        var ih: f32 = attr_h orelse 32;

        if (xml_buf.items.len > 0 and self.page.images.items.len < self.options.max_images) {
            const svg_img_opt = svg_mod.renderSvg(self.page.allocator, xml_buf.items, opt_w, opt_h, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
            if (svg_img_opt) |svg_img| {
                const next_id: u32 = @intCast(self.page.images.items.len + 1);
                errdefer self.page.allocator.free(svg_img.pixels);
                try self.page.images.append(self.page.allocator, .{
                    .id = next_id,
                    .width = svg_img.width,
                    .height = svg_img.height,
                    .pixels = svg_img.pixels,
                });
                img_id = next_id;
                iw = @floatFromInt(svg_img.width);
                ih = @floatFromInt(svg_img.height);
            }
        }

        const lid = try self.page.tree.addImage(img_id, iw, ih, style);
        try appendNodeMeta(self.page, dom_id, extra);
        self.page.tree.nodes.items[lid].interactive = self.page.tree.nodes.items[parent_layout].interactive;
        try self.page.tree.appendChild(parent_layout, lid);
    }
};

pub fn appendNodeMeta(page: *PageContext, dom_id: html_mod.tree.NodeId, extra: NodePaintExtra) RenderError!void {
    try page.layout_to_dom.append(page.allocator, dom_id);
    try page.node_extras.append(page.allocator, extra);
}

fn parseAttrFloat(raw: ?[]const u8) ?f32 {
    const s = css_mod.parser.trimCss(raw orelse return null);
    if (s.len == 0) return null;
    const stripped = if (std.mem.endsWith(u8, s, "px")) s[0 .. s.len - 2] else s;
    const v = std.fmt.parseFloat(f32, stripped) catch return null;
    if (!std.math.isFinite(v) or v <= 0) return null;
    return v;
}

fn resolveOptionalU32(len: layout_mod.Length, attr_val: ?f32) ?u32 {
    const v: f32 = switch (len) {
        .px => |p| p,
        else => attr_val orelse return null,
    };
    if (!std.math.isFinite(v) or v < 1 or v > 4096) return null;
    return @intFromFloat(@round(v));
}

fn isAllWhitespace(s: []const u8) bool {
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

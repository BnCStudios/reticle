const std = @import("std");
const html_mod = @import("html");
const layout_mod = @import("layout");
const css_mod = @import("css");
const font_mod = @import("font");
const text_measurer = @import("text_measurer.zig");
const corner_radii_mod = @import("corner_radii.zig");
const box_shadow = @import("box_shadow.zig");
const collapsed_borders = @import("collapsed_borders.zig");
const border_style = @import("border_style.zig");
const transform = @import("transform.zig");
const blend_mode = @import("blend_mode.zig");
const filters_mod = @import("filters.zig");
const image_fit = @import("image_fit.zig");
const background_image = @import("background_image.zig");
const text_paint_style = @import("text_paint_style.zig");
const stacking = @import("stacking.zig");
const gradient = @import("gradient.zig");
const text_field = @import("text_field.zig");
const flat_tree = @import("flat_tree.zig");
const notice_mod = @import("notice.zig");

pub const max_viewport_dim: u32 = 4096;
pub const max_viewport_pixels: u64 = 4096 * 4096;
pub const max_images: usize = 256;
pub const max_svg_xml_bytes: usize = 512 * 1024;

pub const RenderError = error{
    InvalidViewport,
    OutOfMemory,
} || html_mod.tree.Error || layout_mod.LayoutError;

pub const ResourceEntry = struct {
    url: []const u8,
    bytes: []const u8,
};

pub const DecodedImage = struct {
    id: u32,
    width: u32,
    height: u32,
    pixels: []const u8,
    /// The size that the image says it has, if that is not the number of its pixels.
    natural: ?layout_mod.Natural = null,
    /// Whether the caller of `buildPage` keeps the pixels.
    is_borrowed: bool = false,
    /// The pixels come from the caller once they are painted.
    later: ?Later = null,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        if (!self.is_borrowed) allocator.free(self.pixels);
        self.* = undefined;
    }
};

/// RGBA.
pub const Pixels = struct { width: u32, height: u32, bytes: []const u8 };

/// A picture that is not decoded yet.
pub const Later = struct {
    handle: *anyopaque,
    /// Another one for another picture.
    hash: u64,
};

/// What an `<img>` shows.
pub const Picture = union(enum) {
    /// They must outlive the page.
    pixels: Pixels,
    svg: []const u8,
    /// Of this size. `Pictures.loader` makes the pixels.
    later: struct { width: u32, height: u32, picture: Later },
};

/// Asked for each picture each time that it is painted.
pub const Loader = struct {
    pub const Size = struct { width: u32, height: u32 };

    ctx: *anyopaque,
    /// Null shows nothing. The pixels have to stay until the next call.
    load: *const fn (ctx: *anyopaque, handle: *anyopaque) error{OutOfMemory}!?Pixels,
    /// The size of the whole picture in device pixels, before clipping.
    /// A smaller decode changes the sampling grid but never the layout.
    loadSized: ?*const fn (ctx: *anyopaque, handle: *anyopaque, size: Size) error{OutOfMemory}!?Pixels = null,

    pub fn loadFor(self: Loader, handle: *anyopaque, size: Size) error{OutOfMemory}!?Pixels {
        if (self.loadSized) |sized| return sized(self.ctx, handle, size);
        return self.load(self.ctx, handle);
    }
};

/// Finds what a `url()` in a style stands for.
pub const StylePictures = struct {
    ctx: *anyopaque,
    /// Asked once in a page for each address, as the style has it. Null shows nothing.
    find: *const fn (ctx: *anyopaque, url: []const u8) error{OutOfMemory}!?Picture,
};

/// What `<img>` elements show, each of which has its number in `attribute`. Page content must not be
/// able to set that. An element with the attribute but without a known number shows nothing.
pub const Pictures = struct {
    attribute: []const u8,
    items: []const Picture,
    /// Must outlive the page.
    loader: ?Loader = null,

    pub fn of(self: Pictures, doc: *const html_mod.Document, id: html_mod.tree.NodeId) union(enum) { none, item: Picture, unknown } {
        const number = doc.getAttr(id, self.attribute) orelse return .none;
        const i = std.fmt.parseInt(usize, number, 10) catch return .unknown;
        return if (i < self.items.len) .{ .item = self.items[i] } else .unknown;
    }
};

/// The style sheets of shadow trees, by the number that their host has in `attribute`. Page content
/// must not be able to set that.
pub const ShadowSheets = struct {
    attribute: []const u8,
    by_host: *const std.AutoHashMapUnmanaged(u32, []const *css_mod.StyleCache.Sheet),

    pub fn of(self: ShadowSheets, doc: *const html_mod.Document, host: html_mod.tree.NodeId) []const *css_mod.StyleCache.Sheet {
        const number = std.fmt.parseInt(u32, doc.getAttr(host, self.attribute) orelse "", 10) catch return &.{};
        return self.by_host.get(number) orelse &.{};
    }
};

pub const RenderOptions = struct {
    viewport_width: u32 = 800,
    viewport_height: u32 = 600,
    /// Style sheets and styles from earlier pages. Without it, every page starts anew.
    style_cache: ?*css_mod.StyleCache = null,
    external_stylesheets: []const []const u8 = &.{},
    /// Style sheets of `style_cache`, after the external ones.
    author_sheets: []const *css_mod.StyleCache.Sheet = &.{},
    /// Also of `style_cache`. The other style sheets are not for shadow trees.
    shadow_sheets: ?ShadowSheets = null,
    /// Whether the text of `<style>` elements counts, after the other style sheets of their tree.
    reads_style_elements: bool = true,
    resources: []const ResourceEntry = &.{},
    /// An `<img>` without a number shows what its address says.
    pictures: ?Pictures = null,
    /// Without it, styles name `resources` and `data:` addresses.
    style_pictures: ?StylePictures = null,
    /// Must outlive the page. Without it, text has simple built-in letters.
    fonts: ?*font_mod.Library = null,
    background: layout_mod.Color = layout_mod.Color.white,
    color_scheme: css_mod.ColorScheme = .light,
    reduced_motion: css_mod.ReducedMotion = .no_preference,
    medium: css_mod.Medium = .screen,
    max_images: usize = max_images,
    /// The page's decoded pixels and live raster decoder scratch together.
    max_image_bytes: usize = 256 << 20,
    /// The element that `:focus` matches, named by an attribute only it has.
    focused: ?css_mod.Attribute = null,
    /// The name of an attribute that says what the style attribute beside it sets, where that is not
    /// its text. Page content must not be able to set it.
    style_override: ?[]const u8 = null,
    /// The name of an attribute that a slot has if it was given something, even if that is not in the
    /// document. Page content must not be able to set it.
    filled_slot: ?[]const u8 = null,

    pub fn styleOf(self: *const RenderOptions, doc: *const html_mod.Document, id: html_mod.tree.NodeId) ?[]const u8 {
        if (self.style_override) |name| if (doc.getAttr(id, name)) |css| return css;
        return doc.getAttr(id, "style");
    }
};

pub const max_gradients: usize = 512;

/// One layer of a background. It has a gradient or an image.
pub const BackgroundLayer = struct {
    gradient_index: ?u32 = null,
    image: background_image.BackgroundImageSpec = .{},
};

pub const BackgroundSlice = struct { start: u32 = 0, len: u32 = 0 };

/// Per-layout-node paint metadata not represented in `layout_mod.LayoutStyle`.
pub const NodePaintExtra = struct {
    corner_radii: corner_radii_mod.CornerRadiiSpec = .{},
    gradient_index: ?u32 = null,
    has_solid_bg: bool = true,
    shadows: box_shadow.ShadowSlice = .{},
    border_styles: border_style.BorderEdgeStyles = .{},
    border_widths: border_style.BorderWidths = .{},
    border_colors: border_style.BorderColors = .{},
    outline: border_style.OutlineSpec = .{},
    transforms: transform.TransformList = .{},
    transform_origin: transform.TransformOrigin = .{},
    mix_blend_mode: blend_mode.MixBlendMode = .normal,
    isolation_isolate: bool = false,
    filters: filters_mod.FilterList = .{},
    image_rendering: image_fit.ImageRendering = .auto,
    object_fit: image_fit.ObjectFit = .fill,
    object_position: image_fit.Position2D = image_fit.Position2D.center,
    bg_image: background_image.BackgroundImageSpec = .{},
    /// The layers under that gradient or image, the topmost first.
    lower_backgrounds: BackgroundSlice = .{},
    text_decoration: text_paint_style.TextDecoration = .{},
    text_shadows: text_paint_style.TextShadowSlice = .{},
    clip_rect: ?[4]?f32 = null,
    text_transform: @import("text_transform.zig").Transform = .none,
    text_overflow: text_paint_style.TextOverflow = .clip,
    color_scheme: css_mod.ColorScheme = .light,
    /// Of a cell: without content it shows no background or border.
    hides_if_empty: bool = false,
    /// The borders of a table and all parts of it, if they collapse. Of the page.
    collapsed_borders: ?*const collapsed_borders.Borders = null,

    /// The radii of the inner side of the border, around the padding box `padding`.
    pub fn paddingRadii(self: *const NodePaintExtra, padding: layout_mod.Rect) corner_radii_mod.ResolvedCornerRadii {
        const b = self.border_widths;
        const outer = self.corner_radii.resolve(padding.w + b.left + b.right, padding.h + b.top + b.bottom);
        return outer.insetEdges(b.top, b.right, b.bottom, b.left, padding.w, padding.h);
    }

    /// The radii of the content box of an image, inside its border and its padding.
    pub fn contentRadii(self: *const NodePaintExtra, outer: layout_mod.Rect, inner: layout_mod.Rect) corner_radii_mod.ResolvedCornerRadii {
        const left, const top = .{ inner.x - outer.x, inner.y - outer.y };
        return self.corner_radii.resolve(outer.w, outer.h).insetEdges(top, outer.w - left - inner.w, outer.h - top - inner.h, left, inner.w, inner.h);
    }

    /// Where the background colour ends if a border hides its edge. Like Chrome,
    /// under the middle of the border, so that it does not shine through round
    /// corners. Null if it fills the whole box.
    pub fn backgroundUnderBorder(
        self: *const NodePaintExtra,
        box: layout_mod.Rect,
        radii: corner_radii_mod.ResolvedCornerRadii,
    ) ?struct { layout_mod.Rect, corner_radii_mod.ResolvedCornerRadii } {
        if (radii.isZero() or !self.border_styles.isAllSolid()) return null;
        inline for (.{ "top", "right", "bottom", "left" }) |edge| {
            if (@field(self.border_widths, edge) <= 0) return null;
            const color = @field(self.border_colors, edge) orelse return null;
            if (color.a != 255) return null;
        }
        const top = self.border_widths.top / 2.0;
        const right = self.border_widths.right / 2.0;
        const bottom = self.border_widths.bottom / 2.0;
        const left = self.border_widths.left / 2.0;
        const inside: layout_mod.Rect = .{ .x = box.x + left, .y = box.y + top, .w = box.w - left - right, .h = box.h - top - bottom };
        if (inside.w <= 0 or inside.h <= 0) return null;
        return .{ inside, radii.insetEdges(top, right, bottom, left, inside.w, inside.h) };
    }
};

pub const PageContext = struct {
    allocator: std.mem.Allocator,
    doc: html_mod.Document,
    /// Which of its nodes are in which when it is shown.
    flat: flat_tree.FlatTree = .{},
    tree: layout_mod.LayoutTree,
    display_list: layout_mod.DisplayList,
    render_list: stacking.RenderDisplayList,
    images: std.ArrayList(DecodedImage) = .empty,
    /// Failed attempts take a slot too, even though they have no pixels.
    failed_images: usize = 0,
    /// Image id by data URL. Zero remembers a failed decode.
    data_images: std.StringHashMapUnmanaged(u32) = .empty,
    /// The box of the root element, which the background of the viewport is placed in.
    root_element: ?layout_mod.NodeId = null,
    /// Image id by what `url()` in a style says. Zero for one that shows nothing.
    style_images: std.StringHashMapUnmanaged(u32) = .empty,
    /// What the pixels take that were made for this page.
    image_bytes: usize = 0,
    loader: ?Loader = null,
    /// The node that each box belongs to. An element can have more boxes than its own, such as those of
    /// its pseudo-elements.
    layout_to_dom: std.ArrayList(html_mod.tree.NodeId) = .empty,
    /// By node: the element's own box, or `invalid_node`.
    own_boxes: []layout_mod.NodeId = &.{},
    node_extras: std.ArrayList(NodePaintExtra) = .empty,
    gradients: std.ArrayList(gradient.BackgroundGradient) = .empty,
    backgrounds: std.ArrayList(BackgroundLayer) = .empty,
    shadows: std.ArrayList(box_shadow.BoxShadow) = .empty,
    text_shadows: std.ArrayList(text_paint_style.TextShadow) = .empty,
    text_arena: std.heap.ArenaAllocator,
    /// The own box of each element that the caller numbered. The caller fills this in.
    boxes: std.AutoHashMapUnmanaged(u32, layout_mod.NodeId) = .empty,
    fonts: ?*font_mod.Library = null,
    /// In tree order.
    fields: std.ArrayList(text_field.Field) = .empty,
    /// The field that shows a selection or caret. The render list shows them once it is built again.
    edit: ?text_field.Edit = null,
    /// Shown like `edit`, once the render list is built again.
    notice: ?notice_mod.Notice = null,
    /// The library's serial, kept to notice that another one took its place.
    font_serial: u32 = 0,

    pub fn deinit(self: *PageContext) void {
        for (self.images.items) |*img| img.deinit(self.allocator);
        self.images.deinit(self.allocator);
        self.boxes.deinit(self.allocator);
        self.text_shadows.deinit(self.allocator);
        self.shadows.deinit(self.allocator);
        self.gradients.deinit(self.allocator);
        self.backgrounds.deinit(self.allocator);
        self.node_extras.deinit(self.allocator);
        self.layout_to_dom.deinit(self.allocator);
        self.fields.deinit(self.allocator);
        self.render_list.deinit();
        self.display_list.deinit();
        self.tree.deinit();
        self.doc.deinit();
        self.text_arena.deinit();
        self.* = undefined;
    }

    /// Measures text the way that this page paints it.
    pub fn textMeasurer(self: *const PageContext) layout_mod.TextMeasurer {
        return text_measurer.of(self.fonts);
    }

    /// Whether there is room for one image more. Their number alone says little about their size.
    pub fn mayDecode(self: *const PageContext, options: *const RenderOptions) bool {
        return self.images.items.len + self.failed_images < options.max_images and self.image_bytes < options.max_image_bytes;
    }

    /// Takes the pixels over, or frees them when all of them together are too many.
    pub fn addDecoded(self: *PageContext, options: *const RenderOptions, width: u32, height: u32, pixels: []const u8) error{OutOfMemory}!?DecodedImage {
        errdefer self.allocator.free(pixels);
        self.image_bytes +|= pixels.len;
        if (self.image_bytes > options.max_image_bytes) {
            self.allocator.free(pixels);
            return null;
        }
        return try self.addImage(.{ .id = 0, .width = width, .height = height, .pixels = pixels });
    }

    pub fn addImage(self: *PageContext, image: DecodedImage) error{OutOfMemory}!DecodedImage {
        var own = image;
        own.id = @intCast(self.images.items.len + 1);
        try self.images.append(self.allocator, own);
        return own;
    }

    pub fn findImage(self: *const PageContext, image_id: u32) ?*const DecodedImage {
        // `addImage` counts from one.
        return if (image_id == 0 or image_id > self.images.items.len) null else &self.images.items[image_id - 1];
    }

    pub fn nodeExtra(self: *const PageContext, node_id: layout_mod.NodeId) ?*const NodePaintExtra {
        if (node_id >= self.node_extras.items.len) return null;
        return &self.node_extras.items[node_id];
    }

    pub fn getGradient(self: *const PageContext, index: u32) ?*const gradient.BackgroundGradient {
        if (index >= self.gradients.items.len) return null;
        return &self.gradients.items[index];
    }

    pub fn getBackgrounds(self: *const PageContext, slice: BackgroundSlice) []const BackgroundLayer {
        const end = @as(usize, slice.start) + slice.len;
        return if (end > self.backgrounds.items.len) &.{} else self.backgrounds.items[slice.start..end];
    }

    pub fn getShadows(self: *const PageContext, slice: box_shadow.ShadowSlice) []const box_shadow.BoxShadow {
        if (slice.len == 0) return &.{};
        const start: usize = slice.start;
        const end = start + slice.len;
        if (start > self.shadows.items.len or end > self.shadows.items.len) return &.{};
        return self.shadows.items[start..end];
    }

    pub fn getTextShadows(self: *const PageContext, slice: text_paint_style.TextShadowSlice) []const text_paint_style.TextShadow {
        if (slice.len == 0) return &.{};
        const start: usize = slice.start;
        const end = start + slice.len;
        if (start > self.text_shadows.items.len or end > self.text_shadows.items.len) return &.{};
        return self.text_shadows.items[start..end];
    }

    pub fn rebuildRenderList(self: *PageContext) layout_mod.LayoutError!void {
        try stacking.buildRenderDisplayList(&self.tree, self.node_extras.items, &self.render_list);
        try text_field.paint(self);
        try notice_mod.paint(self);
    }

    /// What a box belongs to. Where the page has no box, the viewport stands for the root element.
    pub fn domNodeOf(self: *const PageContext, box: layout_mod.NodeId) html_mod.tree.NodeId {
        if (box == self.tree.root) return self.doc.html_id;
        return if (box < self.layout_to_dom.items.len) self.layout_to_dom.items[box] else html_mod.tree.none;
    }

    /// The node of the document that `id` is in when the page is shown.
    pub fn parentOf(self: *const PageContext, id: html_mod.tree.NodeId) html_mod.tree.NodeId {
        return self.flat.parentOf(&self.doc, id);
    }

    /// The own box of an element. It has none if it is not shown or `display: contents`.
    pub fn ownBox(self: *const PageContext, id: html_mod.tree.NodeId) ?layout_mod.NodeId {
        if (id >= self.own_boxes.len or self.own_boxes[id] == layout_mod.invalid_node) return null;
        return self.own_boxes[id];
    }

    /// The box of the first element with a box and this `id`. Those in shadow trees do not count.
    pub fn findLayoutNodeById(self: *const PageContext, elem_id: []const u8) ?layout_mod.NodeId {
        return self.findLayoutNodeIn(self.doc.root, elem_id);
    }

    /// `findLayoutNodeById` for the tree under `root`, which may be a shadow root.
    pub fn findLayoutNodeIn(self: *const PageContext, root: html_mod.tree.NodeId, elem_id: []const u8) ?layout_mod.NodeId {
        for (self.layout_to_dom.items, 0..) |dom_id, li| {
            if (dom_id == html_mod.tree.none or self.ownBox(dom_id) != @as(layout_mod.NodeId, @intCast(li))) continue;
            const val = self.doc.getAttr(dom_id, "id") orelse continue;
            if (std.mem.eql(u8, val, elem_id) and flat_tree.rootOf(&self.doc, dom_id) == root) return @intCast(li);
        }
        return null;
    }
};

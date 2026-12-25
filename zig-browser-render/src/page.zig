const std = @import("std");
const html_mod = @import("html");
const layout_mod = @import("layout");
const css_mod = @import("css");
const font_mod = @import("font");
const text_measurer = @import("text_measurer.zig");
const corner_radii_mod = @import("corner_radii.zig");
const box_shadow = @import("box_shadow.zig");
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
const notice_mod = @import("notice.zig");

pub const max_viewport_dim: u32 = 4096;
pub const max_viewport_pixels: u64 = 4096 * 4096;
pub const max_images: usize = 256;
pub const max_svg_xml_bytes: usize = 512 * 1024;

pub const RenderError = error{
    InvalidViewport,
    TooManyImages,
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
    pixels: []u8,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = undefined;
    }
};

pub const RenderOptions = struct {
    viewport_width: u32 = 800,
    viewport_height: u32 = 600,
    /// `ua_stylesheet` when the caller keeps it parsed. Otherwise every page parses it.
    user_agent_sheet: ?*const css_mod.StyleSheet = null,
    external_stylesheets: []const []const u8 = &.{},
    resources: []const ResourceEntry = &.{},
    /// Must outlive the page. Without it, text has simple built-in letters.
    fonts: ?*font_mod.Library = null,
    background: layout_mod.Color = layout_mod.Color.white,
    color_scheme: css_mod.ColorScheme = .light,
    max_images: usize = max_images,
    /// The element that `:focus` matches, named by an attribute only it has.
    focused: ?css_mod.Attribute = null,
};

pub const max_gradients: usize = 512;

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
    text_decoration: text_paint_style.TextDecoration = .{},
    text_shadows: text_paint_style.TextShadowSlice = .{},
    text_overflow: text_paint_style.TextOverflow = .clip,
    color_scheme: css_mod.ColorScheme = .light,

    /// The radii of the inner side of the border, around the padding box `padding`.
    pub fn paddingRadii(self: *const NodePaintExtra, padding: layout_mod.Rect) corner_radii_mod.ResolvedCornerRadii {
        const b = self.border_widths;
        const outer = self.corner_radii.resolve(padding.w + b.left + b.right, padding.h + b.top + b.bottom);
        return outer.insetEdges(b.top, b.right, b.bottom, b.left, padding.w, padding.h);
    }
};

pub const PageContext = struct {
    allocator: std.mem.Allocator,
    doc: html_mod.Document,
    tree: layout_mod.LayoutTree,
    display_list: layout_mod.DisplayList,
    render_list: stacking.RenderDisplayList,
    images: std.ArrayList(DecodedImage) = .empty,
    layout_to_dom: std.ArrayList(html_mod.tree.NodeId) = .empty,
    node_extras: std.ArrayList(NodePaintExtra) = .empty,
    gradients: std.ArrayList(gradient.BackgroundGradient) = .empty,
    shadows: std.ArrayList(box_shadow.BoxShadow) = .empty,
    text_shadows: std.ArrayList(text_paint_style.TextShadow) = .empty,
    track_slices: std.ArrayList([]layout_mod.TrackSize) = .empty,
    text_arena: std.heap.ArenaAllocator,
    /// The first box of each element that the caller numbered. The caller fills this in.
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
        for (self.track_slices.items) |sl| self.allocator.free(sl);
        self.track_slices.deinit(self.allocator);
        self.boxes.deinit(self.allocator);
        self.text_shadows.deinit(self.allocator);
        self.shadows.deinit(self.allocator);
        self.gradients.deinit(self.allocator);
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

    pub fn findImage(self: *const PageContext, image_id: u32) ?*const DecodedImage {
        for (self.images.items) |*img| {
            if (img.id == image_id) return img;
        }
        return null;
    }

    pub fn nodeExtra(self: *const PageContext, node_id: layout_mod.NodeId) ?*const NodePaintExtra {
        if (node_id >= self.node_extras.items.len) return null;
        return &self.node_extras.items[node_id];
    }

    pub fn getGradient(self: *const PageContext, index: u32) ?*const gradient.BackgroundGradient {
        if (index >= self.gradients.items.len) return null;
        return &self.gradients.items[index];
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

    /// Finds the first layout node whose originating HTML element has the given `id` attribute.
    pub fn findLayoutNodeById(self: *const PageContext, elem_id: []const u8) ?layout_mod.NodeId {
        for (self.layout_to_dom.items, 0..) |dom_id, li| {
            if (dom_id == html_mod.tree.none) continue;
            if (self.doc.getAttr(dom_id, "id")) |val| {
                if (std.mem.eql(u8, val, elem_id)) return @intCast(li);
            }
        }
        return null;
    }
};

//! Painting: from HTML and CSS to pixels.
//!
//! - pipeline: `buildPage`: styles, box tree, layout and render list; page*: its options and data
//! - ua_stylesheet: browser defaults; style_map, style/: computed style to layout style and paint data
//! - box_tree, text_field, field_buttons, notice: boxes of nodes and form controls
//! - stacking, diff, hit, client_rects: paint order, dirty rectangles, hit tests, boxes for scripts
//! - raster: the command loop; framebuffer, layers, clip_state, box_sdf: pixels, groups and clips
//! - paint_*: one kind of paint each; pixel_ops, aa_fill, *_mask, gradient_shader: what they share
//! - text_measurer, glyph_paint, bitmap_font: text; png_encode: PNG output
//! - the other files: one value type and its parser each

const std = @import("std");
const font_mod = @import("font");
const pipeline_mod = @import("pipeline.zig");
const diff_mod = @import("diff.zig");
const gradient_stops = @import("gradient_stops.zig");
const linear_gradient = @import("linear_gradient.zig");
const box_shadow = @import("box_shadow.zig");
const text_paint_style = @import("text_paint_style.zig");
const background_image = @import("background_image.zig");
const filters = @import("filters.zig");
const page_mod = @import("page.zig");
const corner_radii = @import("corner_radii.zig");
const transform = @import("transform.zig");
const stacking = @import("stacking.zig");
const framebuffer = @import("framebuffer.zig");
const raster = @import("raster.zig");
const hit = @import("hit.zig");
pub const client_rects = @import("client_rects.zig");
const png_encode = @import("png_encode.zig");
const text_field = @import("text_field.zig");

pub const gradient = struct {
    pub const max_stops = gradient_stops.max_stops;
    pub const ResolvedStop = gradient_stops.ResolvedStop;
    pub const parseLinearGradient = linear_gradient.parseLinearGradient;
};

pub const effects = struct {
    pub const max_shadows_per_node = box_shadow.max_shadows_per_node;
    pub const max_shadow_blur_px = box_shadow.max_shadow_blur_px;
    pub const parseBoxShadow = box_shadow.parseBoxShadow;
};

pub const compositing = struct {
    pub const TextShadow = text_paint_style.TextShadow;
    pub const parseBackgroundSize = background_image.parseBackgroundSize;
    pub const parseFilterWithScheme = filters.parseFilterWithScheme;
    pub const parseTextDecorationWithScheme = text_paint_style.parseTextDecorationWithScheme;
    pub const parseTextShadowWithScheme = text_paint_style.parseTextShadowWithScheme;
};

pub const pipeline = struct {
    pub const max_viewport_dim = page_mod.max_viewport_dim;
};

pub const diff = struct {
    pub const max_dirty_rects = diff_mod.max_dirty_rects;
};

pub const CornerRadiiSpec = corner_radii.CornerRadiiSpec;
pub const ResolvedCornerRadii = corner_radii.ResolvedCornerRadii;

/// Where painting puts things in a box, for those that paint by other means.
pub const placing = struct {
    pub const objectFit = @import("image_fit.zig").placeObjectFit;
    pub const backgroundTile = @import("paint_image.zig").resolveBackgroundTileSize;
    pub const ellipsis = @import("paint_text.zig").planEllipsis;
    pub const Stretches = @import("text_measurer.zig").Stretches;
    pub const Side = @import("border_shade.zig").Side;
    pub const borderLines = @import("border_shade.zig").linesOf;
    pub const areSidesJoined = @import("paint_border.zig").hasJoins;
    pub const borderWidths = raster.resolveBorderWidths;
    pub const cornerRadii = raster.resolveCmdRadii;
};

pub const BoxShadow = box_shadow.BoxShadow;

pub const Affine2D = transform.Affine2D;
pub const matrixOf = transform.matrixOf;

pub const RenderCommand = stacking.RenderCommand;

pub const FontLibrary = font_mod.Library;
pub const fontUnits = @import("font_units.zig").of;
pub const InstalledFonts = font_mod.InstalledFonts;

pub const ResourceEntry = page_mod.ResourceEntry;
pub const Picture = page_mod.Picture;
pub const Pictures = page_mod.Pictures;
pub const StylePictures = page_mod.StylePictures;
pub const styleUrlText = @import("background_image.zig").textOf;
pub const ShadowSheets = page_mod.ShadowSheets;
pub const Pixels = page_mod.Pixels;
pub const Loader = page_mod.Loader;
pub const isSvg = @import("page_images.zig").isSvg;
pub const svgSize = @import("page_images.zig").svgSize;
pub const RenderOptions = page_mod.RenderOptions;
pub const PageContext = page_mod.PageContext;
pub const NodePaintExtra = page_mod.NodePaintExtra;
pub const DecodedImage = page_mod.DecodedImage;
pub const buildPage = pipeline_mod.buildPage;
pub const buildPageFrom = pipeline_mod.buildPageFrom;
pub const text_direction = @import("text_direction.zig");
pub const ua_stylesheet = @import("ua_stylesheet.zig").ua_stylesheet;

pub const Framebuffer = framebuffer.Framebuffer;
pub const rasterize = raster.rasterize;
pub const snapToPixels = @import("paint_fill.zig").snapToPixels;

pub const hitTestPage = hit.hitTestPage;
pub const boxesAt = hit.boxesAt;
pub const scrollPage = hit.scrollPage;

pub const FieldButton = @import("field_buttons.zig").Button;
pub const FieldEdit = text_field.Edit;
pub const FieldPosition = text_field.Position;
pub const FieldView = text_field.View;
pub const Notice = @import("notice.zig").Notice;

pub const DirtyRect = diff_mod.DirtyRect;
pub const DirtyRegion = diff_mod.DirtyRegion;
pub const diffDisplayLists = diff_mod.diffDisplayLists;
pub const rasterizeDirty = diff_mod.rasterizeDirty;

const PngEncodeError = png_encode.EncodeError;
pub const picture = @import("picture.zig");
pub const encodePng = png_encode.encodeRgba;

pub const RenderedPage = struct {
    page: PageContext,
    framebuffer: Framebuffer,

    pub fn deinit(self: *RenderedPage) void {
        self.framebuffer.deinit();
        self.page.deinit();
        self.* = undefined;
    }

    pub fn toPng(self: *const RenderedPage, allocator: std.mem.Allocator) PngEncodeError![]u8 {
        return png_encode.encodeRgba(allocator, self.framebuffer.width, self.framebuffer.height, self.framebuffer.pixels);
    }
};

/// End-to-end helper: parses HTML + CSS, resolves images/SVGs/fonts, computes
/// layout + stacking-ordered RenderDisplayList, and rasterizes into an RGBA8888 `Framebuffer`.
pub fn renderPage(
    allocator: std.mem.Allocator,
    html: []const u8,
    options: RenderOptions,
) !RenderedPage {
    var page = try pipeline_mod.buildPage(allocator, html, options);
    errdefer page.deinit();

    var fb = try framebuffer.Framebuffer.init(allocator, options.viewport_width, options.viewport_height);
    errdefer fb.deinit();

    try raster.rasterize(&page, &fb, options.background);
    return .{
        .page = page,
        .framebuffer = fb,
    };
}

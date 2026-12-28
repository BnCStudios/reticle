//! Painting: from HTML and CSS to pixels.
//!
//! Module map
//! - pipeline: `buildPage`: styles, box tree, layout and render list. ua_stylesheet: browser defaults.
//! - viewport: the background and overflow that the root element or the body hand to the viewport.
//! - page: `PageContext`, options and per-node paint data. page_images: images and inline SVG.
//!   page_frames: what is in frames.
//! - box_tree: layout nodes from DOM nodes and form controls.
//! - text_field: lines, positions, selection and caret of text fields. field_buttons: the buttons
//!   in number and search fields. notice: the bubble that says what is wrong with a control.
//!   browser_picture: the pictures that belong to these.
//! - style_map: computed style to layout style and paint data; style/: one file per property family.
//! - stacking: stacking contexts and the render list. diff: dirty rectangles. hit: hit tests.
//!   client_rects: where scripts find boxes.
//! - raster: the command loop with its clip, transform and layer stacks.
//! - framebuffer, layers, clip_state, box_sdf: pixels, group compositing, clips and rounded boxes.
//! - pixel_ops: colour arithmetic. aa_fill: coverage of rounded boxes. shape_mask: stored
//!   coverage for clips, borders and shadows. box_ring, hairline: rounded borders. blur_mask,
//!   shadow_mask: blurred coverage. folded_mask: a mask with one line for its middle.
//!   gradient_shader: gradient colours with dither.
//! - paint_fill, paint_gradient, paint_image, paint_border, paint_shadow, paint_text: one kind of paint each.
//! - text_measurer: text widths for layout and painting. glyph_paint: glyph masks to pixels.
//! - bitmap_font: glyphs for pages without a font. png_encode: PNG output.
//! - Value types and their parsers: corner_radii, border_style, box_shadow, background_image,
//!   image_fit, text_paint_style, transform, blend_mode, filters; gradient with linear_gradient,
//!   radial_gradient and gradient_stops. value_tokens: splitting values.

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
    pub const max_shadow_offset_px = box_shadow.max_shadow_offset_px;
    pub const max_shadow_spread_px = box_shadow.max_shadow_spread_px;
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

pub const BoxShadow = box_shadow.BoxShadow;

pub const Affine2D = transform.Affine2D;

pub const RenderCommand = stacking.RenderCommand;

pub const FontLibrary = font_mod.Library;
pub const InstalledFonts = font_mod.InstalledFonts;

pub const ResourceEntry = page_mod.ResourceEntry;
pub const Picture = page_mod.Picture;
pub const Pictures = page_mod.Pictures;
pub const Pixels = page_mod.Pixels;
pub const Loader = page_mod.Loader;
pub const isSvg = @import("page_images.zig").isSvg;
pub const svgSize = @import("page_images.zig").svgSize;
pub const RenderOptions = page_mod.RenderOptions;
pub const PageContext = page_mod.PageContext;
pub const buildPage = pipeline_mod.buildPage;
pub const buildPageFrom = pipeline_mod.buildPageFrom;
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

const std = @import("std");

pub const gradient = @import("gradient.zig");
pub const effects = @import("effects.zig");
pub const transform = @import("transform.zig");
pub const compositing = @import("compositing.zig");
pub const stacking = @import("stacking.zig");
pub const pipeline = @import("pipeline.zig");
pub const raster = @import("raster.zig");
pub const hit = @import("hit.zig");
pub const diff = @import("diff.zig");
pub const png_encode = @import("png_encode.zig");

pub const CornerRadiiSpec = gradient.CornerRadiiSpec;
pub const ResolvedCornerRadii = gradient.ResolvedCornerRadii;
pub const LinearGradient = gradient.LinearGradient;
pub const RadialGradient = gradient.RadialGradient;
pub const BackgroundGradient = gradient.BackgroundGradient;

pub const BoxShadow = effects.BoxShadow;
pub const ShadowSlice = effects.ShadowSlice;
pub const BorderLineStyle = effects.BorderLineStyle;
pub const BorderEdgeStyles = effects.BorderEdgeStyles;
pub const BorderWidths = effects.BorderWidths;
pub const BorderColors = effects.BorderColors;
pub const OutlineSpec = effects.OutlineSpec;

pub const Affine2D = transform.Affine2D;
pub const TransformOrigin = transform.TransformOrigin;
pub const TransformOp = transform.TransformOp;
pub const TransformList = transform.TransformList;

pub const MixBlendMode = compositing.MixBlendMode;
pub const DropShadowFilter = compositing.DropShadowFilter;
pub const FilterOp = compositing.FilterOp;
pub const FilterList = compositing.FilterList;
pub const ImageRendering = compositing.ImageRendering;
pub const ObjectFit = compositing.ObjectFit;
pub const Position2D = compositing.Position2D;
pub const BackgroundRepeat = compositing.BackgroundRepeat;
pub const BackgroundSize = compositing.BackgroundSize;
pub const BackgroundImageSpec = compositing.BackgroundImageSpec;
pub const TextDecoration = compositing.TextDecoration;
pub const TextShadow = compositing.TextShadow;
pub const TextShadowSlice = compositing.TextShadowSlice;
pub const TextOverflow = compositing.TextOverflow;

pub const RenderCommandKind = stacking.RenderCommandKind;
pub const RenderCommand = stacking.RenderCommand;
pub const RenderDisplayList = stacking.RenderDisplayList;
pub const createsStackingContext = stacking.createsStackingContext;
pub const buildRenderDisplayList = stacking.buildRenderDisplayList;

pub const NodePaintExtra = pipeline.NodePaintExtra;
pub const ResourceEntry = pipeline.ResourceEntry;
pub const DecodedImage = pipeline.DecodedImage;
pub const RenderOptions = pipeline.RenderOptions;
pub const PageContext = pipeline.PageContext;
pub const RenderError = pipeline.RenderError;
pub const buildPage = pipeline.buildPage;

pub const Framebuffer = raster.Framebuffer;
pub const RasterError = raster.RasterError;
pub const IntClip = raster.IntClip;
pub const rasterize = raster.rasterize;
pub const rasterizeClipped = raster.rasterizeClipped;

pub const HitTarget = hit.HitTarget;
pub const hitTestPage = hit.hitTestPage;
pub const scrollPage = hit.scrollPage;

pub const DirtyRect = diff.DirtyRect;
pub const DirtyRegion = diff.DirtyRegion;
pub const DisplayListDiff = diff.DisplayListDiff;
pub const diffDisplayLists = diff.diffDisplayLists;
pub const rasterizeDirty = diff.rasterizeDirty;

pub const PngEncodeError = png_encode.EncodeError;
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
    var page = try pipeline.buildPage(allocator, html, options);
    errdefer page.deinit();

    var fb = try raster.Framebuffer.init(allocator, options.viewport_width, options.viewport_height);
    errdefer fb.deinit();

    try raster.rasterize(&page, &fb, options.background);
    return .{
        .page = page,
        .framebuffer = fb,
    };
}

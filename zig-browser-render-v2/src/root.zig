const std = @import("std");

pub const gradient = @import("gradient.zig");
pub const effects = @import("effects.zig");
pub const pipeline = @import("pipeline.zig");
pub const raster = @import("raster.zig");
pub const hit = @import("hit.zig");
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

pub const NodePaintExtra = pipeline.NodePaintExtra;
pub const ResourceEntry = pipeline.ResourceEntry;
pub const DecodedImage = pipeline.DecodedImage;
pub const RenderOptions = pipeline.RenderOptions;
pub const PageContext = pipeline.PageContext;
pub const RenderError = pipeline.RenderError;
pub const buildPage = pipeline.buildPage;

pub const Framebuffer = raster.Framebuffer;
pub const RasterError = raster.RasterError;
pub const rasterize = raster.rasterize;

pub const HitTarget = hit.HitTarget;
pub const hitTestPage = hit.hitTestPage;
pub const scrollPage = hit.scrollPage;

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
/// layout + DisplayList, and rasterizes into an RGBA8888 `Framebuffer`.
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

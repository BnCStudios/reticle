//! Fonts.
//!
//! Module map
//! - ttf: TrueType tables and outlines. raster: outlines to coverage bitmaps.
//! - cache: the glyph cache, text width and glyph blending.

pub const ttf = @import("ttf.zig");
pub const raster = @import("raster.zig");
pub const cache = @import("cache.zig");

pub const Font = ttf.Font;
pub const Bitmap = raster.Bitmap;
pub const GlyphCache = cache.GlyphCache;
pub const measureText = cache.measureText;

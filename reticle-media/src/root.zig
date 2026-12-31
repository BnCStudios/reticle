//! Images.
//!
//! Module map
//! - surface: the decoded image and its limits. probe: formats and header sizes.
//! - png, jpeg, gif, webp: the decoders. image: content and `data:` URIs.

const surface = @import("surface.zig");
const probe = @import("probe.zig");
const jpeg = @import("jpeg.zig");
const gif = @import("gif.zig");
const webp = @import("webp.zig");
const image = @import("image.zig");

pub const png = @import("png.zig");

pub const AlphaMode = surface.AlphaMode;
pub const Limits = surface.Limits;

pub const Format = probe.Format;
pub const probeHeader = probe.probeHeader;

pub const decodePng = png.decode;
pub const decodePngInto = png.decodeInto;

pub const decodeJpeg = jpeg.decode;
pub const decodeJpegInto = jpeg.decodeInto;
pub const JpegScale = jpeg.Scale;
pub const canScaleJpeg = jpeg.canScale;
pub const decodeJpegScaled = jpeg.decodeScaled;
pub const decodeJpegScaledInto = jpeg.decodeScaledInto;

pub const decodeGif = gif.decode;
pub const decodeWebp = webp.decode;

pub const decodeImage = image.decodeImage;
pub const decodeDataUri = image.decodeDataUri;

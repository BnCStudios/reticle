pub const surface = @import("surface.zig");
pub const probe = @import("probe.zig");
pub const png = @import("png.zig");
pub const jpeg = @import("jpeg.zig");
pub const image = @import("image.zig");

pub const AlphaMode = surface.AlphaMode;
pub const Limits = surface.Limits;
pub const RgbaSurface = surface.RgbaSurface;

pub const Format = probe.Format;
pub const ImageHeader = probe.ImageHeader;
pub const ProbeError = probe.ProbeError;
pub const probeHeader = probe.probeHeader;

pub const DecodeError = png.DecodeError;
pub const decodePng = png.decode;
pub const decodePngInto = png.decodeInto;

pub const JpegError = jpeg.JpegError;
pub const decodeJpeg = jpeg.decode;
pub const decodeJpegInto = jpeg.decodeInto;

pub const ImageDecodeError = image.ImageDecodeError;
pub const decodeImage = image.decodeImage;
pub const decodeImageWithAlpha = image.decodeImageWithAlpha;
pub const decodeDataUri = image.decodeDataUri;
pub const decodeDataUriWithAlpha = image.decodeDataUriWithAlpha;

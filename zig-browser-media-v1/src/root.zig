pub const surface = @import("surface.zig");
pub const probe = @import("probe.zig");
pub const png = @import("png.zig");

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

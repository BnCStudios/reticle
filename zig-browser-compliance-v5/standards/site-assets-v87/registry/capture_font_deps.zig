// Keep the existing font primitives in their original shared Zig module.
pub const metrics = @import("sfnt_metrics.zig");
pub const outlines = @import("sfnt_outline.zig");
pub const weight_match = @import("font_weight_match.zig");

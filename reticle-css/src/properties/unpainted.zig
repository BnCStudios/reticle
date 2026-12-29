//! What shorthands of the engine also set, but nothing reads yet. `@supports` says no to them.

const Property = @import("grammar.zig").Property;

const images = [_][]const u8{ "border-image-source", "border-image-slice", "border-image-width", "border-image-outset", "border-image-repeat" };

pub const properties = [_]Property{
    .{ .name = "direction", .kind = .keyword, .inherited = true, .initial = "ltr" },
    .{ .name = "writing-mode", .kind = .keyword, .inherited = true, .initial = "horizontal-tb" },
    .{ .name = "text-orientation", .kind = .keyword, .inherited = true, .initial = "mixed" },
    .{ .name = "border-image", .longhands = &images },
    .{ .name = "border-image-source", .kind = .image, .initial = "none" },
    .{ .name = "border-image-slice", .initial = "100%" },
    .{ .name = "border-image-width", .initial = "1" },
    .{ .name = "border-image-outset", .initial = "0" },
    .{ .name = "border-image-repeat", .kind = .keyword, .initial = "stretch" },
    .{ .name = "font-stretch", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "font-size-adjust", .kind = .keyword, .inherited = true, .initial = "none" },
    .{ .name = "font-kerning", .kind = .keyword, .inherited = true, .initial = "auto" },
    .{ .name = "font-optical-sizing", .kind = .keyword, .inherited = true, .initial = "auto" },
    .{ .name = "font-language-override", .inherited = true, .initial = "normal" },
    .{ .name = "font-feature-settings", .inherited = true, .initial = "normal" },
    .{ .name = "font-variation-settings", .inherited = true, .initial = "normal" },
    .{ .name = "font-variant-caps", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "font-variant-ligatures", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "font-variant-numeric", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "font-variant-east-asian", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "font-variant-alternates", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "font-variant-position", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "font-variant-emoji", .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "transition-behavior", .kind = .keyword, .initial = "normal" },
};

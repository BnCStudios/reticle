//! Core CSS system colors for the pinned Chromium 158 headless reference
//! (standard light/dark modes, no forced colors or platform accent override).
const std = @import("std");
const Scheme = @import("color_scheme.zig").Scheme;

pub const SystemColor = enum {
    canvas,
    canvas_text,
    button_face,
    button_text,
    field,
    field_text,
    button_border,
    gray_text,

    pub fn lookup(raw: []const u8) ?SystemColor {
        for (names) |entry| {
            if (std.ascii.eqlIgnoreCase(raw, entry[0])) return entry[1];
        }
        return null;
    }

    pub fn rgb(color: SystemColor, scheme: Scheme) [3]u8 {
        const channel: u8 = switch (scheme) {
            .light => switch (color) {
                .canvas, .field => 255,
                .canvas_text, .button_text, .field_text, .button_border => 0,
                .gray_text => 128,
                .button_face => 239,
            },
            .dark => switch (color) {
                .canvas => 18,
                .field => 59,
                .canvas_text, .button_text, .field_text, .button_border => 255,
                .gray_text => 128,
                .button_face => 107,
            },
        };
        return @splat(channel);
    }
};

// The alias side follows CSS Color 4 Appendix A. This palette was measured
// with the pinned standard light/dark Chromium reference, not OS settings.
const names = [_]struct { []const u8, SystemColor }{
    .{ "Canvas", .canvas },
    .{ "CanvasText", .canvas_text },
    .{ "ButtonFace", .button_face },
    .{ "ButtonText", .button_text },
    .{ "Field", .field },
    .{ "FieldText", .field_text },
    .{ "ButtonBorder", .button_border },
    .{ "GrayText", .gray_text },
    .{ "ActiveBorder", .button_border },
    .{ "ActiveCaption", .canvas },
    .{ "AppWorkspace", .canvas },
    .{ "Background", .canvas },
    .{ "ButtonHighlight", .button_face },
    .{ "ButtonShadow", .button_face },
    .{ "CaptionText", .canvas_text },
    .{ "InactiveBorder", .button_border },
    .{ "InactiveCaption", .canvas },
    .{ "InactiveCaptionText", .gray_text },
    .{ "InfoBackground", .canvas },
    .{ "InfoText", .canvas_text },
    .{ "Menu", .canvas },
    .{ "MenuText", .canvas_text },
    .{ "Scrollbar", .canvas },
    .{ "ThreeDDarkShadow", .button_border },
    .{ "ThreeDFace", .button_face },
    .{ "ThreeDHighlight", .button_border },
    .{ "ThreeDLightShadow", .button_border },
    .{ "ThreeDShadow", .button_border },
    .{ "Window", .canvas },
    .{ "WindowFrame", .button_border },
    .{ "WindowText", .canvas_text },
};

test "deprecated colors share the canonical system token rather than freezing a palette" {
    try std.testing.expectEqual(SystemColor.canvas, SystemColor.lookup("acTiVeCaPTioN").?);
    try std.testing.expectEqual(SystemColor.button_border, SystemColor.lookup("ThreeDShadow").?);
    try std.testing.expectEqual(SystemColor.gray_text, SystemColor.lookup("inactivecaptiontext").?);
    try std.testing.expectEqual(SystemColor.button_face, SystemColor.lookup("ButtonShadow").?);
    try std.testing.expectEqual(SystemColor.canvas_text, SystemColor.lookup("WindowText").?);
    try std.testing.expectEqual(@as([3]u8, @splat(0)), SystemColor.button_border.rgb(.light));
    try std.testing.expectEqual(@as([3]u8, @splat(255)), SystemColor.button_border.rgb(.dark));
    try std.testing.expectEqual(@as([3]u8, @splat(128)), SystemColor.gray_text.rgb(.dark));
    try std.testing.expectEqual(null, SystemColor.lookup("AccentColor"));
}

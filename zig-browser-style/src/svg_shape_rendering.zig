//! SVG geometry painting policy, distinct from image-rendering or clip
//! geometry. A backed paint path, not a declaration, chooses coverage.
const std = @import("std");
pub const Mode = enum {
    auto,
    optimize_speed,
    crisp_edges,
    geometric_precision,

    pub fn parse(raw: []const u8) error{UnsupportedShapeRendering}!Mode {
        const value = std.mem.trim(u8, raw, " \t\r\n\x0c");
        inline for (std.enums.values(Mode)) |mode| if (std.ascii.eqlIgnoreCase(value, mode.svgValue())) return mode;
        return error.UnsupportedShapeRendering;
    }
    pub fn svgValue(mode: Mode) []const u8 {
        return switch (mode) {
            .auto => "auto",
            .optimize_speed => "optimizeSpeed",
            .crisp_edges => "crispEdges",
            .geometric_precision => "geometricPrecision",
        };
    }
    pub fn antialiased(mode: Mode) bool {
        return switch (mode) {
            .auto, .geometric_precision => true,
            .optimize_speed, .crisp_edges => false,
        };
    }
};
test "modes keep independent authored identity while the bounded coverage chooser resolves AA" {
    try std.testing.expectEqual(Mode.crisp_edges, try Mode.parse("  CRISPEDGES "));
    try std.testing.expectEqualStrings("geometricPrecision", (try Mode.parse("geometricprecision")).svgValue());
    try std.testing.expect(Mode.geometric_precision.antialiased());
    try std.testing.expect(!Mode.optimize_speed.antialiased());
    for ([_][]const u8{ "var(--mode)", "crisp edges", "optimizeQuality", "inherit", "geometricPrecision crispEdges" }) |raw|
        try std.testing.expectError(error.UnsupportedShapeRendering, Mode.parse(raw));
}

//! Root of the `freestanding` step. Zig analyses only what is referenced, so
//! compiling `root.zig` alone would check nothing: this references every public
//! declaration, including those of nested types.

const std = @import("std");
const layout = @import("root.zig");

fn reference(comptime Container: type) void {
    @setEvalBranchQuota(10_000);
    inline for (comptime std.meta.declarations(Container)) |name| {
        const value = &@field(Container, name);
        if (@TypeOf(value.*) == type) switch (@typeInfo(value.*)) {
            // One instance exists per type, so cycles between types end here.
            .@"struct", .@"union", .@"enum", .@"opaque" => reference(value.*),
            else => {},
        };
    }
}

/// Generic functions are analysed only when instantiated.
fn instantiate(font: *const u8) layout.TextMeasurer {
    const Font = struct {
        fn measure(_: u8, _: []const u8, _: u16) layout.TextMetrics {
            return .{ .width = 0, .ascent = 0, .descent = 0, .line_height = 0 };
        }
    };
    return layout.fontV1Measurer(u8, Font.measure, font);
}

export fn zig_browser_layout_v2_freestanding() void {
    reference(layout);
    _ = &instantiate;
}

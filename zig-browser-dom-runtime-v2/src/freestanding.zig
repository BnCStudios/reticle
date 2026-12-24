//! Root of the `freestanding` step. Zig analyses only what is referenced, so
//! compiling `root.zig` alone would check nothing: this references every public
//! declaration, including those of nested types.

const std = @import("std");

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

export fn zig_browser_dom_runtime_v2_freestanding() void {
    reference(@import("root.zig"));
    reference(@import("node.zig"));
    reference(@import("class_list.zig"));
    reference(@import("observer.zig"));
    reference(@import("dataset.zig"));
    reference(@import("range.zig"));
    reference(@import("traversal.zig"));
}

//! Root of the `freestanding` step. It covers the painter and the form pilot's
//! host-neutral parts. The transport, sessions, windows and CLI need an
//! operating system. Zig analyses only what is referenced, so this references
//! every public declaration, including those of nested types.
const std = @import("std");

/// The painter needs two services from its host: a writer for its diagnostics
/// and a page allocator for one font measurement. Here both only fail.
pub const std_options_debug_threaded_io: ?*std.Io.Threaded = null;
pub const std_options_debug_io: std.Io = .failing;
pub const os = struct {
    pub const heap = struct {
        pub const page_allocator: std.mem.Allocator = .failing;
    };
};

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

export fn zig_browser_styled_runtime_v3_freestanding() void {
    reference(@import("painter"));
    reference(@import("owned_form_host_intent.zig"));
    reference(@import("form_submit_history.zig"));
    reference(@import("journey_http.zig"));
    reference(@import("point_border.zig"));
}

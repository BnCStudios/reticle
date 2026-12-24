const std = @import("std");
const css_v2 = @import("css_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");
const computed_style = @import("../computed_style.zig");
const engine_mod = @import("../engine.zig");

const NodeId = dom_runtime_v2.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;

pub fn setColorScheme(self: *BrowserEngine, scheme: css_v2.ColorScheme) void {
    if (self.state.options.color_scheme != scheme) {
        self.state.options.color_scheme = scheme;
        self.state.layout_dirty = true;
    }
}

pub fn colorScheme(self: *const BrowserEngine) css_v2.ColorScheme {
    return self.state.options.color_scheme;
}

pub fn computeElementStyle(
    self: *BrowserEngine,
    allocator: std.mem.Allocator,
    node_id: NodeId,
) !css_v2.ComputedStyle {
    const st = self.state;
    try st.bridge.syncWrappersToDom();
    return computed_style.computeElementStyleForDom(
        allocator,
        &st.dom,
        node_id,
        try self.styleDecisions(),
        st.options.external_stylesheets,
        .{
            .viewport_width = @floatFromInt(st.options.viewport_width),
            .viewport_height = @floatFromInt(st.options.viewport_height),
            .color_scheme = st.options.color_scheme,
        },
        .{},
    );
}

pub fn matchMedia(
    self: *const BrowserEngine,
    allocator: std.mem.Allocator,
    query: []const u8,
) !bool {
    const st = self.state;
    return computed_style.evalMatchMedia(
        allocator,
        query,
        .{
            .viewport_width = @floatFromInt(st.options.viewport_width),
            .viewport_height = @floatFromInt(st.options.viewport_height),
            .color_scheme = st.options.color_scheme,
        },
    );
}

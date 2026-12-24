const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const computed_style = @import("../computed_style.zig");
const engine_mod = @import("../engine.zig");

const NodeId = dom_runtime_mod.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;

pub fn setColorScheme(self: *BrowserEngine, scheme: css_mod.ColorScheme) void {
    if (self.state.options.color_scheme != scheme) {
        self.state.options.color_scheme = scheme;
        self.state.layout_dirty = true;
    }
}

pub fn colorScheme(self: *const BrowserEngine) css_mod.ColorScheme {
    return self.state.options.color_scheme;
}

pub fn computeElementStyle(
    self: *BrowserEngine,
    allocator: std.mem.Allocator,
    node_id: NodeId,
) !css_mod.ComputedStyle {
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

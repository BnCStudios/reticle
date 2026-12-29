const std = @import("std");
const css_mod = @import("css");
const render_mod = @import("render");
const dom_runtime_mod = @import("dom_runtime");
const computed_style = @import("../computed_style.zig");
const style_sheets = @import("../bridge/style_sheets.zig");
const engine_mod = @import("../engine.zig");
const frame_boxes = @import("frame_boxes.zig");

const Input = @import("../style_resolver.zig").Input;
const StyleResolver = @import("../style_resolver.zig").StyleResolver;
const NodeId = dom_runtime_mod.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;

pub fn setColorScheme(self: *BrowserEngine, scheme: css_mod.ColorScheme) void {
    setPreferences(self, scheme, self.state.options.reduced_motion);
}

/// For the page and its frames.
pub fn setPreferences(self: *BrowserEngine, scheme: css_mod.ColorScheme, motion: css_mod.ReducedMotion) void {
    if (self.state.options.color_scheme == scheme and self.state.options.reduced_motion == motion) return;
    for (self.state.bridge.shared.bridges.items) |bridge| {
        const st: *engine_mod.EngineState = .of(bridge);
        st.options.color_scheme = scheme;
        st.options.reduced_motion = motion;
        st.layout_dirty = true;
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
    _ = try frame_boxes.fit(self);
    var resolver: StyleResolver = .init(allocator);
    defer resolver.deinit();
    _ = try resolver.styleOf(node_id, try styleInput(self));
    return resolver.take(node_id);
}

/// What the styles of the page depend on, after what script did to style sheets has been taken over.
pub fn styleInput(self: *BrowserEngine) !Input {
    const st = self.state;
    const media: css_mod.MediaContext = .{
        .viewport_width = @floatFromInt(st.options.viewport_width),
        .viewport_height = @floatFromInt(st.options.viewport_height),
        .color_scheme = st.options.color_scheme,
        .reduced_motion = st.options.reduced_motion,
        .fonts = render_mod.fontUnits(st.options.fonts),
    };
    try style_sheets.flush(&st.bridge, media);
    return .{
        .dom = &st.dom,
        .decisions = try self.styleDecisions(),
        .external_stylesheets = st.options.external_stylesheets,
        .adopted = &st.bridge.adopted,
        .media = media,
        .vm = &st.js.inner,
    };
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
            .reduced_motion = st.options.reduced_motion,
        },
    );
}

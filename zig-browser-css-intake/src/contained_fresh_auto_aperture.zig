//! Fresh static capture eligibility for a real content-visibility:auto
//! descendant. The in-flow scrollport is laid out before this decision.
//! Nothing here certifies material for active or previously measured states.
const std = @import("std");
const guard = error.UnprovedFreshAutoAperture;
pub const Rect = struct { left: i64, top: i64, right: i64, bottom: i64 };
pub const Plan = struct {
    origin: u16,
    canvas: u16,
    scrollport: u16,
    canvas_parent: u16,
    viewport_width_px: u32,
    viewport_height_px: u32,
    panel_height64: i32,
    canvas_margin_top64: i32,
    actual_auto: bool,
    independent_block: bool,
    clips_descendant_effects: bool,
    fresh_reference_request: bool,
};
pub const Current = struct {
    panel: Rect,
    viewport_width_px: u32,
    viewport_height_px: u32,
    scroll_y: u32,
    canvas_has_previous_size: bool,
    focused_inside: bool,
    other_browser_relevance: bool,
};
pub const Used = struct {
    initial_panel_scroll_block64: i64,
    relevance_band_bottom64: i64,
};
// This excludes a generously larger band than the measured stock pinned
// reference. It is a refusal envelope for that capture, not a UA threshold
// or a general CSS constant. Clipped material is dormant only in this call.
const exclusion_ahead_viewports = 4;

pub fn certify(plan: Plan, current: Current) !Used {
    if (plan.origin == 0 or !(plan.origin < plan.scrollport and plan.scrollport < plan.canvas) or
        plan.canvas_parent != plan.scrollport or !plan.actual_auto or !plan.independent_block or
        !plan.clips_descendant_effects or !plan.fresh_reference_request or current.canvas_has_previous_size or
        current.focused_inside or current.other_browser_relevance or current.scroll_y != 0 or
        plan.viewport_width_px < 1 or plan.viewport_height_px < 1 or
        plan.viewport_width_px > 8192 or plan.viewport_height_px > 8192 or
        plan.viewport_width_px != current.viewport_width_px or plan.viewport_height_px != current.viewport_height_px or
        plan.panel_height64 < 1 or plan.canvas_margin_top64 < 0 or plan.canvas_margin_top64 > plan.panel_height64)
        return guard;
    const box = current.panel;
    const app = @as(i64, plan.viewport_height_px) * 64 * (1 + exclusion_ahead_viewports);
    if (box.top <= app or box.top < 0 or box.bottom < box.top or box.bottom - box.top != plan.panel_height64 or
        box.left < 0 or box.right <= box.left or box.right > @as(i64, plan.viewport_width_px) * 64)
        return guard;
    return .{ .initial_panel_scroll_block64 = plan.panel_height64, .relevance_band_bottom64 = app };
}

const fixture_plan: Plan = .{
    .origin = 12,
    .scrollport = 15,
    .canvas = 16,
    .canvas_parent = 15,
    .viewport_width_px = 1280,
    .viewport_height_px = 800,
    .panel_height64 = 560 * 64,
    .canvas_margin_top64 = 56 * 64,
    .actual_auto = true,
    .independent_block = true,
    .clips_descendant_effects = true,
    .fresh_reference_request = true,
};
const initial: Current = .{
    .panel = .{ .left = 650 * 64, .right = 1240 * 64, .top = 282390, .bottom = 282390 + 560 * 64 },
    .viewport_width_px = 1280,
    .viewport_height_px = 800,
    .scroll_y = 0,
    .canvas_has_previous_size = false,
    .focused_inside = false,
    .other_browser_relevance = false,
};
test "fresh, far, bounded clip defers content but retains outer scrollport block" {
    const used = try certify(fixture_plan, initial);
    try std.testing.expectEqual(@as(i64, 560 * 64), used.initial_panel_scroll_block64);
}
test "visible style, nearby viewport, prior size, focus, redraw, and leaking clip all refuse" {
    var p = fixture_plan;
    p.actual_auto = false;
    try std.testing.expectError(guard, certify(p, initial));
    p = fixture_plan;
    p.clips_descendant_effects = false;
    try std.testing.expectError(guard, certify(p, initial));
    var c = initial;
    c.panel.top = 4000 * 64;
    c.panel.bottom = c.panel.top + fixture_plan.panel_height64;
    try std.testing.expectError(guard, certify(fixture_plan, c));
    c = initial;
    c.canvas_has_previous_size = true;
    try std.testing.expectError(guard, certify(fixture_plan, c));
    c = initial;
    c.focused_inside = true;
    try std.testing.expectError(guard, certify(fixture_plan, c));
    c = initial;
    c.scroll_y = 4200;
    try std.testing.expectError(guard, certify(fixture_plan, c));
    c = initial;
    c.viewport_width_px = 1440;
    try std.testing.expectError(guard, certify(fixture_plan, c));
}

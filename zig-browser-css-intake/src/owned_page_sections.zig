const std = @import("std");
const steps_collector = @import("steps_grid_collector.zig");
const steps_measure = @import("steps_grid_measure.zig");
const steps_publish = @import("steps_grid_publish.zig");
const callout = @import("callout_card.zig");
const footer_cols = @import("footer_columns.zig");
const bottom = @import("bottom_bar.zig");
const sidebar = @import("sidebar_nav.zig");

pub const StagedSidebar = struct {
    plan_slot: usize,
    tree: sidebar.NavTree,
    layout: sidebar.Layout = .{},
};

pub const StagedSteps = struct {
    plan_slot: usize,
    collection: steps_collector.Collection,
    measured: steps_measure.LayoutResult = undefined,
    paint_plan: steps_publish.PaintPlan = .{},
    measured_ready: bool = false,
};

pub const StagedCallout = struct {
    plan_slot: usize,
    card: callout.Card,
    layout: callout.Layout = undefined,
    measured_ready: bool = false,
};

pub const StagedFooter = struct {
    plan_slot: usize,
    footer: footer_cols.DesktopFooter,
    layout: footer_cols.Layout = undefined,
    measured_ready: bool = false,
};

pub const StagedBottomBar = struct {
    plan_slot: usize,
    bar: bottom.BottomBar,
    layout: bottom.Layout = undefined,
    measured_ready: bool = false,
};

pub const OwnedSections = struct {
    sidebar_nav: ?*StagedSidebar = null,
    steps_grid: ?*StagedSteps = null,
    callout_card: ?*StagedCallout = null,
    desktop_footer: ?*StagedFooter = null,
    bottom_bar: ?*StagedBottomBar = null,

    pub fn anyStaged(self: OwnedSections) bool {
        return self.sidebar_nav != null or
            self.steps_grid != null or
            self.callout_card != null or
            self.desktop_footer != null or
            self.bottom_bar != null;
    }
};

pub fn findDesktopFooterGrid(nodes: []const steps_collector.Node, footer_node: u16) ?u16 {
    if (@as(usize, footer_node) >= nodes.len) return null;
    var last_div: ?u16 = null;
    var div_count: usize = 0;
    for (@as(usize, footer_node) + 1 .. nodes.len) |i| {
        if (nodes[i].parent == footer_node and nodes[i].kind == .element and std.ascii.eqlIgnoreCase(nodes[i].value, "div")) {
            last_div = @intCast(i);
            div_count += 1;
        }
    }
    return if (div_count == 2) last_div else null;
}

pub fn findBottomFlexRow(nodes: []const steps_collector.Node, row_node: u16) ?u16 {
    if (@as(usize, row_node) + 2 >= nodes.len) return null;
    const pad_div = @as(usize, row_node) + 1;
    const flex_div = @as(usize, row_node) + 2;
    if (nodes[pad_div].parent != row_node or nodes[pad_div].kind != .element or !std.ascii.eqlIgnoreCase(nodes[pad_div].value, "div")) return null;
    if (nodes[flex_div].parent != @as(u16, @intCast(pad_div)) or nodes[flex_div].kind != .element or !std.ascii.eqlIgnoreCase(nodes[flex_div].value, "div")) return null;
    return @intCast(flex_div);
}

test "OwnedSections tracks staged presence and finds footer/bottom children" {
    const empty: OwnedSections = .{};
    try std.testing.expect(!empty.anyStaged());

    const nodes = [_]steps_collector.Node{
        .{ .kind = .element, .parent = null, .value = "footer" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = null, .value = "div" },
        .{ .kind = .element, .parent = 3, .value = "div" },
        .{ .kind = .element, .parent = 4, .value = "div" },
    };
    try std.testing.expectEqual(@as(?u16, 2), findDesktopFooterGrid(&nodes, 0));
    try std.testing.expectEqual(@as(?u16, 5), findBottomFlexRow(&nodes, 3));
    try std.testing.expectEqual(@as(?u16, null), findDesktopFooterGrid(&nodes, 3));
}

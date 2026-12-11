const std = @import("std");
const steps_pub = @import("steps_grid_publish.zig");
const steps_col = @import("steps_grid_collector.zig");
const steps_meas = @import("steps_grid_measure.zig");
const step_grid = @import("step_triplet_grid.zig");
const step_code = @import("step_code_track.zig");
const callout = @import("callout_card.zig");
const footer = @import("footer_columns.zig");
const bottom = @import("bottom_bar.zig");

pub const max_ops: usize = steps_pub.max_boxes + 64;

pub const Error = error{
    InvalidSourceNode,
    EmptyGeometry,
    GeometryOverflow,
    InvalidRingShadow,
    MismatchedLayout,
    CapacityExceeded,
};

pub const Rgba = [4]u8;

pub const Rect64 = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const ExteriorRing = struct {
    spread_px: u8,
    color: Rgba,
};

pub const Role = enum {
    step_badge_frame,
    step_badge_label,
    step_heading,
    step_paragraph,
    step_code_shell,
    step_code_header,
    step_clipboard_button,
    step_code_port,
    step_code_line,
    callout_surface,
    callout_icon,
    callout_prose,
    callout_action,
    footer_grid,
    footer_column,
    footer_heading,
    footer_link,
    bottom_radiogroup,
    bottom_radio_option,
    bottom_copyright,
};

pub const PaintOp = struct {
    role: Role,
    source_node: u32,
    rect: Rect64,
    paint_order: i64,
    background: ?Rgba = null,
    border_color: ?Rgba = null,
    border_all_px: u8 = 0,
    border_left_px: u8 = 0,
    radius_px: u16 = 0,
    exterior_ring: ?ExteriorRing = null,
    scroll_clip: ?step_code.Rect = null,
    text_x_64: u32 = 0,
    text_width_64: u32 = 0,
    overflows_port: bool = false,
};

pub const CalloutPaintStyle = struct {
    background: ?Rgba = null,
    radius_px: u16 = 12,
    ring: ?ExteriorRing = null,
    action_bg: ?Rgba = null,
    action_radius_px: u16 = 9999,
};

pub const FooterPaintStyle = struct {
    column_border_color: ?Rgba = null,
    column_border_left_px: u8 = 0,
};

pub const BottomPaintStyle = struct {
    radiogroup_bg: ?Rgba = null,
    radiogroup_radius_px: u16 = 9999,
    active_option_index: ?u8 = null,
    active_option_bg: ?Rgba = null,
    active_option_ring: ?ExteriorRing = null,
    option_radius_px: u16 = 9999,
};

pub const PaintSink = struct {
    ops: [max_ops]PaintOp = undefined,
    count: usize = 0,
    next_order: i64 = 0,

    pub fn slice(self: *const PaintSink) []const PaintOp {
        return self.ops[0..self.count];
    }

    fn appendChecked(self: *PaintSink, op: PaintOp) Error!void {
        if (self.count >= max_ops) return error.CapacityExceeded;
        if (op.rect.w == 0 or op.rect.h == 0) return error.EmptyGeometry;
        _ = std.math.add(u32, op.rect.x, op.rect.w) catch return error.GeometryOverflow;
        _ = std.math.add(u32, op.rect.y, op.rect.h) catch return error.GeometryOverflow;
        if (op.exterior_ring) |ring| {
            if (ring.spread_px == 0 or ring.color[3] == 0) return error.InvalidRingShadow;
        }
        var next = op;
        next.paint_order = self.next_order;
        self.ops[self.count] = next;
        self.count += 1;
        self.next_order += 1;
    }
};

fn sourceId(node_index: usize, node_count: usize) Error!u32 {
    if (node_index >= node_count or node_index >= std.math.maxInt(u32)) return error.InvalidSourceNode;
    return @intCast(node_index + 1);
}

fn mapStepRole(kind: steps_pub.BoxKind) Role {
    return switch (kind) {
        .badge_frame => .step_badge_frame,
        .badge_label => .step_badge_label,
        .heading => .step_heading,
        .paragraph => .step_paragraph,
        .code_shell => .step_code_shell,
        .code_header => .step_code_header,
        .clipboard_button => .step_clipboard_button,
        .code_port => .step_code_port,
        .code_line => .step_code_line,
    };
}

pub fn emitStepsGrid(
    sink: *PaintSink,
    plan: *const steps_pub.PaintPlan,
    node_count: usize,
) Error!usize {
    if (plan.box_count == 0) return error.MismatchedLayout;
    const saved_count = sink.count;
    const saved_order = sink.next_order;
    errdefer {
        sink.count = saved_count;
        sink.next_order = saved_order;
    }
    for (plan.boxes[0..plan.box_count]) |box| {
        const sid = try sourceId(box.source_node, node_count);
        try sink.appendChecked(.{
            .role = mapStepRole(box.kind),
            .source_node = sid,
            .rect = .{ .x = box.rect.x, .y = box.rect.y, .w = box.rect.w, .h = box.rect.h },
            .paint_order = 0,
            .background = box.bg,
            .border_color = box.border_color,
            .border_all_px = box.border_all_px,
            .border_left_px = box.border_left_px,
            .radius_px = box.radius_px,
            .scroll_clip = box.scroll_clip,
            .text_x_64 = box.text_x_64,
            .text_width_64 = box.text_width_64,
            .overflows_port = box.overflows_port,
        });
    }
    return sink.count - saved_count;
}

pub fn emitCalloutCard(
    sink: *PaintSink,
    card: *const callout.Card,
    laid: *const callout.Layout,
    style: CalloutPaintStyle,
    node_count: usize,
) Error!usize {
    const saved_count = sink.count;
    const saved_order = sink.next_order;
    errdefer {
        sink.count = saved_count;
        sink.next_order = saved_order;
    }
    try sink.appendChecked(.{
        .role = .callout_surface,
        .source_node = try sourceId(card.grid_node, node_count),
        .rect = .{ .x = laid.card_rect.x, .y = laid.card_rect.y, .w = laid.card_rect.w, .h = laid.card_rect.h },
        .paint_order = 0,
        .background = style.background,
        .radius_px = style.radius_px,
        .exterior_ring = style.ring,
    });
    try sink.appendChecked(.{
        .role = .callout_icon,
        .source_node = try sourceId(card.icon_svg, node_count),
        .rect = .{ .x = laid.icon_rect.x, .y = laid.icon_rect.y, .w = laid.icon_rect.w, .h = laid.icon_rect.h },
        .paint_order = 0,
    });
    try sink.appendChecked(.{
        .role = .callout_prose,
        .source_node = try sourceId(card.prose_span, node_count),
        .rect = .{ .x = laid.prose_rect.x, .y = laid.prose_rect.y, .w = laid.prose_rect.w, .h = laid.prose_rect.h },
        .paint_order = 0,
    });
    try sink.appendChecked(.{
        .role = .callout_action,
        .source_node = try sourceId(card.action_anchor, node_count),
        .rect = .{ .x = laid.button_rect.x, .y = laid.button_rect.y, .w = laid.button_rect.w, .h = laid.button_rect.h },
        .paint_order = 0,
        .background = style.action_bg,
        .radius_px = style.action_radius_px,
    });
    return sink.count - saved_count;
}

pub fn emitDesktopFooter(
    sink: *PaintSink,
    ft: *const footer.DesktopFooter,
    laid: *const footer.Layout,
    style: FooterPaintStyle,
    node_count: usize,
) Error!usize {
    if (ft.col_count == 0 or ft.col_count != laid.col_count or ft.col_count > footer.max_columns)
        return error.MismatchedLayout;
    const saved_count = sink.count;
    const saved_order = sink.next_order;
    errdefer {
        sink.count = saved_count;
        sink.next_order = saved_order;
    }
    try sink.appendChecked(.{
        .role = .footer_grid,
        .source_node = try sourceId(ft.desktop_grid, node_count),
        .rect = .{ .x = laid.grid_rect.x, .y = laid.grid_rect.y, .w = laid.grid_rect.w, .h = laid.grid_rect.h },
        .paint_order = 0,
    });
    for (0..ft.col_count) |ci| {
        const col = ft.columns[ci];
        const cl = laid.columns[ci];
        if (col.link_count != cl.link_count or col.link_count > footer.max_links_per_col)
            return error.MismatchedLayout;
        try sink.appendChecked(.{
            .role = .footer_column,
            .source_node = try sourceId(col.box_node, node_count),
            .rect = .{ .x = cl.box.x, .y = cl.box.y, .w = cl.box.w, .h = cl.box.h },
            .paint_order = 0,
            .border_color = style.column_border_color,
            .border_left_px = style.column_border_left_px,
        });
        try sink.appendChecked(.{
            .role = .footer_heading,
            .source_node = try sourceId(col.heading_node, node_count),
            .rect = .{ .x = cl.heading.x, .y = cl.heading.y, .w = cl.heading.w, .h = cl.heading.h },
            .paint_order = 0,
        });
        for (0..col.link_count) |li| {
            const lr = cl.links[li];
            try sink.appendChecked(.{
                .role = .footer_link,
                .source_node = try sourceId(col.links[li].anchor_node, node_count),
                .rect = .{ .x = lr.x, .y = lr.y, .w = lr.w, .h = lr.h },
                .paint_order = 0,
            });
        }
    }
    return sink.count - saved_count;
}

pub fn emitBottomBar(
    sink: *PaintSink,
    bar: *const bottom.BottomBar,
    laid: *const bottom.Layout,
    style: BottomPaintStyle,
    node_count: usize,
) Error!usize {
    if (bar.option_count == 0 or bar.option_count != laid.option_count or bar.option_count > bottom.max_radio_options)
        return error.MismatchedLayout;
    const saved_count = sink.count;
    const saved_order = sink.next_order;
    errdefer {
        sink.count = saved_count;
        sink.next_order = saved_order;
    }
    try sink.appendChecked(.{
        .role = .bottom_radiogroup,
        .source_node = try sourceId(bar.radiogroup, node_count),
        .rect = .{ .x = laid.radiogroup_rect.x, .y = laid.radiogroup_rect.y, .w = laid.radiogroup_rect.w, .h = laid.radiogroup_rect.h },
        .paint_order = 0,
        .background = style.radiogroup_bg,
        .radius_px = style.radiogroup_radius_px,
    });
    for (0..bar.option_count) |oi| {
        const opt = bar.options[oi];
        const rect = laid.option_rects[oi];
        const active = if (style.active_option_index) |idx| idx == oi else false;
        try sink.appendChecked(.{
            .role = .bottom_radio_option,
            .source_node = try sourceId(opt.span_node, node_count),
            .rect = .{ .x = rect.x, .y = rect.y, .w = rect.w, .h = rect.h },
            .paint_order = 0,
            .background = if (active) style.active_option_bg else null,
            .radius_px = style.option_radius_px,
            .exterior_ring = if (active) style.active_option_ring else null,
        });
    }
    try sink.appendChecked(.{
        .role = .bottom_copyright,
        .source_node = try sourceId(bar.copyright_row, node_count),
        .rect = .{ .x = laid.copyright_rect.x, .y = laid.copyright_rect.y, .w = laid.copyright_rect.w, .h = laid.copyright_rect.h },
        .paint_order = 0,
    });
    return sink.count - saved_count;
}

fn fixedDescAdvance(_: *const anyopaque, _: usize, _: @import("step_inline_description.zig").Face, text: []const u8) ?u32 {
    return @intCast(text.len * 8 * 64);
}

fn fixedCodeAdvance(_: *const anyopaque, _: usize, text: []const u8) ?u32 {
    return @intCast(text.len * 8 * 64);
}

test "owned_section_paint_hooks emits source-bound ops for all four sections" {
    var nodes: [60]steps_col.Node = @splat(.{ .kind = .element, .parent = null, .value = "div" });
    nodes[23] = .{ .kind = .text, .parent = 22, .value = "Install " };
    nodes[25] = .{ .kind = .text, .parent = 24, .value = "tailwindcss" };
    nodes[41] = .{ .kind = .text, .parent = 40, .value = "npm install tailwindcss @tailwindcss/vite" };
    nodes[44] = .{ .kind = .text, .parent = 43, .value = "import tailwindcss from '@tailwindcss/vite'" };

    var col: steps_col.Collection = .{
        .grid_node = 10,
        .subtree_end = 50,
        .step_count = 1,
    };
    col.steps[0] = .{
        .badge_item = 11,
        .badge_text = 15,
        .desc_item = 18,
        .heading = 19,
        .paragraph = 22,
        .anchor = null,
        .run_count = 2,
        .code_item = 27,
        .code_shell = 28,
        .code_header = 30,
        .code_copy_button = 32,
        .code_pre = 37,
        .code_elem = 38,
        .line_count = 2,
    };
    col.steps[0].runs[0] = .{ .kind = .text, .element = null, .text_node = 23 };
    col.steps[0].runs[1] = .{ .kind = .code, .element = 24, .text_node = 25 };
    col.steps[0].lines[0] = .{ .span = 39, .token_count = 1 };
    col.steps[0].lines[0].tokens[0] = .{ .span = 40, .text_node = 41 };
    col.steps[0].lines[1] = .{ .span = 42, .token_count = 1 };
    col.steps[0].lines[1].tokens[0] = .{ .span = 43, .text_node = 44 };
    const specs = [_]steps_meas.StepSpec{.{
        .badge_inline_64 = 28 * 64,
        .badge_block_64 = 28 * 64,
        .desc_span = 2,
        .code_authored = .{ .span = 3 },
        .desc_context = .{ .item = 18, .heading = 19, .paragraph = 22, .anchor = 0, .width = 0, .heading_block = 24 * 64, .heading_after = 8 * 64, .line_strut = 28 * 64, .underline = false, .underline_offset = 0, .underline_thickness = 0, .authored_href = "" },
        .code_source = .{ .item = 27, .shell = 28, .header = 30, .port = 37, .code = 38, .used_inline = 0, .shell_inline_pad = 4 * 64, .shell_block_pad = 4 * 64, .measured_header_block = 36 * 64, .port_inline_pad = 20 * 64, .port_block_pad = 20 * 64, .line_strut = 20 * 64, .no_soft_wrap = true, .true_overflow_auto = true },
        .line_min_block_64 = 20 * 64,
        .last_line_min_block_64 = 20 * 64,
    }};
    const dummy: u8 = 0;
    var laid_steps: steps_meas.LayoutResult = undefined;
    try steps_meas.layoutAll(&nodes, .{
        .inline_size = 864 * 64,
        .column_gap = 24 * 64,
        .row_gap = 40 * 64,
        .mode = .adjacent,
    }, &col, &specs, .{ .ctx = &dummy, .desc_advance = fixedDescAdvance, .code_advance = fixedCodeAdvance }, &laid_steps);
    const step_styles = [_]steps_pub.StepPaintStyle{.{
        .badge_bg = .{ 255, 255, 255, 255 },
        .badge_border = .{ 200, 200, 200, 255 },
        .badge_border_px = 1,
        .heading_block_64 = 24 * 64,
        .heading_after_64 = 8 * 64,
        .shell_bg = .{ 15, 23, 42, 255 },
        .shell_radius_px = 12,
        .shell_inline_pad_64 = 4 * 64,
        .shell_block_pad_64 = 4 * 64,
        .header_block_64 = 36 * 64,
        .port_bg = .{ 30, 41, 59, 255 },
        .port_radius_px = 8,
        .clipboard_w_64 = 24 * 64,
        .clipboard_h_64 = 24 * 64,
        .clipboard_inset_end_64 = 8 * 64,
    }};
    var step_plan: steps_pub.PaintPlan = undefined;
    try steps_pub.buildPlan(0, 0, &col, &laid_steps, &step_styles, &step_plan);

    var sink: PaintSink = .{};
    const steps_emitted = try emitStepsGrid(&sink, &step_plan, nodes.len);
    try std.testing.expectEqual(step_plan.box_count, steps_emitted);
    try std.testing.expectEqual(@as(u32, step_plan.boxes[0].source_node + 1), sink.slice()[0].source_node);
    try std.testing.expectEqual(Role.step_badge_frame, sink.slice()[0].role);

    const card = callout.Card{
        .grid_node = 1,
        .subtree_end = 10,
        .icon_cell = 2,
        .icon_svg = 3,
        .prose_cell = 4,
        .prose_span = 5,
        .body_text = 6,
        .action_cell = 7,
        .action_anchor = 8,
        .action_text = 9,
    };
    const card_laid = try callout.measureLayout(64, 400 * 64, .{
        .width_64 = 864 * 64,
        .pad_64 = 24 * 64,
        .gap_x_64 = 12 * 64,
        .gap_y_64 = 24 * 64,
        .icon_w_64 = 24 * 64,
        .icon_h_64 = 24 * 64,
        .prose_block_64 = 44 * 64,
        .button_w_64 = 120 * 64,
        .button_h_64 = 36 * 64,
        .ring_spread_64 = 1 * 64,
        .adjacent_xl = true,
    });
    const callout_emitted = try emitCalloutCard(&sink, &card, &card_laid, .{
        .background = .{ 255, 255, 255, 255 },
        .radius_px = 12,
        .ring = .{ .spread_px = 1, .color = .{ 3, 7, 18, 26 } },
        .action_bg = .{ 15, 23, 42, 255 },
    }, 32);
    try std.testing.expectEqual(@as(usize, 4), callout_emitted);
    try std.testing.expectEqual(@as(u8, 1), sink.slice()[steps_emitted].exterior_ring.?.spread_px);

    var ft = footer.DesktopFooter{
        .footer_node = 10,
        .desktop_grid = 11,
        .subtree_end = 25,
        .col_count = 1,
    };
    ft.columns[0] = .{
        .box_node = 12,
        .heading_node = 13,
        .heading_text = 14,
        .list_node = 15,
        .link_count = 1,
    };
    ft.columns[0].links[0] = .{ .li_node = 16, .anchor_node = 17, .text_node = 18 };
    const ft_laid = try footer.measureLayout(0, 600 * 64, &ft, .{
        .width_64 = 864 * 64,
        .max_width_64 = 864 * 64,
        .col_gap_64 = 24 * 64,
        .col_pad_top_64 = 16 * 64,
        .col_pad_bottom_64 = 16 * 64,
        .col_pad_left_64 = 16 * 64,
        .heading_block_64 = 24 * 64,
        .list_mt_64 = 12 * 64,
        .link_block_64 = 20 * 64,
        .link_gap_64 = 8 * 64,
    });
    const ft_emitted = try emitDesktopFooter(&sink, &ft, &ft_laid, .{}, 32);
    try std.testing.expectEqual(@as(usize, 4), ft_emitted);

    var bar = bottom.BottomBar{
        .row_node = 20,
        .subtree_end = 30,
        .flex_row = 21,
        .radiogroup = 22,
        .option_count = 3,
        .copyright_row = 29,
        .copyright_span = 30,
        .policy_anchor = 31,
    };
    bar.options[0] = .{ .span_node = 23, .svg_node = 24 };
    bar.options[1] = .{ .span_node = 25, .svg_node = 26 };
    bar.options[2] = .{ .span_node = 27, .svg_node = 28 };
    const bar_laid = try bottom.measureLayout(0, 800 * 64, &bar, .{
        .width_64 = 864 * 64,
        .max_width_64 = 864 * 64,
        .pad_x_64 = 16 * 64,
        .pad_top_64 = 24 * 64,
        .pad_bottom_64 = 24 * 64,
        .radio_pad_64 = 3 * 64,
        .radio_gap_64 = 2 * 64,
        .radio_icon_64 = 28 * 64,
        .copyright_w_64 = 260 * 64,
        .copyright_h_64 = 20 * 64,
        .row_gap_64 = 16 * 64,
        .adjacent_sm = true,
    });
    const bar_emitted = try emitBottomBar(&sink, &bar, &bar_laid, .{
        .radiogroup_bg = .{ 243, 244, 246, 255 },
        .active_option_index = 0,
        .active_option_bg = .{ 255, 255, 255, 255 },
        .active_option_ring = .{ .spread_px = 1, .color = .{ 3, 7, 18, 26 } },
    }, 32);
    try std.testing.expectEqual(@as(usize, 5), bar_emitted);
    try std.testing.expectEqual(steps_emitted + 4 + 4 + 5, sink.count);
}

test "owned_section_paint_hooks refuses invalid provenance, zero ring, and preserves sink atomically" {
    var sink: PaintSink = .{};
    const card = callout.Card{
        .grid_node = 1,
        .subtree_end = 10,
        .icon_cell = 2,
        .icon_svg = 3,
        .prose_cell = 4,
        .prose_span = 5,
        .body_text = 6,
        .action_cell = 7,
        .action_anchor = 8,
        .action_text = 9,
    };
    const card_laid = try callout.measureLayout(64, 64, .{
        .width_64 = 864 * 64,
        .pad_64 = 24 * 64,
        .gap_x_64 = 12 * 64,
        .gap_y_64 = 24 * 64,
        .icon_w_64 = 24 * 64,
        .icon_h_64 = 24 * 64,
        .prose_block_64 = 44 * 64,
        .button_w_64 = 120 * 64,
        .button_h_64 = 36 * 64,
        .ring_spread_64 = 1 * 64,
        .adjacent_xl = true,
    });
    try std.testing.expectError(error.InvalidSourceNode, emitCalloutCard(&sink, &card, &card_laid, .{}, 5));
    try std.testing.expectEqual(@as(usize, 0), sink.count);
    try std.testing.expectError(error.InvalidRingShadow, emitCalloutCard(&sink, &card, &card_laid, .{
        .ring = .{ .spread_px = 0, .color = .{ 3, 7, 18, 26 } },
    }, 32));
    try std.testing.expectEqual(@as(usize, 0), sink.count);
    try std.testing.expectError(error.InvalidRingShadow, emitCalloutCard(&sink, &card, &card_laid, .{
        .ring = .{ .spread_px = 1, .color = .{ 3, 7, 18, 0 } },
    }, 32));
    try std.testing.expectEqual(@as(usize, 0), sink.count);
}

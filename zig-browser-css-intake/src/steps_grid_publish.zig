const std = @import("std");
const collector = @import("steps_grid_collector.zig");
const measure = @import("steps_grid_measure.zig");
const step_grid = @import("step_triplet_grid.zig");
const step_code = @import("step_code_track.zig");

pub const max_steps: usize = collector.max_steps;
pub const max_code_lines: usize = collector.max_code_lines;
pub const max_boxes: usize = max_steps * (8 + max_code_lines);

pub const Error = error{
    EmptyPlan,
    InvalidStyleCount,
    InvalidCodeLineGeometry,
    GeometryOverflow,
    BoxCapacityExceeded,
};

pub const Rect64 = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const Rgba = [4]u8;

pub const StepPaintStyle = struct {
    badge_bg: ?Rgba = null,
    badge_border: ?Rgba = null,
    badge_border_px: u8 = 0,
    badge_radius_px: u16 = 0,
    heading_block_64: u32 = 0,
    heading_after_64: u32 = 0,
    shell_bg: ?Rgba = null,
    shell_radius_px: u16 = 0,
    shell_inline_pad_64: u32 = 0,
    shell_block_pad_64: u32 = 0,
    header_block_64: u32 = 0,
    port_bg: ?Rgba = null,
    port_radius_px: u16 = 0,
    clipboard_w_64: u32 = 0,
    clipboard_h_64: u32 = 0,
    clipboard_inset_end_64: u32 = 0,
    highlighted_lines: [max_code_lines]bool = @splat(false),
    highlight_bg: ?Rgba = null,
    highlight_border_left: ?Rgba = null,
    highlight_border_left_px: u8 = 0,
};

pub const BoxKind = enum {
    badge_frame,
    badge_label,
    heading,
    paragraph,
    code_shell,
    code_header,
    clipboard_button,
    code_port,
    code_line,
};

pub const PaintBox = struct {
    kind: BoxKind,
    step_index: u8,
    line_index: u8 = 0,
    source_node: u32,
    rect: Rect64,
    bg: ?Rgba = null,
    border_color: ?Rgba = null,
    border_all_px: u8 = 0,
    border_left_px: u8 = 0,
    radius_px: u16 = 0,
    port_box_index: ?u16 = null,
    scroll_clip: ?step_code.Rect = null,
    text_x_64: u32 = 0,
    text_width_64: u32 = 0,
    overflows_port: bool = false,
};

pub const PaintPlan = struct {
    origin_x_64: u32 = 0,
    origin_y_64: u32 = 0,
    total_height_64: u32 = 0,
    box_count: usize = 0,
    boxes: [max_boxes]PaintBox = undefined,

    fn push(self: *PaintPlan, box: PaintBox) Error!u16 {
        if (self.box_count >= max_boxes) return error.BoxCapacityExceeded;
        const idx: u16 = @intCast(self.box_count);
        self.boxes[self.box_count] = box;
        self.box_count += 1;
        return idx;
    }
};

fn addU32(a: u32, b: u32) Error!u32 {
    return std.math.add(u32, a, b) catch error.GeometryOverflow;
}

fn shiftGridRect(origin_x: u32, origin_y: u32, r: step_grid.Rect) Error!Rect64 {
    const x = try addU32(origin_x, r.x);
    const y = try addU32(origin_y, r.y);
    _ = try addU32(x, r.width);
    _ = try addU32(y, r.height);
    return .{ .x = x, .y = y, .w = r.width, .h = r.height };
}

fn shiftCodeRect(slot_x: u32, slot_y: u32, r: step_code.Rect) Error!Rect64 {
    const x = try addU32(slot_x, r.x);
    const y = try addU32(slot_y, r.y);
    _ = try addU32(x, r.w);
    _ = try addU32(y, r.h);
    return .{ .x = x, .y = y, .w = r.w, .h = r.h };
}

pub fn buildPlan(
    origin_x_64: u32,
    origin_y_64: u32,
    collection: *const collector.Collection,
    measured: *const measure.LayoutResult,
    styles: []const StepPaintStyle,
    out: *PaintPlan,
) Error!void {
    if (collection.step_count == 0 or collection.step_count > max_steps) return error.EmptyPlan;
    if (measured.step_count != collection.step_count) return error.EmptyPlan;
    if (styles.len != collection.step_count) return error.InvalidStyleCount;
    _ = try addU32(origin_y_64, measured.grid.block_size);

    out.* = .{
        .origin_x_64 = origin_x_64,
        .origin_y_64 = origin_y_64,
        .total_height_64 = measured.grid.block_size,
        .box_count = 0,
    };

    for (collection.steps[0..collection.step_count], 0..) |step, si| {
        const s_idx: u8 = @intCast(si);
        const st = &styles[si];
        const lay = &measured.steps[si];
        if (lay.code_line_count != step.line_count) return error.InvalidCodeLineGeometry;

        const base = si * 3;
        const badge_rect = try shiftGridRect(origin_x_64, origin_y_64, measured.items[base].used);
        if (badge_rect.w == 0 or badge_rect.h == 0) return error.InvalidCodeLineGeometry;

        _ = try out.push(.{
            .kind = .badge_frame,
            .step_index = s_idx,
            .source_node = step.badge_item,
            .rect = badge_rect,
            .bg = st.badge_bg,
            .border_color = st.badge_border,
            .border_all_px = st.badge_border_px,
            .radius_px = st.badge_radius_px,
        });
        _ = try out.push(.{
            .kind = .badge_label,
            .step_index = s_idx,
            .source_node = if (step.badge_text != 0) step.badge_text else step.badge_item,
            .rect = badge_rect,
        });

        const desc_slot = try shiftGridRect(origin_x_64, origin_y_64, measured.items[base + 1].used);
        const para_offset = try addU32(st.heading_block_64, st.heading_after_64);
        if (try addU32(para_offset, lay.desc_result.para_block) != lay.desc_result.natural_block) return error.InvalidCodeLineGeometry;
        const head_rect: Rect64 = .{
            .x = desc_slot.x,
            .y = desc_slot.y,
            .w = desc_slot.w,
            .h = st.heading_block_64,
        };
        _ = try out.push(.{
            .kind = .heading,
            .step_index = s_idx,
            .source_node = step.heading,
            .rect = head_rect,
        });

        const para_y = try addU32(desc_slot.y, para_offset);
        const para_rect: Rect64 = .{
            .x = desc_slot.x,
            .y = para_y,
            .w = desc_slot.w,
            .h = lay.desc_result.para_block,
        };
        _ = try out.push(.{
            .kind = .paragraph,
            .step_index = s_idx,
            .source_node = step.paragraph,
            .rect = para_rect,
        });

        const code_slot = try shiftGridRect(origin_x_64, origin_y_64, measured.items[base + 2].used);
        const shell_rect: Rect64 = .{
            .x = code_slot.x,
            .y = code_slot.y,
            .w = code_slot.w,
            .h = lay.code_result.natural_block,
        };
        _ = try addU32(shell_rect.x, shell_rect.w);
        _ = try addU32(shell_rect.y, shell_rect.h);
        _ = try out.push(.{
            .kind = .code_shell,
            .step_index = s_idx,
            .source_node = step.code_shell,
            .rect = shell_rect,
            .bg = st.shell_bg,
            .radius_px = st.shell_radius_px,
        });

        const pad_x2 = try addU32(st.shell_inline_pad_64, st.shell_inline_pad_64);
        if (pad_x2 > code_slot.w) return error.InvalidCodeLineGeometry;
        const header_rect: Rect64 = .{
            .x = try addU32(code_slot.x, st.shell_inline_pad_64),
            .y = try addU32(code_slot.y, st.shell_block_pad_64),
            .w = code_slot.w - pad_x2,
            .h = st.header_block_64,
        };
        _ = try out.push(.{
            .kind = .code_header,
            .step_index = s_idx,
            .source_node = step.code_header,
            .rect = header_rect,
        });

        if (step.code_copy_button) |btn_node| {
            if (st.clipboard_w_64 > 0 and st.clipboard_h_64 > 0 and
                st.clipboard_w_64 + st.clipboard_inset_end_64 <= header_rect.w and
                st.clipboard_h_64 <= header_rect.h)
            {
                const btn_x = header_rect.x + header_rect.w - st.clipboard_w_64 - st.clipboard_inset_end_64;
                const btn_y = header_rect.y + (header_rect.h - st.clipboard_h_64) / 2;
                _ = try out.push(.{
                    .kind = .clipboard_button,
                    .step_index = s_idx,
                    .source_node = btn_node,
                    .rect = .{ .x = btn_x, .y = btn_y, .w = st.clipboard_w_64, .h = st.clipboard_h_64 },
                });
            }
        }

        const port_rect = try shiftCodeRect(code_slot.x, code_slot.y, lay.code_result.scrollport);
        if (port_rect.w == 0 or port_rect.h == 0) return error.InvalidCodeLineGeometry;
        const port_slot = try out.push(.{
            .kind = .code_port,
            .step_index = s_idx,
            .source_node = step.code_pre,
            .rect = port_rect,
            .bg = st.port_bg,
            .radius_px = st.port_radius_px,
        });

        const clip_rect: step_code.Rect = .{
            .x = port_rect.x,
            .y = port_rect.y,
            .w = port_rect.w,
            .h = port_rect.h,
        };

        for (step.lines[0..step.line_count], 0..) |cl, li| {
            const placed = lay.code_placed[li];
            const line_rect = try shiftCodeRect(code_slot.x, code_slot.y, placed.box);
            const hl = st.highlighted_lines[li];
            const line_right = try addU32(line_rect.x, line_rect.w);
            const port_right = try addU32(port_rect.x, port_rect.w);
            _ = try out.push(.{
                .kind = .code_line,
                .step_index = s_idx,
                .line_index = @intCast(li),
                .source_node = cl.span,
                .rect = line_rect,
                .bg = if (hl) st.highlight_bg else null,
                .border_color = if (hl) st.highlight_border_left else null,
                .border_left_px = if (hl) st.highlight_border_left_px else 0,
                .port_box_index = port_slot,
                .scroll_clip = clip_rect,
                .text_x_64 = try addU32(code_slot.x, placed.text_x),
                .text_width_64 = placed.text_width,
                .overflows_port = line_right > port_right,
            });
        }
    }
}

test "buildPlan emits ordered boxes with scroll clips and highlights" {
    const p: u32 = 64;
    var nodes: [60]collector.Node = @splat(.{ .kind = .element, .parent = null, .value = "div" });
    nodes[23] = .{ .kind = .text, .parent = 22, .value = "Install " };
    nodes[25] = .{ .kind = .text, .parent = 24, .value = "tailwindcss" };
    nodes[41] = .{ .kind = .text, .parent = 40, .value = "npm install tailwindcss @tailwindcss/vite" };
    nodes[44] = .{ .kind = .text, .parent = 43, .value = "import tailwindcss from '@tailwindcss/vite'" };

    var col: collector.Collection = .{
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

    var specs = [1]measure.StepSpec{.{
        .badge_inline_64 = 28 * p,
        .badge_block_64 = 28 * p,
        .desc_span = 2,
        .code_authored = .{ .span = 3 },
        .desc_context = .{
            .item = 18,
            .heading = 19,
            .paragraph = 22,
            .anchor = 0,
            .width = 0,
            .heading_block = 24 * p,
            .heading_after = 8 * p,
            .line_strut = 28 * p,
            .underline = false,
            .underline_offset = 0,
            .underline_thickness = 0,
            .authored_href = "",
        },
        .code_source = .{
            .item = 27,
            .shell = 28,
            .header = 30,
            .port = 37,
            .code = 38,
            .used_inline = 0,
            .shell_inline_pad = 4 * p,
            .shell_block_pad = 4 * p,
            .measured_header_block = 28 * p,
            .port_inline_pad = 20 * p,
            .port_block_pad = 20 * p,
            .line_strut = 20 * p,
            .no_soft_wrap = true,
            .true_overflow_auto = true,
        },
        .line_min_block_64 = 20 * p,
        .last_line_min_block_64 = 20 * p,
    }};
    specs[0].highlighted_lines[1] = true;
    specs[0].highlight_margin_start_64 = -20 * @as(i32, p);
    specs[0].highlight_margin_end_64 = -20 * @as(i32, p);
    specs[0].highlight_border_start_64 = 2 * p;
    specs[0].highlight_pad_start_64 = 18 * p;
    specs[0].highlight_pad_end_64 = 20 * p;

    const Mock = struct {
        fn desc(_: *const anyopaque, _: usize, _: @import("step_inline_description.zig").Face, text: []const u8) ?u32 {
            return @as(u32, @intCast(text.len)) * 8 * p;
        }
        fn code(_: *const anyopaque, _: usize, text: []const u8) ?u32 {
            return @as(u32, @intCast(text.len)) * 8 * p;
        }
    };
    const dummy: u8 = 0;
    var lay: measure.LayoutResult = undefined;
    try measure.layoutAll(
        &nodes,
        .{ .inline_size = 960 * p, .column_gap = 24 * p, .row_gap = 40 * p, .mode = .adjacent },
        &col,
        &specs,
        .{ .ctx = &dummy, .desc_advance = Mock.desc, .code_advance = Mock.code },
        &lay,
    );

    var style = StepPaintStyle{
        .badge_bg = .{ 255, 255, 255, 255 },
        .badge_border = .{ 3, 7, 18, 25 },
        .badge_border_px = 1,
        .badge_radius_px = 14,
        .heading_block_64 = 24 * p,
        .heading_after_64 = 8 * p,
        .shell_bg = .{ 3, 7, 18, 255 },
        .shell_radius_px = 12,
        .shell_inline_pad_64 = 4 * p,
        .shell_block_pad_64 = 4 * p,
        .header_block_64 = 28 * p,
        .port_bg = .{ 16, 24, 40, 255 },
        .port_radius_px = 8,
        .clipboard_w_64 = 28 * p,
        .clipboard_h_64 = 28 * p,
        .clipboard_inset_end_64 = 4 * p,
        .highlight_bg = .{ 125, 211, 252, 38 },
        .highlight_border_left = .{ 56, 189, 248, 255 },
        .highlight_border_left_px = 2,
    };
    style.highlighted_lines[1] = true;

    var plan: PaintPlan = undefined;
    try buildPlan(100 * p, 200 * p, &col, &lay, &.{style}, &plan);
    try std.testing.expectEqual(@as(usize, 10), plan.box_count);
    try std.testing.expectEqual(BoxKind.badge_frame, plan.boxes[0].kind);
    try std.testing.expectEqual(100 * p, plan.boxes[0].rect.x);
    try std.testing.expectEqual(200 * p, plan.boxes[0].rect.y);
    try std.testing.expectEqual(BoxKind.clipboard_button, plan.boxes[6].kind);
    try std.testing.expectEqual(BoxKind.code_port, plan.boxes[7].kind);
    try std.testing.expectEqual(BoxKind.code_line, plan.boxes[8].kind);
    try std.testing.expectEqual(@as(u8, 0), plan.boxes[8].border_left_px);
    try std.testing.expectEqual(BoxKind.code_line, plan.boxes[9].kind);
    try std.testing.expectEqual(@as(u8, 2), plan.boxes[9].border_left_px);
    try std.testing.expectEqual(@as(?u16, 7), plan.boxes[9].port_box_index);
    try std.testing.expect(plan.boxes[9].scroll_clip != null);
}

test "buildPlan refuses empty collection, style mismatch, and origin overflow" {
    var col: collector.Collection = .{
        .grid_node = 1,
        .subtree_end = 1,
        .step_count = 0,
    };
    var lay: measure.LayoutResult = .{
        .grid = .{ .auto_track = 0, .block_size = 640 },
        .step_count = 0,
    };
    var plan: PaintPlan = undefined;
    try std.testing.expectError(error.EmptyPlan, buildPlan(0, 0, &col, &lay, &.{}, &plan));

    col.step_count = 1;
    lay.step_count = 1;
    try std.testing.expectError(error.InvalidStyleCount, buildPlan(0, 0, &col, &lay, &.{}, &plan));

    const st = [1]StepPaintStyle{.{}};
    try std.testing.expectError(error.GeometryOverflow, buildPlan(0, std.math.maxInt(u32) - 10, &col, &lay, &st, &plan));
}

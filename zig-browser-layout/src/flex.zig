const std = @import("std");
const box = @import("box.zig");
const flow = @import("flow.zig");
const style = @import("style.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const sizing = @import("sizing.zig");
const intrinsic_width = @import("intrinsic_width.zig");
const edges = @import("edges.zig");

const NodeId = box.NodeId;
const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;

const FlexItem = struct {
    id: NodeId,
    order: i32,
    dom_index: usize,
    base_main: f32,
    main_size: f32,
    cross_size: f32,
    grow: f32,
    shrink: f32,
    margin_main_start: f32,
    margin_main_end: f32,
    margin_cross_start: f32,
    margin_cross_end: f32,
    /// Which of the four margins above are `auto`, in their order.
    auto_margins: [4]bool,
    align_mode: style.AlignItems,
    baseline: f32,
};

const FlexLine = struct {
    start: usize,
    end: usize,
    cross_size: f32,
    max_baseline: f32,
};

pub fn layoutFlex(
    tree: *LayoutTree,
    container_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    const cs = tree.nodes.items[container_id].style;
    const is_row = cs.flex_direction.isRow();
    const is_reverse = cs.flex_direction.isReverse();
    const spec_h_raw = sizing.contentSizeFromSpecified(cs, null, cs.height.resolve(containing_h)).h;
    const spec_h: ?f32 = if (spec_h_raw) |sh|
        sizing.clampAxis(sh, cs.min_height, cs.max_height, containing_h, cs.box_sizing, cs.padding.vert() + cs.border.vert())
    else
        null;
    const column_gap = cs.usedColumnGap(content_w);
    const row_gap = cs.usedRowGap(spec_h orelse style.indefinite);
    const main_gap = if (is_row) column_gap else row_gap;
    const cross_gap = if (is_row) row_gap else column_gap;
    const min_h_hint: ?f32 = if (cs.min_height.resolve(containing_h)) |mh|
        if (cs.box_sizing == .border_box) @max(0.0, mh - cs.padding.vert() - cs.border.vert()) else mh
    else
        null;

    // Definite inner main size: always definite for row containers (`content_w`);
    // definite for column containers only when height is explicitly specified.
    const container_main_opt: ?f32 = if (is_row) content_w else spec_h;
    const container_main: f32 = container_main_opt orelse 0.0;

    var items: std.ArrayList(FlexItem) = .empty;
    defer items.deinit(tree.allocator);

    const child_count = tree.nodes.items[container_id].children.items.len;
    for (0..child_count) |dom_idx| {
        const cid = tree.nodes.items[container_id].children.items[dom_idx];
        edges.resolveEdges(tree, cid, content_w);
        const s = tree.nodes.items[cid].style;
        if (s.position == .absolute or s.position == .fixed) tree.setStaticPosition(cid, content_x, content_y);
        if (s.display == .none or s.position == .absolute or s.position == .fixed) continue;

        // First pass: measure child at natural / basis size.
        const child_avail_h = spec_h orelse style.indefinite;
        const stretches = s.height == .auto and s.effectiveAspectRatio() == null and
            s.effectiveAlign(cs.align_items) == .stretch;
        if (is_row and cs.flex_wrap == .nowrap and stretches) if (spec_h) |h| {
            const extra = s.padding.vert() + s.border.vert();
            tree.nodes.items[cid].definite_height =
                sizing.clampAxis(h - s.margin.vert() - extra, s.min_height, s.max_height, h, s.box_sizing, extra);
        };
        try flow.layoutNode(tree, cid, content_x, content_y, content_w, child_avail_h, measurer, depth);
        const cg = tree.nodes.items[cid].geom;

        const pad_border_main = if (is_row)
            s.padding.horiz() + s.border.horiz()
        else
            s.padding.vert() + s.border.vert();

        // Percentage `flex-basis` resolves only against a definite main-axis container size;
        // if indefinite (e.g. column container with `height: auto`), treat as `auto`.
        const basis_resolved: ?f32 = switch (s.flex_basis) {
            .auto => null,
            .px => |v| sizing.sanitizeNonNeg(v),
            .pct, .calc => s.flex_basis.resolve(container_main_opt orelse style.indefinite),
            .min_content, .max_content, .fit_content => blk: {
                if (is_row) {
                    const iw = intrinsic_width.measureNodeIntrinsicWidths(tree, cid, measurer, depth);
                    const avail_inner = @max(0.0, content_w - s.margin.horiz() - s.border.horiz() - s.padding.horiz());
                    break :blk s.flex_basis.resolveIntrinsic(content_w, avail_inner, iw.min_w, iw.max_w);
                } else {
                    break :blk cg.content.h;
                }
            },
        };

        var base_main: f32 = if (basis_resolved) |b|
            (if (s.box_sizing == .border_box) @max(pad_border_main, b) else b + pad_border_main)
        else if (is_row)
            cg.border.w
        else
            cg.border.h;

        base_main = clampFlexAxisBorder(
            base_main,
            if (is_row) s.min_width else s.min_height,
            if (is_row) s.max_width else s.max_height,
            if (is_row) content_w else child_avail_h,
            s.box_sizing,
            pad_border_main,
        );

        const cross_sz: f32 = if (is_row) cg.border.h else cg.border.w;

        const m_main_s = if (is_row) s.margin.left else s.margin.top;
        const m_main_e = if (is_row) s.margin.right else s.margin.bottom;
        const m_cross_s = if (is_row) s.margin.top else s.margin.left;
        const m_cross_e = if (is_row) s.margin.bottom else s.margin.right;

        const auto = edges.autoMargins(s);
        try items.append(tree.allocator, .{
            .id = cid,
            .order = s.order,
            .dom_index = dom_idx,
            .base_main = @max(0.0, base_main),
            .main_size = @max(0.0, base_main),
            .cross_size = @max(0.0, cross_sz),
            .grow = sizing.sanitizeNonNeg(s.flex_grow),
            .shrink = sizing.sanitizeNonNeg(s.flex_shrink),
            .margin_main_start = m_main_s,
            .margin_main_end = m_main_e,
            .margin_cross_start = m_cross_s,
            .margin_cross_end = m_cross_e,
            .auto_margins = if (is_row) .{ auto[3], auto[1], auto[0], auto[2] } else .{ auto[0], auto[2], auto[3], auto[1] },
            .align_mode = s.effectiveAlign(cs.align_items),
            .baseline = if (cg.baseline > 0) cg.baseline else cross_sz,
        });
    }

    if (items.items.len == 0) return 0;

    // Stable sort by CSS `order`, then DOM index.
    std.mem.sort(FlexItem, items.items, {}, struct {
        fn less(_: void, a: FlexItem, b: FlexItem) bool {
            if (a.order != b.order) return a.order < b.order;
            return a.dom_index < b.dom_index;
        }
    }.less);

    // Partition into flex lines.
    var lines: std.ArrayList(FlexLine) = .empty;
    defer lines.deinit(tree.allocator);

    var start: usize = 0;
    while (start < items.items.len) {
        var end = start;
        var used: f32 = 0;
        while (end < items.items.len) {
            const it = items.items[end];
            const outer = it.base_main + it.margin_main_start + it.margin_main_end;
            const gap_add: f32 = if (end > start) main_gap else 0;
            if (cs.flex_wrap == .wrap and end > start and container_main > 0 and used + gap_add + outer > container_main) {
                break;
            }
            used += gap_add + outer;
            end += 1;
        }
        try lines.append(tree.allocator, .{
            .start = start,
            .end = end,
            .cross_size = 0,
            .max_baseline = 0,
        });
        start = end;
    }

    // Resolve main sizes (grow / shrink) and line cross sizes.
    var total_cross: f32 = 0;
    const child_avail_h = spec_h orelse style.indefinite;
    for (lines.items, 0..) |*line, li| {
        const slice = items.items[line.start..line.end];
        const count = slice.len;
        const gaps_total = if (count > 1) main_gap * @as(f32, @floatFromInt(count - 1)) else 0;
        var used_main: f32 = gaps_total;
        var total_grow: f32 = 0;
        var total_shrink_weighted: f32 = 0;

        for (slice) |it| {
            used_main += it.base_main + it.margin_main_start + it.margin_main_end;
            total_grow += it.grow;
            total_shrink_weighted += it.shrink * it.base_main;
        }

        if (container_main > 0) {
            const initial_free = container_main - used_main;
            const growing = initial_free > 0;
            if ((growing and total_grow > 0) or (initial_free < 0 and total_shrink_weighted > 0)) {
                const frozen = try tree.allocator.alloc(bool, count);
                defer tree.allocator.free(frozen);
                const clamped_vals = try tree.allocator.alloc(f32, count);
                defer tree.allocator.free(clamped_vals);
                const targets = try tree.allocator.alloc(f32, count);
                defer tree.allocator.free(targets);

                for (slice, 0..) |*it, k| {
                    const s = tree.nodes.items[it.id].style;
                    const pad_border_main = if (is_row) s.padding.horiz() + s.border.horiz() else s.padding.vert() + s.border.vert();
                    const inflexible = (growing and it.grow == 0) or (!growing and it.shrink == 0);
                    if (inflexible) {
                        frozen[k] = true;
                        it.main_size = clampFlexAxisBorder(
                            it.base_main,
                            if (is_row) s.min_width else s.min_height,
                            if (is_row) s.max_width else s.max_height,
                            if (is_row) content_w else child_avail_h,
                            s.box_sizing,
                            pad_border_main,
                        );
                    } else {
                        frozen[k] = false;
                        it.main_size = it.base_main;
                    }
                }

                var iter: usize = 0;
                while (iter <= count) : (iter += 1) {
                    var rem_free: f32 = container_main - gaps_total;
                    var sum_factor: f32 = 0;
                    var unfrozen_count: usize = 0;
                    for (slice, 0..) |it, k| {
                        rem_free -= it.margin_main_start + it.margin_main_end;
                        if (frozen[k]) {
                            rem_free -= it.main_size;
                        } else {
                            rem_free -= it.base_main;
                            sum_factor += if (growing) it.grow else (it.shrink * it.base_main);
                            unfrozen_count += 1;
                        }
                    }
                    if (unfrozen_count == 0) break;
                    if (sum_factor <= 0) {
                        for (slice, 0..) |*it, k| {
                            if (frozen[k]) continue;
                            const s = tree.nodes.items[it.id].style;
                            const pad_border_main = if (is_row) s.padding.horiz() + s.border.horiz() else s.padding.vert() + s.border.vert();
                            it.main_size = clampFlexAxisBorder(
                                it.base_main,
                                if (is_row) s.min_width else s.min_height,
                                if (is_row) s.max_width else s.max_height,
                                if (is_row) content_w else child_avail_h,
                                s.box_sizing,
                                pad_border_main,
                            );
                            frozen[k] = true;
                        }
                        break;
                    }

                    var total_violation: f32 = 0;
                    for (slice, 0..) |it, k| {
                        if (frozen[k]) continue;
                        const s = tree.nodes.items[it.id].style;
                        const pad_border_main = if (is_row) s.padding.horiz() + s.border.horiz() else s.padding.vert() + s.border.vert();
                        const target: f32 = if (growing)
                            it.base_main + @max(0.0, rem_free) * (it.grow / sum_factor)
                        else
                            @max(0.0, it.base_main - @max(0.0, -rem_free) * ((it.shrink * it.base_main) / sum_factor));
                        const clamped = clampFlexAxisBorder(
                            target,
                            if (is_row) s.min_width else s.min_height,
                            if (is_row) s.max_width else s.max_height,
                            if (is_row) content_w else child_avail_h,
                            s.box_sizing,
                            pad_border_main,
                        );
                        targets[k] = target;
                        clamped_vals[k] = clamped;
                        total_violation += clamped - target;
                    }

                    if (@abs(total_violation) < 1.0e-4) {
                        for (slice, 0..) |*it, k| {
                            if (!frozen[k]) it.main_size = clamped_vals[k];
                        }
                        break;
                    }

                    var froze_any = false;
                    for (slice, 0..) |*it, k| {
                        if (frozen[k]) continue;
                        const v = clamped_vals[k] - targets[k];
                        if ((total_violation > 0 and v > 0) or (total_violation < 0 and v < 0)) {
                            it.main_size = clamped_vals[k];
                            frozen[k] = true;
                            froze_any = true;
                        }
                    }
                    if (!froze_any) {
                        for (slice, 0..) |*it, k| {
                            if (!frozen[k]) it.main_size = clamped_vals[k];
                        }
                        break;
                    }
                }
            } else {
                for (slice) |*it| {
                    it.main_size = it.base_main;
                }
            }
        }

        var line_cross: f32 = 0;
        var max_base: f32 = 0;
        var max_descent: f32 = 0;
        var has_baseline_item = false;
        for (slice) |*it| {
            const s = tree.nodes.items[it.id].style;
            const pad_border_main = if (is_row) s.padding.horiz() + s.border.horiz() else s.padding.vert() + s.border.vert();
            it.main_size = clampFlexAxisBorder(
                it.main_size,
                if (is_row) s.min_width else s.min_height,
                if (is_row) s.max_width else s.max_height,
                if (is_row) content_w else child_avail_h,
                s.box_sizing,
                pad_border_main,
            );

            const inner_main = @max(0.0, it.main_size - pad_border_main);
            if (!is_row and spec_h != null and s.height == .auto and tree.relayouts_left > 0 and tree.hasRelativeHeightChild(it.id)) {
                tree.relayouts_left -= 1;
                tree.nodes.items[it.id].definite_height = inner_main;
                try flow.layoutNode(tree, it.id, content_x, content_y, content_w, child_avail_h, measurer, depth);
            }
            if (is_row and s.height == .auto and s.effectiveAspectRatio() != null) {
                if (sizing.resolveAspectRatioHeight(s, inner_main)) |ratio_h| {
                    const clamped_h = sizing.clampAxis(
                        ratio_h,
                        s.min_height,
                        s.max_height,
                        child_avail_h,
                        s.box_sizing,
                        s.padding.vert() + s.border.vert(),
                    );
                    it.cross_size = clamped_h + s.padding.vert() + s.border.vert();
                }
            } else if (!is_row and s.width == .auto and s.effectiveAspectRatio() != null) {
                if (sizing.resolveAspectRatioWidth(s, inner_main)) |ratio_w| {
                    const clamped_w = sizing.clampAxis(
                        ratio_w,
                        s.min_width,
                        s.max_width,
                        content_w,
                        s.box_sizing,
                        s.padding.horiz() + s.border.horiz(),
                    );
                    it.cross_size = clamped_w + s.padding.horiz() + s.border.horiz();
                }
            }

            const prev = tree.nodes.items[it.id].geom;
            if (is_row) {
                tree.syncBoxes(it.id, .{
                    .x = prev.content.x,
                    .y = prev.content.y,
                    .w = inner_main,
                    .h = @max(0.0, it.cross_size - s.padding.vert() - s.border.vert()),
                });
            } else {
                tree.syncBoxes(it.id, .{
                    .x = prev.content.x,
                    .y = prev.content.y,
                    .w = @max(0.0, it.cross_size - s.padding.horiz() - s.border.horiz()),
                    .h = inner_main,
                });
            }
            const outer_cross = it.cross_size + it.margin_cross_start + it.margin_cross_end;
            line_cross = @max(line_cross, outer_cross);
            if (it.align_mode == .baseline) {
                has_baseline_item = true;
                const item_ascent = @min(it.cross_size, it.baseline + s.border.top + s.padding.top);
                const item_descent = @max(0.0, it.cross_size - item_ascent);
                max_base = @max(max_base, item_ascent + it.margin_cross_start);
                max_descent = @max(max_descent, item_descent + it.margin_cross_end);
            }
        }
        if (has_baseline_item) {
            line_cross = @max(line_cross, max_base + max_descent);
        }

        line.cross_size = line_cross;
        line.max_baseline = max_base;
        if (li > 0) total_cross += cross_gap;
        total_cross += line_cross;
    }

    // For single-line containers with an explicit cross size (or min-height), stretch the line to fill it.
    if (lines.items.len == 1) {
        const container_cross: ?f32 = if (is_row) (spec_h orelse min_h_hint) else content_w;
        if (container_cross) |cc| {
            lines.items[0].cross_size = @max(lines.items[0].cross_size, cc);
        }
    }

    // Place items along main & cross axes.
    var cross_cursor: f32 = 0;
    for (lines.items) |line| {
        const slice = items.items[line.start..line.end];
        const count = slice.len;
        const gaps_base = if (count > 1) main_gap * @as(f32, @floatFromInt(count - 1)) else 0;
        var sum_main: f32 = gaps_base;
        for (slice) |it| {
            sum_main += it.main_size + it.margin_main_start + it.margin_main_end;
        }
        var rem = if (container_main > 0) @max(0.0, container_main - sum_main) else 0;

        // `auto` margins take the free space before `justify-content` does.
        var auto_count: f32 = 0;
        for (slice) |it| auto_count += @floatFromInt(@as(u2, @intFromBool(it.auto_margins[0])) + @intFromBool(it.auto_margins[1]));
        if (auto_count > 0) {
            for (slice) |*it| {
                if (it.auto_margins[0]) it.margin_main_start = rem / auto_count;
                if (it.auto_margins[1]) it.margin_main_end = rem / auto_count;
                const used = &tree.nodes.items[it.id].style.margin;
                if (is_row) {
                    used.left = it.margin_main_start;
                    used.right = it.margin_main_end;
                } else {
                    used.top = it.margin_main_start;
                    used.bottom = it.margin_main_end;
                }
            }
            rem = 0;
        }

        var main_offset: f32 = 0;
        var extra_between: f32 = 0;
        switch (cs.justify_content) {
            .flex_start => {},
            .center => main_offset = rem * 0.5,
            .flex_end => main_offset = rem,
            .space_between => {
                if (count > 1) extra_between = rem / @as(f32, @floatFromInt(count - 1));
            },
            .space_around => {
                const slot = rem / @as(f32, @floatFromInt(count));
                main_offset = slot * 0.5;
                extra_between = slot;
            },
            .space_evenly => {
                const slot = rem / @as(f32, @floatFromInt(count + 1));
                main_offset = slot;
                extra_between = slot;
            },
        }

        const step_gap = main_gap + extra_between;
        var main_cursor = main_offset;

        var idx: usize = 0;
        while (idx < count) : (idx += 1) {
            const actual_idx = if (is_reverse) count - 1 - idx else idx;
            const it = slice[actual_idx];
            const s = tree.nodes.items[it.id].style;
            const auto_cross = it.auto_margins[2..4];

            var item_cross = it.cross_size;
            var cross_pos = cross_cursor + it.margin_cross_start;
            const avail_cross = @max(0.0, line.cross_size - it.margin_cross_start - it.margin_cross_end);

            if (auto_cross[0] or auto_cross[1]) {
                const free = @max(0.0, avail_cross - item_cross);
                if (auto_cross[0]) cross_pos += if (auto_cross[1]) free * 0.5 else free;
            } else switch (it.align_mode) {
                .stretch => {
                    const spec_cross = if (is_row) s.height else s.width;
                    if (spec_cross == .auto and s.effectiveAspectRatio() == null) {
                        const pad_border_cross = if (is_row) s.padding.vert() + s.border.vert() else s.padding.horiz() + s.border.horiz();
                        item_cross = clampFlexAxisBorder(
                            avail_cross,
                            if (is_row) s.min_height else s.min_width,
                            if (is_row) s.max_height else s.max_width,
                            if (is_row) child_avail_h else content_w,
                            s.box_sizing,
                            pad_border_cross,
                        );
                    }
                },
                .flex_start => {},
                .center => cross_pos = cross_cursor + it.margin_cross_start + (avail_cross - item_cross) * 0.5,
                .flex_end => cross_pos = cross_cursor + line.cross_size - it.margin_cross_end - item_cross,
                .baseline => {
                    const item_ascent = @min(it.cross_size, it.baseline + s.border.top + s.padding.top);
                    cross_pos = cross_cursor + it.margin_cross_start + @max(0.0, line.max_baseline - (item_ascent + it.margin_cross_start));
                },
            }

            const border_x = content_x + (if (is_row) main_cursor + it.margin_main_start else cross_pos);
            const border_y = content_y + (if (is_row) cross_pos else main_cursor + it.margin_main_start);

            const cur_geom = tree.nodes.items[it.id].geom;
            const new_cw = @max(0.0, (if (is_row) it.main_size else item_cross) - s.padding.horiz() - s.border.horiz());
            const new_ch = @max(0.0, (if (is_row) item_cross else it.main_size) - s.padding.vert() - s.border.vert());
            const dx = border_x - cur_geom.border.x;
            const dy = border_y - cur_geom.border.y;

            tree.shiftSubtree(it.id, dx, dy, depth);
            const shifted = tree.nodes.items[it.id].geom.content;
            tree.syncBoxes(it.id, .{
                .x = shifted.x,
                .y = shifted.y,
                .w = new_cw,
                .h = new_ch,
            });

            main_cursor += it.margin_main_start + it.main_size + it.margin_main_end + step_gap;
        }

        cross_cursor += line.cross_size + cross_gap;
    }

    if (is_row) {
        return total_cross;
    } else {
        // Auto height of a column flex container is total main extent.
        var total_main: f32 = 0;
        for (lines.items) |line| {
            const slice = items.items[line.start..line.end];
            var sum: f32 = if (slice.len > 1) main_gap * @as(f32, @floatFromInt(slice.len - 1)) else 0;
            for (slice) |it| sum += it.main_size + it.margin_main_start + it.margin_main_end;
            total_main = @max(total_main, sum);
        }
        return total_main;
    }
}

fn clampFlexAxisBorder(
    border_val: f32,
    min_len: style.Length,
    max_len: style.Length,
    basis: f32,
    box_sizing: style.BoxSizing,
    pad_border: f32,
) f32 {
    const content_val = @max(0.0, border_val - pad_border);
    const clamped_content = sizing.clampAxis(content_val, min_len, max_len, basis, box_sizing, pad_border);
    return clamped_content + pad_border;
}

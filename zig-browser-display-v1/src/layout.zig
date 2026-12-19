const std = @import("std");
const assert = std.debug.assert;
const html = @import("html.zig");
const css = @import("css.zig");

pub const max_boxes: usize = html.max_nodes;
pub const max_text_runs: usize = 2048;
pub const max_run_text_bytes: usize = 64 * 1024;
pub const max_hit_boxes: usize = html.max_nodes;
pub const max_layout_depth: usize = 64;
pub const null_box: u16 = std.math.maxInt(u16);

pub const Rect = struct {
    x: f32 = 0,
    y: f32 = 0,
    width: f32 = 0,
    height: f32 = 0,

    pub fn right(self: Rect) f32 {
        return self.x + self.width;
    }

    pub fn bottom(self: Rect) f32 {
        return self.y + self.height;
    }

    pub fn contains(self: Rect, px: f32, py: f32) bool {
        return px >= self.x and px < self.right() and py >= self.y and py < self.bottom();
    }

    pub fn intersect(self: Rect, other: Rect) Rect {
        const x0 = @max(self.x, other.x);
        const y0 = @max(self.y, other.y);
        const x1 = @min(self.right(), other.right());
        const y1 = @min(self.bottom(), other.bottom());
        if (x1 <= x0 or y1 <= y0) return .{ .x = x0, .y = y0, .width = 0, .height = 0 };
        return .{ .x = x0, .y = y0, .width = x1 - x0, .height = y1 - y0 };
    }

    pub fn isEmpty(self: Rect) bool {
        return self.width <= 0 or self.height <= 0;
    }
};

pub const Viewport = struct {
    width: f32 = 960,
    height: f32 = 640,
    scroll_y: f32 = 0,
};

pub const LayoutBox = struct {
    node_id: u16 = html.null_node,
    parent_box: u16 = null_box,
    first_child: u16 = null_box,
    last_child: u16 = null_box,
    next_sibling: u16 = null_box,
    border_rect: Rect = .{},
    content_rect: Rect = .{},
    clip_rect: Rect = .{},
    clips_overflow: bool = false,
    is_image: bool = false,
    z_order: u32 = 0,
};

pub const TextRun = struct {
    node_id: u16 = html.null_node,
    owner_box: u16 = null_box,
    text_start: u32 = 0,
    text_len: u32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    width: f32 = 0,
    height: f32 = 0,
    font_size: f32 = 14,
    font_weight: css.FontWeight = .normal,
    color: css.Color = css.Color.default_text,
    clip_rect: Rect = .{},
};

pub const HitBox = struct {
    node_id: u16 = html.null_node,
    box_id: u16 = null_box,
    viewport_rect: Rect = .{},
    z_order: u32 = 0,
    interactive: bool = false,
};

pub const LayoutTree = struct {
    viewport: Viewport = .{},
    content_height: f32 = 0,
    boxes: [max_boxes]LayoutBox = undefined,
    box_count: u16 = 0,
    runs: [max_text_runs]TextRun = undefined,
    run_count: u16 = 0,
    run_text: [max_run_text_bytes]u8 = undefined,
    run_text_len: usize = 0,
    hit_boxes: [max_hit_boxes]HitBox = undefined,
    hit_box_count: u16 = 0,

    pub fn reset(self: *LayoutTree, viewport: Viewport) void {
        self.viewport = viewport;
        self.content_height = 0;
        self.box_count = 0;
        self.run_count = 0;
        self.run_text_len = 0;
        self.hit_box_count = 0;
    }

    pub fn runSlice(self: *const LayoutTree, run: *const TextRun) []const u8 {
        if (run.text_len == 0) return "";
        return self.run_text[run.text_start .. run.text_start + run.text_len];
    }

    pub fn hitTest(self: *const LayoutTree, x: f32, y: f32) ?HitBox {
        var i: usize = self.hit_box_count;
        while (i > 0) {
            i -= 1;
            const hb = self.hit_boxes[i];
            if (hb.viewport_rect.contains(x, y)) return hb;
        }
        return null;
    }

    pub fn hitTestInteractive(self: *const LayoutTree, x: f32, y: f32) ?HitBox {
        var i: usize = self.hit_box_count;
        while (i > 0) {
            i -= 1;
            const hb = self.hit_boxes[i];
            if (hb.interactive and hb.viewport_rect.contains(x, y)) return hb;
        }
        return null;
    }
};

pub fn glyphScale(font_size: f32) u32 {
    const raw: i32 = @intFromFloat(@round(font_size / 8.0));
    return @intCast(std.math.clamp(raw, 1, 6));
}

pub fn charAdvance(font_size: f32) f32 {
    return @floatFromInt(glyphScale(font_size) * 6);
}

pub fn lineHeightPx(font_size: f32, line_height: f32) f32 {
    const min_h: f32 = @floatFromInt(glyphScale(font_size) * 8 + 2);
    return @max(min_h, font_size * line_height);
}

const Frame = struct {
    node_id: u16,
    box_id: u16,
    next_child_node: u16,
    is_flex_row: bool,
    flex_child_index: u16,
    flex_child_count: u16,
    flex_slot_width: f32,
    cursor_x: f32,
    cursor_y: f32,
    row_max_height: f32,
    inline_x: f32,
    inline_y: f32,
    inline_line_h: f32,
    clip_rect: Rect,
};

pub fn computeLayout(
    doc: *const html.Document,
    styles: *const css.StyleTree,
    viewport: Viewport,
    out: *LayoutTree,
) void {
    assert(viewport.width > 0 and viewport.height > 0);
    out.reset(viewport);

    const root_node = findRenderRoot(doc);
    if (root_node == html.null_node) return;

    const root_clip: Rect = .{ .x = 0, .y = 0, .width = viewport.width, .height = 1_000_000 };
    var stack: [max_layout_depth]Frame = undefined;
    var depth: usize = 0;

    const root_box = createBox(doc, styles, out, root_node, null_box, 0, 0, viewport.width, root_clip, false);
    if (root_box == null_box) return;

    stack[depth] = initFrame(doc, styles, out, root_node, root_box, root_clip);
    depth += 1;

    while (depth > 0) {
        const frame = &stack[depth - 1];
        const parent_box = &out.boxes[frame.box_id];
        const parent_style = styles.get(frame.node_id);

        if (frame.next_child_node == html.null_node) {
            finalizeFrame(doc, styles, out, frame);
            const finished_box_id = frame.box_id;
            const finished_node_id = frame.node_id;
            depth -= 1;

            if (depth > 0) {
                advanceParentAfterChild(styles, out, &stack[depth - 1], finished_node_id, finished_box_id);
            }
            continue;
        }

        const child_node = frame.next_child_node;
        frame.next_child_node = doc.nodes[child_node].next_sibling;
        const child = &doc.nodes[child_node];
        const child_style = styles.get(child_node);

        if (child_style.display == .none) continue;

        if (child.kind == .text) {
            layoutTextNode(doc, out, frame, child_node, child_style);
            continue;
        }

        if (child.kind != .element) continue;

        // Flush pending inline text before a block/flex child.
        if (child_style.display != .inline_flow and frame.inline_x > parent_box.content_rect.x) {
            frame.cursor_y = frame.inline_y + frame.inline_line_h;
            frame.inline_x = parent_box.content_rect.x;
            frame.inline_y = frame.cursor_y;
            frame.inline_line_h = 0;
        }

        var avail_x: f32 = parent_box.content_rect.x;
        var avail_y: f32 = frame.cursor_y;
        var avail_w: f32 = parent_box.content_rect.width;

        if (frame.is_flex_row) {
            if (frame.flex_child_index > 0) {
                frame.cursor_x += parent_style.gap;
            }
            avail_x = frame.cursor_x;
            avail_y = parent_box.content_rect.y;
            avail_w = computeFlexItemWidth(child_style, parent_box.content_rect.width, frame.flex_slot_width);
            frame.flex_child_index += 1;
        } else {
            if (parent_style.display == .flex and parent_style.flex_direction == .column and parent_box.first_child != null_box) {
                avail_y += parent_style.gap;
                frame.cursor_y = avail_y;
            }
        }

        const child_clip = if (parent_box.clips_overflow) parent_box.clip_rect else frame.clip_rect;
        const child_box = createBox(
            doc,
            styles,
            out,
            child_node,
            frame.box_id,
            avail_x,
            avail_y,
            avail_w,
            child_clip,
            frame.is_flex_row,
        );
        if (child_box == null_box) continue;

        if (depth < max_layout_depth) {
            const next_clip = if (out.boxes[child_box].clips_overflow) out.boxes[child_box].clip_rect else child_clip;
            stack[depth] = initFrame(doc, styles, out, child_node, child_box, next_clip);
            depth += 1;
        }
    }

    out.content_height = @max(viewport.height, out.boxes[root_box].border_rect.bottom());
    buildHitBoxes(doc, out);
}

fn findRenderRoot(doc: *const html.Document) u16 {
    var i: u16 = 0;
    while (i < doc.node_count) : (i += 1) {
        if (doc.nodes[i].kind == .element and doc.nodes[i].tag == .body) return i;
    }
    i = 0;
    while (i < doc.node_count) : (i += 1) {
        if (doc.nodes[i].kind == .element and doc.nodes[i].tag == .html) return i;
    }
    return if (doc.node_count > 1) 1 else html.null_node;
}

fn createBox(
    doc: *const html.Document,
    styles: *const css.StyleTree,
    out: *LayoutTree,
    node_id: u16,
    parent_box_id: u16,
    avail_x: f32,
    avail_y: f32,
    avail_w: f32,
    clip_rect: Rect,
    in_flex_row: bool,
) u16 {
    if (out.box_count >= max_boxes) return null_box;
    const style = styles.get(node_id);
    const node = &doc.nodes[node_id];

    var width = @max(0, avail_w - style.margin.left - style.margin.right);
    if (style.width) |w| {
        width = w;
    } else if (style.width_pct) |pct| {
        width = avail_w * pct;
    }
    if (style.max_width) |mw| width = @min(width, mw);
    if (style.min_width) |minw| width = @max(width, minw);
    if (in_flex_row and style.width == null and style.width_pct == null) {
        width = @max(0, avail_w - style.margin.left - style.margin.right);
    }

    var x = avail_x + style.margin.left;
    if (!in_flex_row) {
        if (style.margin_auto_left and style.margin_auto_right and width < avail_w) {
            x = avail_x + (avail_w - width) * 0.5;
        } else if (style.margin_auto_left and width < avail_w) {
            x = avail_x + (avail_w - width);
        }
    }

    const y = avail_y + style.margin.top;
    const pad_l = style.border_width + style.padding.left;
    const pad_r = style.border_width + style.padding.right;
    const pad_t = style.border_width + style.padding.top;
    const content_w = @max(0, width - pad_l - pad_r);

    const box_id = out.box_count;
    out.box_count += 1;

    const clips = style.overflow_y != .visible;
    const init_h = style.height orelse 0;
    const border_rect: Rect = .{ .x = x, .y = y, .width = width, .height = init_h };

    out.boxes[box_id] = .{
        .node_id = node_id,
        .parent_box = parent_box_id,
        .border_rect = border_rect,
        .content_rect = .{
            .x = x + pad_l,
            .y = y + pad_t,
            .width = content_w,
            .height = @max(0, init_h - pad_t - style.padding.bottom - style.border_width),
        },
        .clip_rect = if (clips) border_rect.intersect(clip_rect) else clip_rect,
        .clips_overflow = clips,
        .is_image = node.tag == .img,
        .z_order = box_id,
    };

    if (parent_box_id != null_box) {
        const p = &out.boxes[parent_box_id];
        if (p.first_child == null_box) {
            p.first_child = box_id;
            p.last_child = box_id;
        } else {
            out.boxes[p.last_child].next_sibling = box_id;
            p.last_child = box_id;
        }
    }

    return box_id;
}

fn initFrame(
    doc: *const html.Document,
    styles: *const css.StyleTree,
    out: *LayoutTree,
    node_id: u16,
    box_id: u16,
    clip_rect: Rect,
) Frame {
    const style = styles.get(node_id);
    const box = &out.boxes[box_id];
    const is_flex_row = style.display == .flex and style.flex_direction == .row;

    var flex_count: u16 = 0;
    var fixed_total: f32 = 0;
    var flex_unfixed: u16 = 0;
    if (is_flex_row) {
        var c = doc.nodes[node_id].first_child;
        while (c != html.null_node) : (c = doc.nodes[c].next_sibling) {
            if (doc.nodes[c].kind != .element) continue;
            const cs = styles.get(c);
            if (cs.display == .none) continue;
            flex_count += 1;
            if (cs.width) |w| {
                fixed_total += w + cs.margin.left + cs.margin.right;
            } else if (cs.width_pct) |pct| {
                fixed_total += box.content_rect.width * pct + cs.margin.left + cs.margin.right;
            } else {
                flex_unfixed += 1;
            }
        }
    }

    const total_gap: f32 = if (flex_count > 1) style.gap * @as(f32, @floatFromInt(flex_count - 1)) else 0;
    const remaining = @max(0, box.content_rect.width - total_gap - fixed_total);
    const slot_w = if (flex_unfixed > 0) remaining / @as(f32, @floatFromInt(flex_unfixed)) else 0;

    return .{
        .node_id = node_id,
        .box_id = box_id,
        .next_child_node = doc.nodes[node_id].first_child,
        .is_flex_row = is_flex_row,
        .flex_child_index = 0,
        .flex_child_count = flex_count,
        .flex_slot_width = slot_w,
        .cursor_x = box.content_rect.x,
        .cursor_y = box.content_rect.y,
        .row_max_height = 0,
        .inline_x = box.content_rect.x,
        .inline_y = box.content_rect.y,
        .inline_line_h = 0,
        .clip_rect = clip_rect,
    };
}

fn computeFlexItemWidth(style: *const css.ComputedStyle, container_w: f32, slot_w: f32) f32 {
    if (style.width) |w| return w + style.margin.left + style.margin.right;
    if (style.width_pct) |pct| return container_w * pct + style.margin.left + style.margin.right;
    return @max(24, slot_w);
}

fn finalizeFrame(
    doc: *const html.Document,
    styles: *const css.StyleTree,
    out: *LayoutTree,
    frame: *Frame,
) void {
    const box = &out.boxes[frame.box_id];
    const style = styles.get(frame.node_id);
    const node = &doc.nodes[frame.node_id];

    // Emit placeholder label for <input> or alt text for <img> if empty.
    if (node.tag == .input) {
        const val = doc.getAttr(frame.node_id, "value") orelse doc.getAttr(frame.node_id, "placeholder") orelse "";
        if (val.len > 0) {
            emitWrappedText(out, frame, frame.node_id, val, style);
        }
    }

    var content_h: f32 = 0;
    if (frame.is_flex_row) {
        content_h = frame.row_max_height;
    } else {
        var bottom_y = frame.cursor_y;
        if (frame.inline_x > box.content_rect.x or frame.inline_line_h > 0) {
            bottom_y = @max(bottom_y, frame.inline_y + frame.inline_line_h);
        }
        content_h = @max(0, bottom_y - box.content_rect.y);
    }

    const total_h = style.height orelse (style.border_width * 2 + style.padding.top + style.padding.bottom + content_h);
    box.border_rect.height = @max(total_h, style.height orelse 0);
    box.content_rect.height = @max(0, box.border_rect.height - style.border_width * 2 - style.padding.top - style.padding.bottom);
    if (box.clips_overflow) {
        box.clip_rect = box.border_rect.intersect(frame.clip_rect);
    }

    if (frame.is_flex_row and frame.flex_child_count > 0) {
        applyFlexAlignment(styles, out, frame.box_id, style);
    }
}

fn advanceParentAfterChild(
    styles: *const css.StyleTree,
    out: *LayoutTree,
    parent_frame: *Frame,
    child_node_id: u16,
    child_box_id: u16,
) void {
    const child_box = &out.boxes[child_box_id];
    const child_style = styles.get(child_node_id);
    const child_total_h = child_box.border_rect.height + child_style.margin.top + child_style.margin.bottom;
    const child_total_w = child_box.border_rect.width + child_style.margin.left + child_style.margin.right;

    if (parent_frame.is_flex_row) {
        parent_frame.cursor_x += child_total_w;
        parent_frame.row_max_height = @max(parent_frame.row_max_height, child_total_h);
    } else {
        parent_frame.cursor_y = child_box.border_rect.bottom() + child_style.margin.bottom;
        parent_frame.inline_x = out.boxes[parent_frame.box_id].content_rect.x;
        parent_frame.inline_y = parent_frame.cursor_y;
        parent_frame.inline_line_h = 0;
    }
}

fn applyFlexAlignment(
    styles: *const css.StyleTree,
    out: *LayoutTree,
    parent_box_id: u16,
    parent_style: *const css.ComputedStyle,
) void {
    const parent = &out.boxes[parent_box_id];
    var count: usize = 0;
    var used_w: f32 = 0;
    var c = parent.first_child;
    while (c != null_box) : (c = out.boxes[c].next_sibling) {
        const cs = styles.get(out.boxes[c].node_id);
        used_w += out.boxes[c].border_rect.width + cs.margin.left + cs.margin.right;
        count += 1;
    }
    if (count == 0) return;
    if (count > 1) used_w += parent_style.gap * @as(f32, @floatFromInt(count - 1));
    const free_w = @max(0, parent.content_rect.width - used_w);

    var idx: usize = 0;
    c = parent.first_child;
    while (c != null_box) : (c = out.boxes[c].next_sibling) {
        var dx: f32 = 0;
        switch (parent_style.justify_content) {
            .flex_start => {},
            .center => dx = free_w * 0.5,
            .flex_end => dx = free_w,
            .space_between => {
                if (count > 1) dx = (free_w / @as(f32, @floatFromInt(count - 1))) * @as(f32, @floatFromInt(idx));
            },
            .space_around => {
                const slot = free_w / @as(f32, @floatFromInt(count));
                dx = slot * 0.5 + slot * @as(f32, @floatFromInt(idx));
            },
        }

        var dy: f32 = 0;
        const child_h = out.boxes[c].border_rect.height;
        const avail_h = parent.content_rect.height;
        switch (parent_style.align_items) {
            .stretch => {
                if (child_h < avail_h) {
                    out.boxes[c].border_rect.height = avail_h;
                }
            },
            .flex_start => {},
            .center => {
                if (child_h < avail_h) dy = (avail_h - child_h) * 0.5;
            },
            .flex_end => {
                if (child_h < avail_h) dy = avail_h - child_h;
            },
        }

        if (dx != 0 or dy != 0) {
            shiftSubtreeIterative(out, c, dx, dy);
        }
        idx += 1;
    }
}

fn shiftSubtreeIterative(out: *LayoutTree, root_box_id: u16, dx: f32, dy: f32) void {
    var stack: [max_boxes]u16 = undefined;
    var sp: usize = 0;
    stack[sp] = root_box_id;
    sp += 1;

    while (sp > 0) {
        sp -= 1;
        const bid = stack[sp];
        out.boxes[bid].border_rect.x += dx;
        out.boxes[bid].border_rect.y += dy;
        out.boxes[bid].content_rect.x += dx;
        out.boxes[bid].content_rect.y += dy;
        if (out.boxes[bid].clips_overflow) {
            out.boxes[bid].clip_rect.x += dx;
            out.boxes[bid].clip_rect.y += dy;
        }

        var r: u16 = 0;
        while (r < out.run_count) : (r += 1) {
            if (out.runs[r].owner_box == bid) {
                out.runs[r].x += dx;
                out.runs[r].y += dy;
            }
        }

        var ch = out.boxes[bid].first_child;
        while (ch != null_box) : (ch = out.boxes[ch].next_sibling) {
            if (sp < stack.len) {
                stack[sp] = ch;
                sp += 1;
            }
        }
    }
}

fn layoutTextNode(
    doc: *const html.Document,
    out: *LayoutTree,
    frame: *Frame,
    text_node_id: u16,
    style: *const css.ComputedStyle,
) void {
    const raw = doc.nodeText(text_node_id);
    if (raw.len == 0) return;
    emitWrappedText(out, frame, text_node_id, raw, style);
}

fn emitWrappedText(
    out: *LayoutTree,
    frame: *Frame,
    node_id: u16,
    raw: []const u8,
    style: *const css.ComputedStyle,
) void {
    const box = &out.boxes[frame.box_id];
    const max_w = @max(24, box.content_rect.width);
    const adv = charAdvance(style.font_size);
    const lh = lineHeightPx(style.font_size, style.line_height);

    var line_buf: [512]u8 = undefined;
    var line_len: usize = 0;
    var line_w: f32 = 0;

    var it = std.mem.tokenizeAny(u8, raw, " \t\r\n");
    while (it.next()) |word| {
        const word_w = @as(f32, @floatFromInt(word.len)) * adv;
        const space_w: f32 = if (line_len > 0) adv else 0;
        const avail_on_cur = (box.content_rect.x + max_w) - (frame.inline_x + line_w);

        if (line_len > 0 and space_w + word_w > avail_on_cur) {
            pushRun(out, frame, node_id, line_buf[0..line_len], frame.inline_x, frame.inline_y, line_w, lh, style);
            frame.inline_x = box.content_rect.x;
            frame.inline_y += @max(frame.inline_line_h, lh);
            frame.inline_line_h = lh;
            line_len = 0;
            line_w = 0;
        }

        if (line_len > 0 and line_len < line_buf.len) {
            line_buf[line_len] = ' ';
            line_len += 1;
            line_w += adv;
        }
        const copy_n = @min(word.len, line_buf.len - line_len);
        @memcpy(line_buf[line_len .. line_len + copy_n], word[0..copy_n]);
        line_len += copy_n;
        line_w += @as(f32, @floatFromInt(copy_n)) * adv;
    }

    if (line_len > 0) {
        pushRun(out, frame, node_id, line_buf[0..line_len], frame.inline_x, frame.inline_y, line_w, lh, style);
        frame.inline_x += line_w + adv;
        frame.inline_line_h = @max(frame.inline_line_h, lh);
        frame.cursor_y = @max(frame.cursor_y, frame.inline_y + frame.inline_line_h);
    }
}

fn pushRun(
    out: *LayoutTree,
    frame: *Frame,
    node_id: u16,
    txt: []const u8,
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    style: *const css.ComputedStyle,
) void {
    if (out.run_count >= max_text_runs) return;
    if (out.run_text_len + txt.len > max_run_text_bytes) return;
    const start: u32 = @intCast(out.run_text_len);
    @memcpy(out.run_text[out.run_text_len .. out.run_text_len + txt.len], txt);
    out.run_text_len += txt.len;

    out.runs[out.run_count] = .{
        .node_id = node_id,
        .owner_box = frame.box_id,
        .text_start = start,
        .text_len = @intCast(txt.len),
        .x = x,
        .y = y,
        .width = width,
        .height = height,
        .font_size = style.font_size,
        .font_weight = style.font_weight,
        .color = style.color,
        .clip_rect = frame.clip_rect,
    };
    out.run_count += 1;
}

fn buildHitBoxes(doc: *const html.Document, out: *LayoutTree) void {
    const vp_rect: Rect = .{ .x = 0, .y = 0, .width = out.viewport.width, .height = out.viewport.height };
    var i: u16 = 0;
    while (i < out.box_count) : (i += 1) {
        const box = &out.boxes[i];
        var shifted = box.border_rect;
        shifted.y -= out.viewport.scroll_y;
        const clipped = shifted.intersect(vp_rect);
        if (clipped.isEmpty()) continue;

        const tag = doc.nodes[box.node_id].tag;
        const interactive = tag == .a or tag == .button or tag == .input;
        if (out.hit_box_count < max_hit_boxes) {
            out.hit_boxes[out.hit_box_count] = .{
                .node_id = box.node_id,
                .box_id = i,
                .viewport_rect = clipped,
                .z_order = box.z_order,
                .interactive = interactive,
            };
            out.hit_box_count += 1;
        }
    }
}

test "layout wraps prose lines lays out flex row and clips scroll viewport" {
    var doc: html.Document = undefined;
    html.parse(
        \\<html><body>
        \\  <div class="row">
        \\    <div class="card"><a href="/next">Card One</a></div>
        \\    <div class="card"><p>Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu.</p></div>
        \\  </div>
        \\</body></html>
    ,
        &doc,
    );

    var sheet = css.Stylesheet.init();
    sheet.parseAppend(
        \\.row { display: flex; flex-direction: row; gap: 16px; padding: 12px; }
        \\.card { padding: 10px; border: 1px solid #cbd5e1; }
    );

    var styles: css.StyleTree = undefined;
    css.computeStyles(&doc, &sheet, &styles);

    var layout: LayoutTree = undefined;
    computeLayout(&doc, &styles, .{ .width = 400, .height = 240, .scroll_y = 0 }, &layout);

    try std.testing.expect(layout.box_count >= 4);
    try std.testing.expect(layout.run_count >= 3); // prose wrapped onto multiple lines!

    // Verify two flex cards sit side-by-side (second card x > first card right).
    var cards: [4]LayoutBox = undefined;
    var card_n: usize = 0;
    var i: u16 = 0;
    while (i < layout.box_count) : (i += 1) {
        if (doc.hasClass(layout.boxes[i].node_id, "card")) {
            cards[card_n] = layout.boxes[i];
            card_n += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 2), card_n);
    try std.testing.expect(cards[1].border_rect.x >= cards[0].border_rect.right() + 15.0);

    // Hit test finds interactive link inside first card.
    const hit = layout.hitTestInteractive(cards[0].content_rect.x + 8, cards[0].content_rect.y + 8);
    try std.testing.expect(hit != null);
    try std.testing.expectEqual(html.Tag.a, doc.nodes[hit.?.node_id].tag);
}

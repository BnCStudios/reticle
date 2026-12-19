const std = @import("std");
const assert = std.debug.assert;
const burin = @import("burin");
const html = @import("html.zig");
const css = @import("css.zig");
const layout = @import("layout.zig");
const url = @import("url.zig");

pub const max_commands: usize = 4096;
pub const max_burin_instances: usize = 4096;
pub const max_clip_depth: usize = 32;
pub const max_semantic_nodes: usize = 256;
pub const max_label_bytes: usize = 128;
pub const max_fb_width: u32 = 1920;
pub const max_fb_height: u32 = 1080;

pub const CommandKind = enum(u8) {
    rect_fill,
    border,
    clip_push,
    clip_pop,
    text_run,
    image_placeholder,
};

pub const PaintCommand = struct {
    kind: CommandKind,
    rect: layout.Rect = .{},
    color: css.Color = css.Color.transparent,
    border_width: f32 = 0,
    border_radius: f32 = 0,
    run_index: u16 = 0,
    node_id: u16 = html.null_node,
    z_order: u32 = 0,
};

pub const DisplayList = struct {
    viewport: layout.Viewport = .{},
    clear_color: css.Color = css.Color.white,
    commands: [max_commands]PaintCommand = undefined,
    command_count: usize = 0,
    burin_instances: [max_burin_instances]burin.instance.Instance = undefined,
    burin_instance_count: usize = 0,
    digest: [32]u8 = @splat(0),

    pub fn reset(self: *DisplayList, viewport: layout.Viewport) void {
        self.viewport = viewport;
        self.clear_color = css.Color.white;
        self.command_count = 0;
        self.burin_instance_count = 0;
        self.digest = @splat(0);
    }

    pub fn pushCommand(self: *DisplayList, cmd: PaintCommand) void {
        if (self.command_count < max_commands) {
            self.commands[self.command_count] = cmd;
            self.command_count += 1;
        }
    }

    pub fn pushBurin(self: *DisplayList, inst: burin.instance.Instance) void {
        if (self.burin_instance_count < max_burin_instances) {
            self.burin_instances[self.burin_instance_count] = inst;
            self.burin_instance_count += 1;
        }
    }

    pub fn burinSlice(self: *const DisplayList) []const burin.instance.Instance {
        return self.burin_instances[0..self.burin_instance_count];
    }

    pub fn writeBurinSvg(self: *const DisplayList, writer: anytype) !void {
        const bg: burin.theme.Color = self.clear_color.toRgbaF32();
        try burin.svg_export.writeSvg(
            writer,
            @intFromFloat(self.viewport.width),
            @intFromFloat(self.viewport.height),
            bg,
            self.burinSlice(),
        );
    }
};

pub const SemanticRole = enum(u8) {
    heading,
    link,
    button,
    input,
    image,
    landmark,
    paragraph,
};

pub const SemanticNode = struct {
    action_id: u16 = 0,
    node_id: u16 = html.null_node,
    role: SemanticRole = .paragraph,
    label_buf: [max_label_bytes]u8 = @splat(0),
    label_len: u8 = 0,
    href_buf: [url.max_path_bytes]u8 = @splat(0),
    href_len: u16 = 0,
    viewport_rect: layout.Rect = .{},
    interactive: bool = false,

    pub fn label(self: *const SemanticNode) []const u8 {
        return self.label_buf[0..self.label_len];
    }

    pub fn href(self: *const SemanticNode) []const u8 {
        return self.href_buf[0..self.href_len];
    }
};

pub const SemanticFrame = struct {
    title_buf: [html.max_title_bytes]u8 = @splat(0),
    title_len: usize = 0,
    base_path_buf: [url.max_path_bytes]u8 = @splat(0),
    base_path_len: usize = 0,
    viewport: layout.Viewport = .{},
    content_height: f32 = 0,
    nodes: [max_semantic_nodes]SemanticNode = undefined,
    node_count: usize = 0,
    action_count: u16 = 0,
    digest: [32]u8 = @splat(0),

    pub fn title(self: *const SemanticFrame) []const u8 {
        return self.title_buf[0..self.title_len];
    }

    pub fn basePath(self: *const SemanticFrame) []const u8 {
        return self.base_path_buf[0..self.base_path_len];
    }

    pub fn actionAt(self: *const SemanticFrame, x: f32, y: f32) ?*const SemanticNode {
        var i: usize = self.node_count;
        while (i > 0) {
            i -= 1;
            const n = &self.nodes[i];
            if (n.interactive and n.viewport_rect.contains(x, y)) return n;
        }
        return null;
    }

    pub fn findAction(self: *const SemanticFrame, action_id: u16) ?*const SemanticNode {
        if (action_id == 0) return null;
        var i: usize = 0;
        while (i < self.node_count) : (i += 1) {
            if (self.nodes[i].action_id == action_id) return &self.nodes[i];
        }
        return null;
    }
};

pub const FrameBuffer = struct {
    width: u32,
    height: u32,
    rgba: []u8,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32) !FrameBuffer {
        assert(width > 0 and width <= max_fb_width);
        assert(height > 0 and height <= max_fb_height);
        const total = @as(usize, width) * @as(usize, height) * 4;
        const rgba = try allocator.alloc(u8, total);
        @memset(rgba, 255);
        return .{
            .width = width,
            .height = height,
            .rgba = rgba,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *FrameBuffer) void {
        self.allocator.free(self.rgba);
        self.rgba = &.{};
    }

    pub fn clear(self: *FrameBuffer, color: css.Color) void {
        var i: usize = 0;
        while (i < self.rgba.len) : (i += 4) {
            self.rgba[i + 0] = color.r;
            self.rgba[i + 1] = color.g;
            self.rgba[i + 2] = color.b;
            self.rgba[i + 3] = color.a;
        }
    }

    pub fn pixelAt(self: *const FrameBuffer, x: u32, y: u32) css.Color {
        assert(x < self.width and y < self.height);
        const off = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return .{
            .r = self.rgba[off + 0],
            .g = self.rgba[off + 1],
            .b = self.rgba[off + 2],
            .a = self.rgba[off + 3],
        };
    }

    pub fn pixelDigest(self: *const FrameBuffer) [32]u8 {
        var out: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(self.rgba, &out, .{});
        return out;
    }

    pub fn writePpm(self: *const FrameBuffer, writer: anytype) !void {
        try writer.print("P6\n{d} {d}\n255\n", .{ self.width, self.height });
        var rgb_row: [max_fb_width * 3]u8 = undefined;
        const row_bytes = @as(usize, self.width) * 3;
        var y: u32 = 0;
        while (y < self.height) : (y += 1) {
            var x: u32 = 0;
            while (x < self.width) : (x += 1) {
                const src = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
                const dst = @as(usize, x) * 3;
                rgb_row[dst + 0] = self.rgba[src + 0];
                rgb_row[dst + 1] = self.rgba[src + 1];
                rgb_row[dst + 2] = self.rgba[src + 2];
            }
            try writer.writeAll(rgb_row[0..row_bytes]);
        }
    }

    fn blendPixel(self: *FrameBuffer, x: i32, y: i32, c: css.Color, clip: layout.Rect) void {
        if (c.a == 0) return;
        const fx: f32 = @floatFromInt(x);
        const fy: f32 = @floatFromInt(y);
        if (fx < clip.x or fx >= clip.right() or fy < clip.y or fy >= clip.bottom()) return;
        if (x < 0 or y < 0 or x >= @as(i32, @intCast(self.width)) or y >= @as(i32, @intCast(self.height))) return;

        const off = (@as(usize, @intCast(y)) * @as(usize, self.width) + @as(usize, @intCast(x))) * 4;
        if (c.a == 255) {
            self.rgba[off + 0] = c.r;
            self.rgba[off + 1] = c.g;
            self.rgba[off + 2] = c.b;
            self.rgba[off + 3] = 255;
            return;
        }
        const a: u16 = c.a;
        const inv: u16 = 255 - a;
        self.rgba[off + 0] = @intCast((@as(u16, c.r) * a + @as(u16, self.rgba[off + 0]) * inv) / 255);
        self.rgba[off + 1] = @intCast((@as(u16, c.g) * a + @as(u16, self.rgba[off + 1]) * inv) / 255);
        self.rgba[off + 2] = @intCast((@as(u16, c.b) * a + @as(u16, self.rgba[off + 2]) * inv) / 255);
        self.rgba[off + 3] = 255;
    }

    fn fillRect(self: *FrameBuffer, rect: layout.Rect, c: css.Color, clip: layout.Rect) void {
        if (c.a == 0) return;
        const vis = rect.intersect(clip);
        if (vis.isEmpty()) return;
        const x0: i32 = @max(0, @as(i32, @intFromFloat(@floor(vis.x))));
        const y0: i32 = @max(0, @as(i32, @intFromFloat(@floor(vis.y))));
        const x1: i32 = @min(@as(i32, @intCast(self.width)), @as(i32, @intFromFloat(@ceil(vis.right()))));
        const y1: i32 = @min(@as(i32, @intCast(self.height)), @as(i32, @intFromFloat(@ceil(vis.bottom()))));
        var y = y0;
        while (y < y1) : (y += 1) {
            var x = x0;
            while (x < x1) : (x += 1) {
                self.blendPixel(x, y, c, clip);
            }
        }
    }

    fn strokeBorder(self: *FrameBuffer, rect: layout.Rect, width: f32, c: css.Color, clip: layout.Rect) void {
        if (width <= 0 or c.a == 0) return;
        const bw = @min(width, @min(rect.width * 0.5, rect.height * 0.5));
        self.fillRect(.{ .x = rect.x, .y = rect.y, .width = rect.width, .height = bw }, c, clip);
        self.fillRect(.{ .x = rect.x, .y = rect.bottom() - bw, .width = rect.width, .height = bw }, c, clip);
        self.fillRect(.{ .x = rect.x, .y = rect.y, .width = bw, .height = rect.height }, c, clip);
        self.fillRect(.{ .x = rect.right() - bw, .y = rect.y, .width = bw, .height = rect.height }, c, clip);
    }

    fn drawImagePlaceholder(self: *FrameBuffer, rect: layout.Rect, c: css.Color, clip: layout.Rect) void {
        self.fillRect(rect, if (c.isTransparent()) .{ .r = 226, .g = 232, .b = 240, .a = 255 } else c, clip);
        const stroke: css.Color = .{ .r = 100, .g = 116, .b = 139, .a = 255 };
        self.strokeBorder(rect, 1, stroke, clip);
        // Diagonal cross inside placeholder box.
        const steps: usize = @intFromFloat(@max(rect.width, rect.height));
        if (steps == 0) return;
        var s: usize = 0;
        while (s < steps) : (s += 1) {
            const t = @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(steps));
            const px1: i32 = @intFromFloat(rect.x + t * rect.width);
            const py1: i32 = @intFromFloat(rect.y + t * rect.height);
            const px2: i32 = @intFromFloat(rect.right() - t * rect.width);
            self.blendPixel(px1, py1, stroke, clip);
            self.blendPixel(px2, py1, stroke, clip);
        }
    }

    fn drawTextRun(self: *FrameBuffer, txt: []const u8, run: *const layout.TextRun, scroll_y: f32, clip: layout.Rect) void {
        const scale: i32 = @intCast(layout.glyphScale(run.font_size));
        const base_y: i32 = @intFromFloat(@round(run.y - scroll_y));
        const bold = run.font_weight == .bold;
        var cur_x: i32 = @intFromFloat(@round(run.x));

        for (txt) |ch| {
            const bitmap = glyph5x7(ch);
            var row: usize = 0;
            while (row < 7) : (row += 1) {
                const bits = bitmap[row];
                var col: usize = 0;
                while (col < 5) : (col += 1) {
                    if ((bits & (@as(u8, 1) << @intCast(4 - col))) != 0) {
                        var dy: i32 = 0;
                        while (dy < scale) : (dy += 1) {
                            var dx: i32 = 0;
                            while (dx < scale) : (dx += 1) {
                                const px = cur_x + @as(i32, @intCast(col)) * scale + dx;
                                const py = base_y + @as(i32, @intCast(row)) * scale + dy;
                                self.blendPixel(px, py, run.color, clip);
                                if (bold) self.blendPixel(px + 1, py, run.color, clip);
                            }
                        }
                    }
                }
            }
            cur_x += scale * 6;
        }
    }
};

pub fn buildDisplayList(
    doc: *const html.Document,
    styles: *const css.StyleTree,
    tree: *const layout.LayoutTree,
    out: *DisplayList,
) void {
    out.reset(tree.viewport);
    const vp_rect: layout.Rect = .{ .x = 0, .y = 0, .width = tree.viewport.width, .height = tree.viewport.height };

    if (tree.box_count > 0) {
        const root_style = styles.get(tree.boxes[0].node_id);
        if (!root_style.background_color.isTransparent()) {
            out.clear_color = root_style.background_color;
        }
    }

    // Iterative pre-order walk of layout boxes for exact clip push/pop pairing.
    const Visit = struct {
        box_id: u16,
        closing: bool,
    };
    var stack: [layout.max_boxes * 2]Visit = undefined;
    var sp: usize = 0;
    if (tree.box_count > 0) {
        stack[sp] = .{ .box_id = 0, .closing = false };
        sp += 1;
    }

    var z_counter: u32 = 1;
    while (sp > 0) {
        sp -= 1;
        const v = stack[sp];
        const box = &tree.boxes[v.box_id];
        if (v.closing) {
            if (box.clips_overflow) {
                out.pushCommand(.{ .kind = .clip_pop, .node_id = box.node_id, .z_order = z_counter });
                z_counter += 1;
            }
            continue;
        }

        const style = styles.get(box.node_id);
        var vp_box = box.border_rect;
        vp_box.y -= tree.viewport.scroll_y;
        const visible = vp_box.intersect(vp_rect);

        if (!visible.isEmpty()) {
            if (box.is_image) {
                out.pushCommand(.{
                    .kind = .image_placeholder,
                    .rect = vp_box,
                    .color = style.background_color,
                    .border_width = 1,
                    .node_id = box.node_id,
                    .z_order = z_counter,
                });
                out.pushBurin(.{
                    .rect = .{ vp_box.x, vp_box.y, vp_box.width, vp_box.height },
                    .radii = .{ style.border_radius, style.border_radius, style.border_radius, style.border_radius },
                    .fill_rgba = style.background_color.toRgbaF32(),
                    .border_rgba = (css.Color{ .r = 100, .g = 116, .b = 139, .a = 255 }).toRgbaF32(),
                    .border_width = 1,
                    .kind = @backingInt(burin.instance.Kind.rect),
                    .node_id = box.node_id,
                    .z_order = z_counter,
                });
                z_counter += 1;
            } else {
                if (!style.background_color.isTransparent()) {
                    out.pushCommand(.{
                        .kind = .rect_fill,
                        .rect = vp_box,
                        .color = style.background_color,
                        .border_radius = style.border_radius,
                        .node_id = box.node_id,
                        .z_order = z_counter,
                    });
                    out.pushBurin(.{
                        .rect = .{ vp_box.x, vp_box.y, vp_box.width, vp_box.height },
                        .radii = .{ style.border_radius, style.border_radius, style.border_radius, style.border_radius },
                        .fill_rgba = style.background_color.toRgbaF32(),
                        .border_rgba = if (style.border_width > 0) style.border_color.toRgbaF32() else .{ 0, 0, 0, 0 },
                        .border_width = style.border_width,
                        .kind = @backingInt(burin.instance.Kind.rect),
                        .node_id = box.node_id,
                        .z_order = z_counter,
                    });
                    z_counter += 1;
                }
                if (style.border_width > 0 and !style.border_color.isTransparent()) {
                    out.pushCommand(.{
                        .kind = .border,
                        .rect = vp_box,
                        .color = style.border_color,
                        .border_width = style.border_width,
                        .border_radius = style.border_radius,
                        .node_id = box.node_id,
                        .z_order = z_counter,
                    });
                    if (style.background_color.isTransparent()) {
                        out.pushBurin(.{
                            .rect = .{ vp_box.x, vp_box.y, vp_box.width, vp_box.height },
                            .radii = .{ style.border_radius, style.border_radius, style.border_radius, style.border_radius },
                            .fill_rgba = .{ 0, 0, 0, 0 },
                            .border_rgba = style.border_color.toRgbaF32(),
                            .border_width = style.border_width,
                            .kind = @backingInt(burin.instance.Kind.rect),
                            .node_id = box.node_id,
                            .z_order = z_counter,
                        });
                    }
                    z_counter += 1;
                }
            }
        }

        if (box.clips_overflow) {
            var clip_vp = box.clip_rect;
            clip_vp.y -= tree.viewport.scroll_y;
            out.pushCommand(.{
                .kind = .clip_push,
                .rect = clip_vp.intersect(vp_rect),
                .node_id = box.node_id,
                .z_order = z_counter,
            });
            z_counter += 1;
            if (sp < stack.len) {
                stack[sp] = .{ .box_id = v.box_id, .closing = true };
                sp += 1;
            }
        }

        // Emit text runs owned directly by this box.
        var r: u16 = 0;
        while (r < tree.run_count) : (r += 1) {
            if (tree.runs[r].owner_box != v.box_id) continue;
            const run = &tree.runs[r];
            const run_rect: layout.Rect = .{
                .x = run.x,
                .y = run.y - tree.viewport.scroll_y,
                .width = run.width,
                .height = run.height,
            };
            if (run_rect.intersect(vp_rect).isEmpty()) continue;

            out.pushCommand(.{
                .kind = .text_run,
                .rect = run_rect,
                .color = run.color,
                .run_index = r,
                .node_id = run.node_id,
                .z_order = z_counter,
            });

            const txt = tree.runSlice(run);
            const adv = layout.charAdvance(run.font_size);
            var gx = run_rect.x;
            for (txt) |ch| {
                if (ch != ' ') {
                    out.pushBurin(.{
                        .rect = .{ gx, run_rect.y, adv, run_rect.height },
                        .fill_rgba = run.color.toRgbaF32(),
                        .kind = @backingInt(burin.instance.Kind.glyph),
                        .flags = burin.instance.Instance.packGlyphCodepoint(ch),
                        .node_id = run.node_id,
                        .z_order = z_counter,
                    });
                }
                gx += adv;
            }
            z_counter += 1;
        }

        // Push children in reverse order so first_child is popped first.
        var children: [layout.max_boxes]u16 = undefined;
        var child_n: usize = 0;
        var ch = box.first_child;
        while (ch != layout.null_box) : (ch = tree.boxes[ch].next_sibling) {
            if (child_n < children.len) {
                children[child_n] = ch;
                child_n += 1;
            }
        }
        while (child_n > 0) {
            child_n -= 1;
            if (sp < stack.len) {
                stack[sp] = .{ .box_id = children[child_n], .closing = false };
                sp += 1;
            }
        }
    }

    _ = doc;
    out.digest = computeDisplayListDigest(out);
}

pub fn rasterize(
    tree: *const layout.LayoutTree,
    list: *const DisplayList,
    fb: *FrameBuffer,
) void {
    fb.clear(list.clear_color);

    var clip_stack: [max_clip_depth]layout.Rect = undefined;
    var clip_depth: usize = 1;
    clip_stack[0] = .{
        .x = 0,
        .y = 0,
        .width = @floatFromInt(fb.width),
        .height = @floatFromInt(fb.height),
    };

    var i: usize = 0;
    while (i < list.command_count) : (i += 1) {
        const cmd = &list.commands[i];
        const cur_clip = clip_stack[clip_depth - 1];
        switch (cmd.kind) {
            .clip_push => {
                if (clip_depth < max_clip_depth) {
                    clip_stack[clip_depth] = cur_clip.intersect(cmd.rect);
                    clip_depth += 1;
                }
            },
            .clip_pop => {
                if (clip_depth > 1) clip_depth -= 1;
            },
            .rect_fill => {
                fb.fillRect(cmd.rect, cmd.color, cur_clip);
            },
            .border => {
                fb.strokeBorder(cmd.rect, cmd.border_width, cmd.color, cur_clip);
            },
            .image_placeholder => {
                fb.drawImagePlaceholder(cmd.rect, cmd.color, cur_clip);
            },
            .text_run => {
                if (cmd.run_index < tree.run_count) {
                    const run = &tree.runs[cmd.run_index];
                    const txt = tree.runSlice(run);
                    fb.drawTextRun(txt, run, tree.viewport.scroll_y, cur_clip);
                }
            },
        }
    }
}

pub fn buildSemanticFrame(
    doc: *const html.Document,
    tree: *const layout.LayoutTree,
    base_path: []const u8,
    out: *SemanticFrame,
) void {
    out.* = .{
        .viewport = tree.viewport,
        .content_height = tree.content_height,
    };
    const t = doc.title();
    @memcpy(out.title_buf[0..t.len], t);
    out.title_len = t.len;

    const bp = base_path[0..@min(base_path.len, url.max_path_bytes)];
    @memcpy(out.base_path_buf[0..bp.len], bp);
    out.base_path_len = bp.len;

    var i: u16 = 0;
    while (i < tree.hit_box_count) : (i += 1) {
        if (out.node_count >= max_semantic_nodes) break;
        const hb = tree.hit_boxes[i];
        const tag = doc.nodes[hb.node_id].tag;
        const role: SemanticRole = switch (tag) {
            .h1, .h2, .h3, .h4 => .heading,
            .a => .link,
            .button => .button,
            .input => .input,
            .img => .image,
            .nav, .header, .main, .aside, .footer => .landmark,
            .p => .paragraph,
            else => continue,
        };

        var node: SemanticNode = .{
            .node_id = hb.node_id,
            .role = role,
            .viewport_rect = hb.viewport_rect,
            .interactive = hb.interactive,
        };
        if (hb.interactive) {
            out.action_count += 1;
            node.action_id = out.action_count;
        }

        // Extract concise label from text descendants or attributes.
        var label_tmp: [max_label_bytes]u8 = @splat(0);
        const label_len = collectLabel(doc, hb.node_id, &label_tmp);
        @memcpy(node.label_buf[0..label_len], label_tmp[0..label_len]);
        node.label_len = @intCast(label_len);

        // Resolve link/form action target relative to base_path.
        if (tag == .a) {
            if (doc.getAttr(hb.node_id, "href")) |raw_href| {
                if (url.resolvePath(base_path, raw_href, &node.href_buf)) |resolved| {
                    node.href_len = @intCast(resolved.len);
                } else |_| {}
            }
        } else if (tag == .button) {
            if (findAncestorFormAction(doc, hb.node_id)) |raw_action| {
                if (url.resolvePath(base_path, raw_action, &node.href_buf)) |resolved| {
                    node.href_len = @intCast(resolved.len);
                } else |_| {}
            }
        }

        out.nodes[out.node_count] = node;
        out.node_count += 1;
    }

    var h = std.crypto.hash.sha2.Sha256.init(.{});
    h.update(out.title());
    h.update(out.basePath());
    var k: usize = 0;
    while (k < out.node_count) : (k += 1) {
        const n = &out.nodes[k];
        h.update(&.{@backingInt(n.role)});
        h.update(n.label());
        h.update(n.href());
        h.update(std.mem.asBytes(&n.viewport_rect));
    }
    h.final(&out.digest);
}

fn findAncestorFormAction(doc: *const html.Document, start_node: u16) ?[]const u8 {
    var cur = doc.nodes[start_node].parent;
    while (cur != html.null_node) : (cur = doc.nodes[cur].parent) {
        if (doc.nodes[cur].kind == .element and doc.nodes[cur].tag == .form) {
            return doc.getAttr(cur, "action");
        }
    }
    return null;
}

fn collectLabel(doc: *const html.Document, node_id: u16, out: *[max_label_bytes]u8) usize {
    const tag = doc.nodes[node_id].tag;
    if (tag == .img) {
        const alt = doc.getAttr(node_id, "alt") orelse "image";
        const n = @min(alt.len, out.len);
        @memcpy(out[0..n], alt[0..n]);
        return n;
    }
    if (tag == .input) {
        const txt = doc.getAttr(node_id, "value") orelse doc.getAttr(node_id, "placeholder") orelse doc.getAttr(node_id, "name") orelse "input";
        const n = @min(txt.len, out.len);
        @memcpy(out[0..n], txt[0..n]);
        return n;
    }

    var stack: [64]u16 = undefined;
    var sp: usize = 0;
    stack[sp] = node_id;
    sp += 1;
    var len: usize = 0;

    while (sp > 0 and len < out.len) {
        sp -= 1;
        const cur = stack[sp];
        if (doc.nodes[cur].kind == .text) {
            const raw = std.mem.trim(u8, doc.nodeText(cur), " \t\r\n");
            if (raw.len > 0) {
                if (len > 0 and len < out.len) {
                    out[len] = ' ';
                    len += 1;
                }
                const n = @min(raw.len, out.len - len);
                @memcpy(out[len .. len + n], raw[0..n]);
                len += n;
            }
            continue;
        }
        var kids: [32]u16 = undefined;
        var kn: usize = 0;
        var c = doc.nodes[cur].first_child;
        while (c != html.null_node) : (c = doc.nodes[c].next_sibling) {
            if (kn < kids.len) {
                kids[kn] = c;
                kn += 1;
            }
        }
        while (kn > 0) {
            kn -= 1;
            if (sp < stack.len) {
                stack[sp] = kids[kn];
                sp += 1;
            }
        }
    }
    return len;
}

fn computeDisplayListDigest(list: *const DisplayList) [32]u8 {
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    var i: usize = 0;
    while (i < list.command_count) : (i += 1) {
        const c = &list.commands[i];
        h.update(&.{@backingInt(c.kind)});
        h.update(std.mem.asBytes(&c.rect));
        h.update(&.{ c.color.r, c.color.g, c.color.b, c.color.a });
        h.update(std.mem.asBytes(&c.z_order));
    }
    var out: [32]u8 = undefined;
    h.final(&out);
    return out;
}

// Compact 5x7 ASCII bitmap font (32..126).
fn glyph5x7(ch: u8) [7]u8 {
    const c = if (ch >= 32 and ch <= 126) std.ascii.toUpper(ch) else '?';
    return switch (c) {
        ' ' => .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 },
        '!' => .{ 0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04 },
        '"' => .{ 0x0a, 0x0a, 0x00, 0x00, 0x00, 0x00, 0x00 },
        '#' => .{ 0x0a, 0x1f, 0x0a, 0x0a, 0x1f, 0x0a, 0x00 },
        '&' => .{ 0x0c, 0x12, 0x14, 0x08, 0x15, 0x12, 0x0d },
        '\'' => .{ 0x04, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00 },
        '(' => .{ 0x02, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02 },
        ')' => .{ 0x08, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08 },
        '+' => .{ 0x00, 0x04, 0x04, 0x1f, 0x04, 0x04, 0x00 },
        ',' => .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x08 },
        '-' => .{ 0x00, 0x00, 0x00, 0x1f, 0x00, 0x00, 0x00 },
        '.' => .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x0c, 0x0c },
        '/' => .{ 0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10 },
        ':' => .{ 0x00, 0x0c, 0x0c, 0x00, 0x0c, 0x0c, 0x00 },
        '=' => .{ 0x00, 0x00, 0x1f, 0x00, 0x1f, 0x00, 0x00 },
        '?' => .{ 0x0e, 0x11, 0x02, 0x04, 0x04, 0x00, 0x04 },
        '0' => .{ 0x0e, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0e },
        '1' => .{ 0x04, 0x0c, 0x04, 0x04, 0x04, 0x04, 0x0e },
        '2' => .{ 0x0e, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1f },
        '3' => .{ 0x1e, 0x01, 0x01, 0x0e, 0x01, 0x01, 0x1e },
        '4' => .{ 0x02, 0x06, 0x0a, 0x12, 0x1f, 0x02, 0x02 },
        '5' => .{ 0x1f, 0x10, 0x1e, 0x01, 0x01, 0x11, 0x0e },
        '6' => .{ 0x06, 0x08, 0x10, 0x1e, 0x11, 0x11, 0x0e },
        '7' => .{ 0x1f, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08 },
        '8' => .{ 0x0e, 0x11, 0x11, 0x0e, 0x11, 0x11, 0x0e },
        '9' => .{ 0x0e, 0x11, 0x11, 0x0f, 0x01, 0x02, 0x0c },
        'A' => .{ 0x0e, 0x11, 0x11, 0x1f, 0x11, 0x11, 0x11 },
        'B' => .{ 0x1e, 0x11, 0x11, 0x1e, 0x11, 0x11, 0x1e },
        'C' => .{ 0x0e, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0e },
        'D' => .{ 0x1c, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1c },
        'E' => .{ 0x1f, 0x10, 0x10, 0x1e, 0x10, 0x10, 0x1f },
        'F' => .{ 0x1f, 0x10, 0x10, 0x1e, 0x10, 0x10, 0x10 },
        'G' => .{ 0x0e, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0f },
        'H' => .{ 0x11, 0x11, 0x11, 0x1f, 0x11, 0x11, 0x11 },
        'I' => .{ 0x0e, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0e },
        'J' => .{ 0x07, 0x02, 0x02, 0x02, 0x12, 0x12, 0x0c },
        'K' => .{ 0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11 },
        'L' => .{ 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1f },
        'M' => .{ 0x11, 0x1b, 0x15, 0x15, 0x11, 0x11, 0x11 },
        'N' => .{ 0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11 },
        'O' => .{ 0x0e, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0e },
        'P' => .{ 0x1e, 0x11, 0x11, 0x1e, 0x10, 0x10, 0x10 },
        'Q' => .{ 0x0e, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0d },
        'R' => .{ 0x1e, 0x11, 0x11, 0x1e, 0x14, 0x12, 0x11 },
        'S' => .{ 0x0f, 0x10, 0x10, 0x0e, 0x01, 0x01, 0x1e },
        'T' => .{ 0x1f, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04 },
        'U' => .{ 0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0e },
        'V' => .{ 0x11, 0x11, 0x11, 0x11, 0x11, 0x0a, 0x04 },
        'W' => .{ 0x11, 0x11, 0x11, 0x15, 0x15, 0x1b, 0x11 },
        'X' => .{ 0x11, 0x11, 0x0a, 0x04, 0x0a, 0x11, 0x11 },
        'Y' => .{ 0x11, 0x11, 0x0a, 0x04, 0x04, 0x04, 0x04 },
        'Z' => .{ 0x1f, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1f },
        '_' => .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1f },
        else => .{ 0x0e, 0x11, 0x02, 0x04, 0x04, 0x00, 0x04 },
    };
}

test "paint builds deterministic burin display list framebuffer ppm and semantic frame" {
    var doc: html.Document = undefined;
    html.parse(
        "<html><head><title>Demo</title></head><body><div class=\"box\"><h1>Hello</h1><a href=\"next.html\">Go</a><img alt=\"Logo\"></div></body></html>",
        &doc,
    );
    var sheet = css.Stylesheet.init();
    sheet.parseAppend(".box { background-color: #f1f5f9; border: 2px solid #0f172a; padding: 12px; }");
    var styles: css.StyleTree = undefined;
    css.computeStyles(&doc, &sheet, &styles);

    var tree: layout.LayoutTree = undefined;
    layout.computeLayout(&doc, &styles, .{ .width = 320, .height = 220, .scroll_y = 0 }, &tree);

    var list: DisplayList = undefined;
    buildDisplayList(&doc, &styles, &tree, &list);
    try std.testing.expect(list.command_count > 0);
    try std.testing.expect(list.burin_instance_count > 0);

    var fb = try FrameBuffer.init(std.testing.allocator, 320, 220);
    defer fb.deinit();
    rasterize(&tree, &list, &fb);
    const d1 = fb.pixelDigest();

    // Determinism check: second rasterization produces identical SHA-256 digest.
    var fb2 = try FrameBuffer.init(std.testing.allocator, 320, 220);
    defer fb2.deinit();
    rasterize(&tree, &list, &fb2);
    try std.testing.expectEqualSlices(u8, &d1, &fb2.pixelDigest());

    var sem: SemanticFrame = undefined;
    buildSemanticFrame(&doc, &tree, "/docs/index.html", &sem);
    try std.testing.expectEqualStrings("Demo", sem.title());
    try std.testing.expectEqual(@as(u16, 1), sem.action_count);
    const act = sem.findAction(1).?;
    try std.testing.expectEqualStrings("/docs/next.html", act.href());
    try std.testing.expectEqualStrings("Go", act.label());

    // PPM export header verification.
    var ppm_out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer ppm_out.deinit();
    try fb.writePpm(&ppm_out.writer);
    try std.testing.expect(std.mem.startsWith(u8, ppm_out.written(), "P6\n320 220\n255\n"));
}

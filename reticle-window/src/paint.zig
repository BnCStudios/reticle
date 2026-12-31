//! Paints a page larger or smaller than it is laid out, with marks on what was found in it.
const std = @import("std");
const engine_mod = @import("engine");
const layout = @import("layout");
const render = @import("render");
const gate = @import("gate.zig");
const view = @import("view.zig");

/// Over a text of the page.
pub const Mark = struct {
    /// Which command of the render list paints the text.
    command: usize,
    rect: layout.Rect,
    is_current: bool = false,
};

const mark_color: layout.Color = .{ .r = 255, .g = 214, .b = 0, .a = 110 };
const current_color: layout.Color = .{ .r = 255, .g = 120, .b = 0, .a = 150 };

/// The page in `size` pixels, `factor` of them for one of CSS, as top-down BGRA that the caller frees.
/// `marks` belong to the layout as it is now, in the order of their commands.
pub fn paint(gpa: std.mem.Allocator, engine: *engine_mod.BrowserEngine, size: view.Size, factor: f32, marks: []const Mark) ![]gate.Pixel {
    const options = &engine.state.options;
    const is_plain = factor == 1 and marks.len == 0 and size.width == options.viewport_width and size.height == options.viewport_height;
    const bytes = if (is_plain) try engine.renderRgba(gpa) else try scaled(gpa, engine, size, factor, marks);
    const pixels: []gate.Pixel = @alignCast(std.mem.bytesAsSlice(gate.Pixel, bytes));
    for (pixels) |*pixel| std.mem.swap(u8, &pixel[0], &pixel[2]);
    return pixels;
}

fn scaled(gpa: std.mem.Allocator, engine: *engine_mod.BrowserEngine, size: view.Size, factor: f32, marks: []const Mark) ![]u8 {
    // The engine counts what the images of one painting take. A painting of one pixel begins a new count.
    gpa.free(try engine.renderPng(.{ .allocator = gpa, .clip = @as(?render.picture.Part, .{ .x = 0, .y = 0, .width = 1, .height = 1 }), .beyond_viewport = false }));
    const page = try engine.ensureLayout();
    var enlarger: Enlarger = .{ .gpa = gpa, .page = page, .factor = factor, .size = .{ .x = 0, .y = 0, .w = @floatFromInt(size.width), .h = @floatFromInt(size.height) } };
    const extras = page.node_extras.items.len;
    const shadows = page.shadows.items.len;
    const gradients = page.gradients.items.len;
    defer {
        page.node_extras.shrinkRetainingCapacity(extras);
        page.shadows.shrinkRetainingCapacity(shadows);
        page.gradients.shrinkRetainingCapacity(gradients);
        enlarger.commands.deinit(gpa);
        enlarger.larger.deinit(gpa);
    }
    const list = &page.render_list.commands;
    try enlarger.commands.ensureTotalCapacity(gpa, list.items.len + marks.len);
    var next: usize = 0;
    for (list.items, 0..) |command, i| {
        try enlarger.add(command);
        while (next < marks.len and marks[next].command == i) : (next += 1) try enlarger.add(.{
            .kind = .fill_rect,
            .rect = marks[next].rect,
            .color = if (marks[next].is_current) current_color else mark_color,
        });
    }
    try enlarger.setScaled(false);
    var buffer: render.Framebuffer = try .uninitialized(gpa, size.width, size.height);
    errdefer buffer.deinit();
    std.mem.swap(Commands, list, &enlarger.commands);
    defer std.mem.swap(Commands, list, &enlarger.commands);
    try render.rasterize(page, &buffer, engine.state.options.background);
    return buffer.pixels;
}

const Commands = std.ArrayList(render.RenderCommand);

/// Makes the commands that paint a page `factor` times as large.
///
/// Under a transform the renderer computes every pixel of a box on its own, and all that is inside a clip as
/// well. Boxes are therefore made larger here and painted as they are. Text stays under a transform, which costs
/// it nothing, so that its lines stay as they were laid out.
const Enlarger = struct {
    gpa: std.mem.Allocator,
    /// Gets larger copies of what its boxes look like, behind what it has.
    page: *render.PageContext,
    factor: f32,
    /// The picture.
    size: layout.Rect,
    commands: Commands = .empty,
    /// The larger copy for a node.
    larger: std.AutoHashMapUnmanaged(layout.NodeId, layout.NodeId) = .empty,
    /// Whether the commands that come next are under the transform.
    is_scaled: bool = false,
    /// How many transforms of the page are open.
    depth: usize = 0,

    fn setScaled(self: *Enlarger, is_scaled: bool) !void {
        if (self.is_scaled == is_scaled) return;
        try self.commands.append(self.gpa, if (is_scaled) .{ .kind = .push_transform, .matrix = .scaling(self.factor, self.factor) } else .{ .kind = .pop_transform });
        self.is_scaled = is_scaled;
    }

    fn add(self: *Enlarger, command: render.RenderCommand) !void {
        var made = command;
        switch (command.kind) {
            .hit_box => return,
            .draw_text => return self.addAsItIs(command),
            .draw_image => {
                const extra = self.page.nodeExtra(command.node_id);
                if (extra) |known| if (known.object_fit != .fill or !known.corner_radii.isZero()) return self.addAsItIs(command);
                made.rect = self.rect(command.rect);
            },
            .push_transform => {
                self.depth += 1;
                // The box that it moves is larger already, so only the way it goes grows.
                made.matrix.e *= self.factor;
                made.matrix.f *= self.factor;
            },
            .pop_transform => self.depth -|= 1,
            .push_layer => for (made.filters.ops[0..made.filters.len]) |*op| switch (op.*) {
                .blur => |*radius| radius.* *= self.factor,
                .drop_shadow => |*shadow| {
                    shadow.offset_x *= self.factor;
                    shadow.offset_y *= self.factor;
                    shadow.blur_radius *= self.factor;
                },
                else => {},
            },
            .pop_layer, .pop_clip => {},
            .fill_rect, .rounded_rect, .stroke_rect, .stroke_outline, .push_clip => {
                made.rect = self.rect(command.rect);
                made.radius *= self.factor;
                made.stroke_width = self.line(command.stroke_width);
                const is_box = command.kind == .fill_rect or command.kind == .rounded_rect;
                if (self.page.nodeExtra(command.node_id)) |extra| {
                    // Its size can depend on that of the image.
                    if (is_box and extra.bg_image.image_id > 0) return self.addAsItIs(command);
                    const is_plain = extra.corner_radii.isZero() and extra.shadows.isEmpty() and extra.gradient_index == null;
                    if (is_plain and command.kind != .push_clip and command.kind != .stroke_outline and self.isOutside(made.rect)) return;
                    if (!is_plain or command.kind == .stroke_rect or command.kind == .stroke_outline)
                        made.node_id = try self.largerNode(command.node_id) orelse return self.addAsItIs(command);
                } else if (command.kind != .push_clip and command.kind != .stroke_outline and self.isOutside(made.rect)) return;
            },
        }
        try self.setScaled(false);
        try self.commands.append(self.gpa, made);
    }

    fn addAsItIs(self: *Enlarger, command: render.RenderCommand) !void {
        try self.setScaled(true);
        try self.commands.append(self.gpa, command);
    }

    fn rect(self: *const Enlarger, from: layout.Rect) layout.Rect {
        return .{ .x = from.x * self.factor, .y = from.y * self.factor, .w = from.w * self.factor, .h = from.h * self.factor };
    }

    /// Lines are whole pixels wide, as in other browsers, and none vanishes.
    fn line(self: *const Enlarger, width: f32) f32 {
        return if (width > 0) @max(1, @floor(width * self.factor + 0.01)) else width;
    }

    fn isOutside(self: *const Enlarger, box: layout.Rect) bool {
        if (self.depth > 0) return false;
        return box.x > self.size.w + 1 or box.y > self.size.h + 1 or box.x + box.w < -1 or box.y + box.h < -1;
    }

    /// Null for a look that only the transform makes larger.
    fn largerNode(self: *Enlarger, node: layout.NodeId) !?layout.NodeId {
        if (self.larger.get(node)) |known| return known;
        const page = self.page;
        var extra = page.nodeExtra(node).?.*;
        inline for (.{ "tl", "tr", "br", "bl" }) |corner| inline for (.{ "x", "y" }) |axis| {
            const radius = &@field(@field(extra.corner_radii, corner), axis);
            if (!radius.is_percent) radius.value *= self.factor;
        };
        inline for (.{ "top", "right", "bottom", "left" }) |edge| {
            const width = &@field(extra.border_widths, edge);
            width.* = self.line(width.*);
        }
        extra.outline.width = self.line(extra.outline.width);
        extra.outline.offset *= self.factor;
        if (extra.gradient_index) |index| if (page.getGradient(index)) |known| {
            switch (extra.bg_image.size) {
                .explicit => |*explicit| inline for (.{ &explicit.w, &explicit.h }) |length| switch (length.*) {
                    .px => |*px| px.* *= self.factor,
                    .auto, .pct => {},
                    else => return null,
                },
                else => {},
            }
            extra.bg_image.position.x_px *= self.factor;
            extra.bg_image.position.y_px *= self.factor;
            var gradient = known.*;
            switch (gradient) {
                inline else => |*shape| for (shape.stops[0..shape.stop_count]) |*stop| self.lengthen(&stop.pos),
            }
            if (gradient == .radial) {
                self.lengthen(&gradient.radial.pos_x);
                self.lengthen(&gradient.radial.pos_y);
                switch (gradient.radial.size) {
                    .extent => {},
                    .explicit_circle => |*radius| self.lengthen(radius),
                    .explicit_ellipse => |*radii| {
                        self.lengthen(&radii.rx);
                        self.lengthen(&radii.ry);
                    },
                }
            }
            extra.gradient_index = @intCast(page.gradients.items.len);
            try page.gradients.append(page.allocator, gradient);
        };
        const shadows = page.getShadows(extra.shadows);
        if (shadows.len > 0) {
            const start = page.shadows.items.len;
            try page.shadows.ensureUnusedCapacity(page.allocator, shadows.len);
            // The list may have moved.
            for (page.getShadows(extra.shadows)) |shadow| {
                var made = shadow;
                inline for (.{ "offset_x", "offset_y", "blur_radius", "spread_radius" }) |length| @field(made, length) *= self.factor;
                page.shadows.appendAssumeCapacity(made);
            }
            extra.shadows.start = @intCast(start);
        }
        const id: layout.NodeId = @intCast(page.node_extras.items.len);
        try page.node_extras.append(page.allocator, extra);
        try self.larger.put(self.gpa, node, id);
        return id;
    }

    /// For the lengths that a gradient has beside percentages.
    fn lengthen(self: *const Enlarger, length: anytype) void {
        if (length.* == .px) length.px *= self.factor;
    }
};

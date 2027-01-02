//! One page after the other, from the render commands that it shows.

const std = @import("std");
const layout = @import("layout");
const render = @import("render");
const box = @import("box.zig");
const content_mod = @import("content.zig");
const document_mod = @import("document.zig");
const fonts_mod = @import("fonts.zig");
const links_mod = @import("links.zig");
const pictures = @import("pictures.zig");
const plan = @import("plan.zig");
const text = @import("text.zig");

const Allocator = std.mem.Allocator;
const Affine2D = render.Affine2D;
const Rect = layout.Rect;
const RenderCommand = render.RenderCommand;
pub const Error = document_mod.Error || error{InvalidDimensions};

/// How large a picture may be that is painted for want of a better form.
const tile_size = 2048;
/// How many pixels all of them together may have.
const max_painted = 1 << 30;
const max_links = 20_000;

pub const Painter = struct {
    gpa: Allocator,
    /// Lives as long as the document.
    arena: Allocator,
    doc: *document_mod.Document,
    page: *const render.PageContext,
    places: []const plan.Place,
    /// Whether to paint what lies behind text.
    background: bool,
    fonts: ?fonts_mod.Fonts,
    /// What every page may use: fonts, and states such as opacity. Written last.
    fonts_ref: document_mod.Ref,
    states_ref: document_mod.Ref,
    /// Pictures and groups. Each has the name X with its place in this list.
    objects: std.ArrayList(document_mod.Ref) = .empty,
    /// The names in `content`.
    used: Names = .empty,
    /// The pictures of the page that the document has so far.
    images: std.AutoHashMapUnmanaged(struct { id: u32, smooth: bool }, ?usize) = .empty,
    /// The same by what they show, as each element has a picture of its own.
    pixels: std.AutoHashMapUnmanaged([32]u8, usize) = .empty,
    opacities: std.bit_set.Array(usize, 256) = .empty,
    painted: u64 = 0,
    /// Across the document. When spent, backgrounds use the pixel budget.
    tiles_left: u32 = 100_000,
    /// Whether something is missing because there was too much.
    truncated: bool = false,

    content: content_mod.Content,
    open: std.ArrayList(Open) = .empty,
    links: std.ArrayList(links_mod.Area) = .empty,
    link_count: usize = 0,
    /// What the page shows of the document.
    window: Rect = .{},
    top: f32 = 0,

    const Names = std.AutoArrayHashMapUnmanaged(usize, void);

    const Open = struct {
        command: RenderCommand,
        matrix: Affine2D,
        /// The part of the page that can be changed.
        visible: Rect,
        /// Whether the page has it yet. It does once something is painted in it.
        is_begun: bool = false,
        /// The group's pixels are already in the PDF. Walk it for links only.
        links_only: bool = false,
        /// What came before a group.
        before: std.ArrayList(u8) = .empty,
        used_before: Names = .empty,
    };

    pub fn deinit(self: *Painter) void {
        for (self.open.items) |*open| {
            open.before.deinit(self.gpa);
            open.used_before.deinit(self.gpa);
        }
        self.used.deinit(self.gpa);
        self.open.deinit(self.gpa);
        self.links.deinit(self.gpa);
        self.objects.deinit(self.gpa);
        self.content.deinit();
    }

    /// Paints what lies between `top` and `bottom` into `content` and finds the links there. A page has
    /// room for `height`.
    pub fn show(self: *Painter, top: f32, bottom: f32, width: f32, height: f32) Error!void {
        self.links.clearRetainingCapacity();
        self.used.clearRetainingCapacity();
        self.window = .{ .x = 0, .y = 0, .w = width, .h = height };
        self.top = top;
        try self.content.rect(self.window);
        try self.content.op("W n", .{});
        const commands = self.page.render_list.commands.items;
        var i: usize = 0;
        // The colour of the page is also below its last line.
        while (i < commands.len and commands[i].node_id == self.page.tree.root) : (i += 1) switch (commands[i].kind) {
            .fill_rect, .rounded_rect, .hit_box => try self.paint(pictures.moved(commands[i], 0, -top)),
            else => break,
        };
        while (i < commands.len) : (i += 1) {
            const place = self.places[i];
            const is_shown = place.isBetween(top, bottom);
            switch (commands[i].kind) {
                .pop_transform, .pop_clip, .pop_layer => try self.close(),
                .push_transform, .push_clip, .push_layer => {
                    if (!is_shown or !try self.begin(i, place.end, bottom - top)) i = place.end;
                },
                else => if (is_shown and !self.visible().isEmptyArea()) {
                    const command = pictures.moved(commands[i], 0, -top);
                    // Where a page ends early, what goes on for a whole page may fill the rest of it. What
                    // ends in that rest does so on the next page.
                    if (self.linksOnly()) {
                        try self.noteLink(command);
                        continue;
                    }
                    const is_cut = place.bottom > bottom and place.bottom < top + height;
                    if (is_cut) try self.cutAt(bottom - top);
                    try self.paint(command);
                    if (is_cut) try self.content.op("Q", .{});
                    try self.noteLink(command);
                },
            }
        }
        while (self.open.items.len > 0) try self.close();
    }

    /// Until the next `Q`, nothing below `y` is painted.
    fn cutAt(self: *Painter, y: f32) Error!void {
        try self.enter();
        const inverse = self.matrix().invert() orelse Affine2D.identity;
        try self.content.op("q", .{});
        for ([_][2]f32{ .{ 0, 0 }, .{ self.window.w, 0 }, .{ self.window.w, y }, .{ 0, y } }, 0..) |corner, i| {
            const at = inverse.apply(corner[0], corner[1]);
            try self.content.op(if (i == 0) "m" else "l", .{ at.x, at.y });
        }
        try self.content.op("h W n", .{});
    }

    pub fn matrix(self: *const Painter) Affine2D {
        return if (self.open.getLastOrNull()) |open| open.matrix else .identity;
    }

    fn visible(self: *const Painter) Area {
        return .{ .rect = if (self.open.getLastOrNull()) |open| open.visible else self.window };
    }

    const Area = struct {
        rect: Rect,

        fn isEmptyArea(self: Area) bool {
            return !(self.rect.w > 0 and self.rect.h > 0);
        }
    };

    /// False when there is nothing to do for the commands until `end`.
    fn begin(self: *Painter, index: usize, end: usize, page_end: f32) Error!bool {
        const commands = self.page.render_list.commands.items;
        const command = pictures.moved(commands[index], 0, -self.top);
        var open: Open = .{ .command = command, .matrix = self.matrix(), .visible = self.visible().rect, .links_only = self.linksOnly() };
        switch (command.kind) {
            .push_transform => {
                open.matrix = open.matrix.multiply(command.matrix);
                if (open.matrix.invert() == null) return false;
            },
            .push_clip => {
                open.visible = common(open.visible, open.matrix.transformRectBounds(render.snapToPixels(command.rect)));
            },
            else => {
                if (!(command.opacity > 0)) return false;
                if (!open.links_only and !command.filters.isEmpty()) {
                    open.visible = common(open.visible, .{ .w = self.window.w, .h = page_end });
                    if ((Area{ .rect = open.visible }).isEmptyArea()) return false;
                    const inverse = open.matrix.invert() orelse return false;
                    const group = commands[index..@min(commands.len, end + 1)];
                    // The bounding box in local coordinates can extend below
                    // the break after rotation. Clip in page coordinates too.
                    try self.cutAt(page_end);
                    if (try self.groupBounds(group)) |bounds| {
                        const local = inverse.transformRectBounds(open.visible);
                        try self.paintPixels(common(local, bounds), .{ .commands = group });
                    }
                    try self.content.op("Q", .{});
                    open.links_only = true;
                }
            },
        }
        if ((Area{ .rect = open.visible }).isEmptyArea()) return false;
        try self.open.append(self.gpa, open);
        return true;
    }

    /// In the group's coordinates the visible page may span millions of
    /// pixels. Bound the tiles by the marks inside the group before clipping.
    fn groupBounds(self: *Painter, commands: []const RenderCommand) Error!?Rect {
        var stack: std.ArrayList(Affine2D) = .empty;
        defer stack.deinit(self.gpa);
        var matrix_now: Affine2D = .identity;
        var bounds: ?Rect = null;
        for (commands) |*cmd| {
            var reach: f32 = 0;
            const extra = self.page.nodeExtra(cmd.node_id);
            switch (cmd.kind) {
                .push_transform => {
                    try stack.append(self.gpa, matrix_now);
                    matrix_now = matrix_now.multiply(cmd.matrix);
                    continue;
                },
                .pop_transform => {
                    matrix_now = stack.pop() orelse .identity;
                    continue;
                },
                .push_clip, .pop_clip, .push_layer, .pop_layer, .hit_box => continue,
                .fill_rect, .rounded_rect => if (extra) |ex| {
                    for (self.page.getShadows(ex.shadows)) |shadow| {
                        if (!shadow.inset) reach = @max(reach, plan.shadowReach(shadow) + @max(@abs(shadow.offset_x), @abs(shadow.offset_y)));
                    }
                },
                .stroke_outline => reach = if (extra) |ex| ex.outline.outerExtent() else cmd.stroke_width,
                .draw_text => {
                    reach = cmd.font.size + @abs(cmd.decoration_drop);
                    if (extra) |ex| {
                        for (self.page.getTextShadows(ex.text_shadows)) |shadow| {
                            reach = @max(reach, cmd.font.size + 2 * shadow.blur_radius + @max(@abs(shadow.offset_x), @abs(shadow.offset_y)));
                        }
                    }
                },
                .stroke_rect, .draw_image => {},
            }
            const mark = matrix_now.transformRectBounds(plan.grown(cmd.rect, reach));
            if (bounds) |old| {
                const x = @min(old.x, mark.x);
                const y = @min(old.y, mark.y);
                bounds = .{ .x = x, .y = y, .w = @max(old.x + old.w, mark.x + mark.w) - x, .h = @max(old.bottom(), mark.bottom()) - y };
            } else bounds = mark;
        }
        var rect = bounds orelse return null;
        rect.y -= self.top;
        return plan.grown(rect, @floatFromInt(filterPad(commands) + 2));
    }

    fn linksOnly(self: *const Painter) bool {
        return if (self.open.getLastOrNull()) |open| open.links_only else false;
    }

    /// Before something is painted: the transforms, clips and groups that it is in.
    fn enter(self: *Painter) Error!void {
        var first = self.open.items.len;
        while (first > 0 and !self.open.items[first - 1].is_begun) first -= 1;
        for (self.open.items[first..]) |*open| {
            open.is_begun = true;
            switch (open.command.kind) {
                .push_transform => {
                    try self.content.op("q", .{});
                    try self.content.matrix(open.command.matrix, "cm");
                },
                .push_clip => {
                    const rect = render.snapToPixels(open.command.rect);
                    var radii: render.ResolvedCornerRadii = .{};
                    if (self.page.nodeExtra(open.command.node_id)) |extra| {
                        if (!open.command.square_clip and !extra.corner_radii.isZero()) radii = extra.paddingRadii(open.command.rect);
                    }
                    radii.clampToBox(rect.w, rect.h);
                    try self.content.op("q", .{});
                    try self.content.box(rect, radii);
                    try self.content.op("W n", .{});
                },
                else => {
                    open.before = self.content.bytes;
                    open.used_before = self.used;
                    self.content.bytes = .empty;
                    self.used = .empty;
                },
            }
        }
    }

    fn close(self: *Painter) Error!void {
        var open = self.open.pop() orelse return;
        if (!open.is_begun) return;
        if (open.command.kind != .push_layer) return self.content.op("Q", .{});
        std.mem.swap(std.ArrayList(u8), &self.content.bytes, &open.before);
        std.mem.swap(Names, &self.used, &open.used_before);
        defer open.before.deinit(self.gpa);
        defer open.used_before.deinit(self.gpa);
        var entries: std.ArrayList(u8) = .empty;
        defer entries.deinit(self.gpa);
        try entries.appendSlice(self.gpa, "/Type/XObject/Subtype/Form/BBox[-100000 -100000 100000 100000]/Group<</S/Transparency/CS/DeviceRGB/I true>>");
        try self.appendResources(&entries, open.used_before);
        const ref = try self.doc.reserve();
        try self.doc.stream(ref, entries.items, open.before.items);
        try self.content.op("q", .{});
        try self.setOpacity(open.command.opacity);
        if (open.command.blend_mode != .normal) try self.content.print("/B{t} gs\n", .{open.command.blend_mode});
        try self.use(try self.nameOf(ref));
    }

    fn use(self: *Painter, name: usize) Error!void {
        try self.used.put(self.gpa, name, {});
        try self.content.print("/X{d} Do Q\n", .{name});
    }

    fn nameOf(self: *Painter, ref: document_mod.Ref) Error!usize {
        try self.objects.append(self.gpa, ref);
        return self.objects.items.len - 1;
    }

    pub fn setOpacity(self: *Painter, opacity: f32) Error!void {
        const steps: u8 = @intFromFloat(@round(std.math.clamp(opacity, 0, 1) * 255));
        if (steps == 255) return;
        self.opacities.set(steps);
        try self.content.print("/A{d} gs\n", .{steps});
    }

    fn paint(self: *Painter, command: RenderCommand) Error!void {
        switch (command.kind) {
            // Without a box it is a border that several share.
            .fill_rect, .rounded_rect => if (self.background or command.node_id == layout.box.invalid_node) {
                try self.enter();
                try box.fill(self, command);
            },
            .stroke_rect => {
                try self.enter();
                try box.border(self, command);
            },
            .stroke_outline => {
                try self.enter();
                try box.outline(self, command);
            },
            .draw_text => {
                try self.enter();
                try text.draw(self, command);
            },
            .draw_image => {
                try self.enter();
                try box.image(self, command);
            },
            else => {},
        }
    }

    /// The name of a picture of the page. Null when it shows nothing.
    pub fn imageName(self: *Painter, image: render.DecodedImage, smooth: bool) Error!?usize {
        const known = try self.images.getOrPut(self.arena, .{ .id = image.id, .smooth = smooth });
        if (!known.found_existing) {
            known.value_ptr.* = null;
            var hash: std.crypto.hash.sha2.Sha256 = .init(.{});
            hash.update(std.mem.asBytes(&[3]u32{ image.width, image.height, @intFromBool(smooth) }));
            hash.update(image.pixels);
            const same = try self.pixels.getOrPut(self.arena, hash.finalResult());
            if (!same.found_existing) {
                const ref = try pictures.write(self.doc, image.width, image.height, image.pixels, smooth) orelse {
                    self.pixels.removeByPtr(same.key_ptr);
                    return null;
                };
                same.value_ptr.* = try self.nameOf(ref);
            }
            known.value_ptr.* = same.value_ptr.*;
        }
        return known.value_ptr.*;
    }

    /// Puts the picture with this name into `rect`.
    pub fn putImage(self: *Painter, name: usize, rect: Rect) Error!void {
        try self.content.op("q", .{});
        try self.content.matrix(.{ .a = rect.w, .d = -rect.h, .e = rect.x, .f = rect.y + rect.h }, "cm");
        try self.use(name);
    }

    /// What has no form in a document but pixels.
    pub const Pixels = union(enum) {
        /// Of the page, not moved.
        commands: []const RenderCommand,
        /// A box with other effects than it has.
        one: struct { command: RenderCommand, extra: render.NodePaintExtra, shadows: []const render.BoxShadow = &.{} },
    };

    /// `rect` has everything that is painted.
    pub fn paintPixels(self: *Painter, rect: Rect, what: Pixels) Error!void {
        const inverse = self.matrix().invert() orelse return;
        const shown = common(rect, inverse.transformRectBounds(self.visible().rect));
        if ((Area{ .rect = shown }).isEmptyArea()) return;
        const left = @floor(shown.x);
        const top = @floor(shown.y);
        const right = @ceil(shown.x + shown.w);
        const bottom = @ceil(shown.y + shown.h);
        // Filters sample their neighbours. Paint the overlap, then keep
        // just the centre of each tile. Shadow masks grow their own buffers.
        const pad: u32 = switch (what) {
            .commands => |commands| filterPad(commands),
            .one => 0,
        };
        // A blur needs four scratch bytes per expanded pixel (16 MiB max).
        const step: f32 = @floatFromInt(tile_size - 2 * pad);
        var y = top;
        while (y < bottom) : (y += step) {
            var x = left;
            while (x < right) : (x += step) {
                const area: Rect = .{ .x = x, .y = y, .w = @min(step, right - x), .h = @min(step, bottom - y) };
                const expanded = plan.grown(area, @floatFromInt(pad));
                self.painted += @intFromFloat(expanded.w * expanded.h);
                if (self.painted > max_painted) {
                    self.truncated = true;
                    return;
                }
                var pixels = switch (what) {
                    .commands => |commands| try pictures.paint(self.gpa, self.page, commands, .{ .x = expanded.x, .y = expanded.y + self.top, .w = expanded.w, .h = expanded.h }),
                    .one => |one| try pictures.paintWith(self.gpa, self.page, one.command, one.extra, one.shadows, area),
                };
                defer pixels.deinit();
                const width: u32 = @intFromFloat(area.w);
                const height: u32 = @intFromFloat(area.h);
                if (pad != 0) {
                    for (0..height) |row| {
                        const from = ((row + pad) * pixels.width + pad) * 4;
                        std.mem.copyForwards(u8, pixels.pixels[row * width * 4 ..][0 .. width * 4], pixels.pixels[from..][0 .. width * 4]);
                    }
                }
                const ref = try pictures.write(self.doc, width, height, pixels.pixels[0 .. width * height * 4], true) orelse continue;
                try self.enter();
                try self.putImage(try self.nameOf(ref), area);
            }
        }
    }

    fn noteLink(self: *Painter, command: RenderCommand) Error!void {
        const is_box = switch (command.kind) {
            .draw_text, .draw_image => false,
            .fill_rect, .rounded_rect, .hit_box => true,
            else => return,
        };
        if (self.link_count == max_links) return;
        const link = links_mod.of(self.page, command.node_id) orelse return;
        if (is_box and self.page.domNodeOf(command.node_id) != link) return;
        const rect = common(self.matrix().transformRectBounds(command.rect), self.visible().rect);
        if ((Area{ .rect = rect }).isEmptyArea()) return;
        const before = self.links.items.len;
        try links_mod.add(self.gpa, &self.links, link, rect);
        self.link_count += self.links.items.len - before;
    }

    /// What the names of `content` mean.
    pub fn resources(self: *const Painter, out: *std.ArrayList(u8)) Error!void {
        return self.appendResources(out, self.used);
    }

    fn appendResources(self: *const Painter, out: *std.ArrayList(u8), used: Names) Error!void {
        try out.print(self.gpa, "/Resources<</Font {f}/ExtGState {f}/XObject<<", .{ self.fonts_ref, self.states_ref });
        for (used.keys()) |name| try out.print(self.gpa, "/X{d} {f}", .{ name, self.objects.items[name] });
        try out.appendSlice(self.gpa, ">>>>");
    }

    /// Writes what every page may use.
    pub fn finish(self: *Painter) Error!void {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(self.gpa);
        try out.appendSlice(self.gpa, "<<");
        if (self.fonts) |*fonts| try fonts.write(self.doc, &out);
        try out.appendSlice(self.gpa, ">>");
        try self.doc.object(self.fonts_ref, out.items);
        out.clearRetainingCapacity();
        try out.appendSlice(self.gpa, "<<");
        var opacities = self.opacities.iterator(.{});
        while (opacities.next()) |steps| {
            try out.print(self.gpa, "/A{d}<</ca ", .{steps});
            for ([_][]const u8{ "/CA ", ">>" }) |after| {
                try content_mod.appendNumber(self.gpa, &out, @as(f64, @floatFromInt(steps)) / 255, 4);
                try out.appendSlice(self.gpa, after);
            }
        }
        for ([_][2][]const u8{ .{ "multiply", "Multiply" }, .{ "screen", "Screen" }, .{ "overlay", "Overlay" }, .{ "darken", "Darken" }, .{ "lighten", "Lighten" } }) |mode| {
            try out.print(self.gpa, "/B{s}<</BM/{s}>>", .{ mode[0], mode[1] });
        }
        try out.appendSlice(self.gpa, ">>");
        try self.doc.object(self.states_ref, out.items);
    }
};

pub fn common(a: Rect, b: Rect) Rect {
    const x = @max(a.x, b.x);
    const y = @max(a.y, b.y);
    return .{ .x = x, .y = y, .w = @min(a.x + a.w, b.x + b.w) - x, .h = @min(a.y + a.h, b.y + b.h) - y };
}

/// Add the reach of nested filters. Siblings share the same overlap.
/// Reserve at least half the tile for output even for long filter chains.
fn filterPad(commands: []const RenderCommand) u32 {
    const limit = tile_size / 4;
    var reach: [128]u32 = undefined;
    var depth: usize = 0;
    var pad: u32 = 0;
    for (commands) |*command| switch (command.kind) {
        .push_layer => {
            if (depth == reach.len) return limit;
            var radius: f32 = 0;
            for (command.filters.ops[0..command.filters.len]) |op| switch (op) {
                // The colour blur makes three box passes per axis.
                .blur => |r| if (r > 0) {
                    radius += 3 * @max(1, @round(r * 0.75));
                },
                .drop_shadow => |ds| radius += @max(@abs(ds.offset_x), @abs(ds.offset_y)) + 2 * ds.blur_radius + 2,
                else => {},
            };
            if (!(radius < limit)) return limit;
            const total = (if (depth == 0) 0 else reach[depth - 1]) + @as(u32, @intFromFloat(@ceil(radius)));
            if (total >= limit) return limit;
            reach[depth] = total;
            depth += 1;
            pad = @max(pad, total);
        },
        .pop_layer => depth -|= 1,
        else => {},
    };
    return pad;
}

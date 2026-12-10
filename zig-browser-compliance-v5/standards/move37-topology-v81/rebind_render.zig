//! Authored staged join witness, not a general conditional CSS frontend.
const std = @import("std");
const css = @import("cascade");
const layout = @import("layout");
const worklist = @import("worklist.zig");
const stage = @import("stage.zig");
const values = @import("container_values.zig");

const viewport = layout.Options{ .width = 400, .height = 140, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
const source =
    "#outer{width:320px;height:90px;background:#64a4cb;}" ++
    "#inner{width:160px;height:55px;background:#8ebc9e;}" ++
    "#target{display:block;width:30px;height:24px;background:#14283c;}" ++
    "#neighbor{width:53px;height:22px;background:#f0c850;}" ++
    "#target{width:80px;background:#1ea046;}" ++
    "#target{width:50px;background:#b446be;}";
const elements = [_]css.Element{
    .{ .tag = "div", .id = "outer" },
    .{ .tag = "div", .id = "inner" },
    .{ .tag = "div", .id = "target" },
    .{ .tag = "div", .id = "neighbor" },
};
const g = 19;
fn id(value: u32) worklist.Id {
    return .{ .generation = g, .value = value };
}
const State = worklist.Worklist;
const Gate = struct {
    work: ?*const State = null,
    fn classify(ctx: *const anyopaque, key: css.RuleIdentity) css.RuleState {
        if (key.ordinal < 4) return .eligible;
        if (key.ordinal > 5 or key.layer != null) return .unproven;
        const offsets = [_]usize{
            std.mem.indexOf(u8, source, "#target{width:80px").?,
            std.mem.indexOf(u8, source, "#target{width:50px").?,
        };
        if (key.source_offset != offsets[key.ordinal - 4]) return .unproven;
        const state: *const Gate = @ptrCast(@alignCast(ctx));
        const work = state.work orelse return .unproven;
        const rule = id(@intCast(key.ordinal + 10));
        return switch (work.get(id(3), rule) catch return .unproven) {
            .matches => .eligible,
            .does_not_match => .ineligible,
            .unknown => if ((work.selectedContainer(id(3), rule) catch return .unproven) == null) .ineligible else .unproven,
        };
    }
};
fn principal(m: layout.InlineMeasurement) stage.Principal {
    return .{ .single = .{ .inline_extent = .{ .used_content_px64 = m.content_px64 } } };
}

fn px(s: ?css.PaddingLength) !u32 {
    return if (s) |l| switch (l) {
        .px => |n| n,
        else => error.UnsupportedFixtureGeometry,
    } else 0;
}

fn margin(s: ?css.MarginLength) !i32 {
    return if (s) |l| switch (l) {
        .px => |n| n,
        else => error.UnsupportedFixtureGeometry,
    } else 0;
}

fn asBlock(style: css.Style, node: u32, parent: ?usize, action: bool) !layout.Block {
    const width = style.width orelse return error.UnsupportedFixtureGeometry;
    const height = style.height orelse return error.UnsupportedFixtureGeometry;
    if (width != .px or height != .px) return error.UnsupportedFixtureGeometry;
    const b: css.Borders = style.borders orelse .{};
    return .{
        .id = node,
        .text = "",
        .kind = if (action) .control else .text,
        .flow_parent = parent,
        .content_width = width.px,
        .content_height = height.px,
        .box_sizing = if (style.box_sizing == .border_box) .border_box else .content_box,
        .padding = .{ .top = try px(style.padding_top), .right = try px(style.padding_right), .bottom = try px(style.padding_bottom), .left = try px(style.padding_left) },
        .margin = .{ .top = try margin(style.margin_top), .right = try margin(style.margin_right), .bottom = try margin(style.margin_bottom), .left = try margin(style.margin_left) },
        .border_edges = .{ .top = b.edges[0].width, .right = b.edges[1].width, .bottom = b.edges[2].width, .left = b.edges[3].width },
        .flow_root = !action,
    };
}

const Point = struct { x: u32, y: u32 };
const Frame = struct {
    seq: u64,
    boxes: [4]layout.Box,
    colors: [4]css.Color,
    border: [4]?css.Borders,
    pixels: [32]u8,

    fn center(self: *const Frame, idx: usize) Point {
        const r = self.boxes[idx].rect;
        return .{ .x = @as(u32, @intCast(r.x)) + r.width / 2, .y = @as(u32, @intCast(r.y)) + r.height / 2 };
    }

    fn hit(self: *const Frame, point: Point) u32 {
        var i = self.boxes.len;
        while (i != 0) {
            i -= 1;
            const b = self.boxes[i];
            if (b.containsVisible(point.x, point.y)) return b.id;
        }
        return 0;
    }

    fn handle(self: *const Frame, submitted: u64, point: Point) error{Stale}!u32 {
        if (submitted != self.seq) return error.Stale;
        return self.hit(point);
    }
};

fn fill(pixel_buffer: []u8, box: layout.Rect, color: css.Color) !void {
    if (color.a != 255) return error.UnsupportedPaint;
    const x: usize = @intCast(box.x);
    const y: usize = @intCast(box.y);
    if (x + box.width > viewport.width or y + box.height > viewport.height) return error.UnsupportedPaint;
    for (y..y + box.height) |row| for (x..x + box.width) |col| {
        const at = (row * viewport.width + col) * 3;
        pixel_buffer[at..][0..3].* = .{ color.r, color.g, color.b };
    };
}

/// Independent narrow opaque RGB rectangle paint, no browser pixels used.
fn raster(a: std.mem.Allocator, frame: *Frame) !void {
    const pixels = try a.alloc(u8, viewport.width * viewport.height * 3);
    defer a.free(pixels);
    @memset(pixels, 255);
    for (frame.boxes, frame.colors, frame.border) |b, color, authored_border| {
        const box = b.rect;
        try fill(pixels, box, color);
        const bd = authored_border orelse continue;
        const e = bd.edges[0];
        if (e.width == 0) continue;
        if (e.style != .solid or e.color != .rgb) return error.UnsupportedPaint;
        for (bd.edges) |edge| if (!std.meta.eql(e, edge)) return error.UnsupportedPaint;
        const thickness = e.width;
        try fill(pixels, .{ .x = box.x, .y = box.y, .width = box.width, .height = e.width }, e.color.rgb);
        try fill(pixels, .{ .x = box.x, .y = box.y + box.height - thickness, .width = box.width, .height = e.width }, e.color.rgb);
        try fill(pixels, .{ .x = box.x, .y = box.y, .width = e.width, .height = box.height }, e.color.rgb);
        try fill(pixels, .{ .x = box.x + box.width - thickness, .y = box.y, .width = e.width, .height = box.height }, e.color.rgb);
    }
    std.crypto.hash.sha2.Sha256.hash(pixels, &frame.pixels, .{});
}

const rows = [_]struct { outer: []const []const u8, inner: []const []const u8 }{
    .{ .outer = &.{"gauge"}, .inner = &.{"other"} },
    .{ .outer = &.{"gauge"}, .inner = &.{"gauge"} },
    .{ .outer = &.{"other"}, .inner = &.{"other"} },
    .{ .outer = &.{"gauge"}, .inner = &.{"other"} },
};
fn solve(gpa: std.mem.Allocator, index: usize, prev: *?State, published: *?Frame, fault: bool) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const seq = index + 1;
    const row = rows[index];
    const program = try a.create(css.Program);
    try css.parseCompactInto(source, .inline_only, program, a);
    var gate: Gate = .{};
    const frontier: css.RuleFrontier = .{ .program = program, .generation = seq, .ctx = &gate, .state = Gate.classify };
    const outer = try program.computeAtFrontier(seq, frontier, elements[0], &.{}, null, .{}, a, gpa);
    const inner = try program.computeAtFrontier(seq, frontier, elements[1], &.{elements[0]}, null, outer, a, gpa);
    const neighbor = try program.computeAtFrontier(seq, frontier, elements[3], &.{}, null, .{}, a, gpa);
    var blocks: [4]layout.Block = undefined;
    blocks[0] = try asBlock(outer.style, 1, null, false);
    blocks[1] = try asBlock(inner.style, 2, 0, false);
    blocks[0].flow_root = true;
    blocks[1].flow_root = true;
    blocks[3] = try asBlock(neighbor.style, 4, null, true);
    const o = (try layout.measureIndependentInline(blocks[0], .{ .generation = seq, .flow_index = 0, .containing = .{ .initial_containing_block_px = viewport.width }, .ordinary_unfragmented_no_scrollbar = true })).?;
    const i = (try layout.measureIndependentInline(blocks[1], .{ .generation = seq, .flow_index = 1, .containing = .{ .solved_parent = o }, .ordinary_unfragmented_no_scrollbar = true })).?;
    var w: State = undefined;
    var evaluated: usize = 0;
    if (prev.*) |old| {
        w = old;
        const receipt = try w.applyTopology(.{ .generation = g, .base = w.seq, .next = seq, .changes = &.{
            .{ .container = id(1), .names = row.outer, .containment = .inline_size, .writing_mode = .horizontal, .principal = principal(o) },
            .{ .container = id(2), .names = row.inner, .containment = .inline_size, .writing_mode = .horizontal, .principal = principal(i) },
        } });
        evaluated = receipt.query.evaluations;
        if (receipt.changed_bindings != 2 or evaluated != 2) return error.WrongRebind;
    } else {
        w = try State.init(.{ .generation = g, .scope = .complete_nearest_first, .root_font_px64 = 16 * 64 }, seq, &.{
            .{ .id = id(1), .fact = .{ .generation = g, .names = row.outer, .containment = .inline_size, .writing_mode = .horizontal, .principal = principal(o) } },
            .{ .id = id(2), .parent = id(1), .fact = .{ .generation = g, .names = row.inner, .containment = .inline_size, .writing_mode = .horizontal, .principal = principal(i) } },
            .{ .id = id(3), .parent = id(2), .fact = .{ .generation = g, .containment = .none, .writing_mode = .horizontal, .principal = .absent } },
        }, &.{
            .{ .subject = id(3), .rule = id(14), .source_order = 4, .layer_rank = null, .prelude = "gauge (width > 240px)" },
            .{ .subject = id(3), .rule = id(15), .source_order = 5, .layer_rank = null, .prelude = "gauge not (width > 240px)" },
        });
    }
    _ = try w.auditFull();
    gate.work = &w;
    const target = try program.computeAtFrontier(seq, frontier, elements[2], &.{ elements[1], elements[0] }, null, inner, a, gpa);
    blocks[2] = try asBlock(target.style, 3, 1, true);
    if (fault) blocks[1].content_width.? += 1;
    var frame: Frame = .{ .seq = seq, .boxes = undefined, .colors = undefined, .border = undefined, .pixels = undefined };
    var dims: [4]layout.InlineMeasurement = undefined;
    var lines: [8]layout.Line = undefined;
    _ = try layout.layoutWithInlineMeasurements(&blocks, viewport, &frame.boxes, &lines, seq, &dims);
    if (!o.confirms(dims[0]) or !i.confirms(dims[1])) return error.ExtentMismatch;
    const styles = [_]css.Style{ outer.style, inner.style, target.style, neighbor.style };
    for (styles, 0..) |s, j| {
        frame.colors[j] = s.background_color orelse return error.UnsupportedPaint;
        frame.border[j] = s.borders;
    }
    try raster(a, &frame);
    const hit = frame.hit(.{ .x = 65, .y = 10 });
    if (seq > 1) {
        if (frame.handle(seq - 1, .{ .x = 65, .y = 10 })) |_| return error.AcceptedStale else |_| {}
    }
    std.debug.print("{d} {d} {d} {d} {d} {s}", .{ seq, hit, if (try w.selectedContainer(id(3), id(14))) |owner| owner.value else 0, o.content_px64, i.content_px64, std.fmt.bytesToHex(frame.pixels, .lower) });
    for (frame.boxes) |b| std.debug.print(" {d} {d} {d} {d}", .{ b.rect.x, b.rect.y, b.rect.width, b.rect.height });
    for (frame.colors) |color| std.debug.print(" {d} {d} {d}", .{ color.r, color.g, color.b });
    std.debug.print(" {d}\n", .{evaluated});
    prev.* = w;
    published.* = frame;
}

pub fn main(proc: std.process.Init) !void {
    var prev: ?State = null;
    var published: ?Frame = null;
    for (0..rows.len) |i| {
        if (i == 2) {
            const seq = published.?.seq;
            const before = published.?.pixels;
            if (solve(proc.gpa, i, &prev, &published, true)) |_| return error.AcceptedBadLayout else |err| {
                if (err != error.ExtentMismatch) return err;
            }
            if (published.?.seq != seq or prev.?.seq != seq or !std.mem.eql(u8, &before, &published.?.pixels)) return error.RollbackFailed;
        }
        try solve(proc.gpa, i, &prev, &published, false);
    }
}

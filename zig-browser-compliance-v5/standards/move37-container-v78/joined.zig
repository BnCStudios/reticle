//! Authored staged join witness, not a general conditional CSS frontend.
const std = @import("std");
const css = @import("cascade");
const layout = @import("layout");
const worklist = @import("worklist.zig");
const stage = @import("stage.zig");
const values = @import("container_values.zig");

const viewport = layout.Options{ .width = 1280, .height = 800, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
const Row = struct { width: u32, eligible: bool, topology: u64 };
const authored = [_]Row{
    .{ .width = 510, .eligible = true, .topology = 1 },
    .{ .width = 400, .eligible = true, .topology = 1 },
    .{ .width = 400, .eligible = false, .topology = 2 },
    .{ .width = 400, .eligible = true, .topology = 3 },
    .{ .width = 440, .eligible = true, .topology = 3 },
    .{ .width = 439, .eligible = true, .topology = 3 }, // integer stage, not the 439.75px original
};
const elements = [_]css.Element{
    .{ .tag = "div", .id = "outer" },
    .{ .tag = "button", .id = "outer-target", .classes = &.{"subject"} },
    .{ .tag = "div", .id = "inner" },
    .{ .tag = "button", .id = "inner-target", .classes = &.{"subject"} },
    .{ .tag = "button", .id = "inner-follow" },
};
const query_prelude = "route (min-width: 400px)";
const test_id = 99;
const State = worklist.Worklist;
const gate_ordinal = 4;
const expected_query = ".subject{width:256px;height:68px;background-color:#1d4ed8;color:#eff6ff;--size-branch:on;}";
const base_rules = "#outer{width:600px;height:380px;box-sizing:border-box;padding:8px 14px;border:6px solid #314158;margin:32px 40px;background-color:#dbeafe;}" ++
    ".subject{width:128px;height:40px;background-color:#b91c1c;color:#fff7ed;--size-branch:off;border:0;}" ++
    "#inner-follow{width:256px;height:36px;background-color:#15803d;color:#ffffff;border:0;}";

fn id(g: u64, value: u32) worklist.Id {
    return .{ .generation = g, .value = value };
}

const Gate = struct {
    work: ?*const State,
    which: u32,
    topology: u64,
    expected_offset: usize,
    calls: usize = 0,

    fn classify(ctx: *const anyopaque, key: css.RuleIdentity) css.RuleState {
        const s: *Gate = @ptrCast(@alignCast(@constCast(ctx)));
        if (key.ordinal != gate_ordinal) return .eligible;
        if (key.source_offset != s.expected_offset or key.layer != null) return .unproven;
        s.calls += 1;
        const w = s.work orelse return .unproven;
        const result = w.get(id(s.topology, s.which), id(s.topology, test_id)) catch return .unproven;
        return switch (result) {
            .matches => .eligible,
            .does_not_match => .ineligible,
            .unknown => .unproven,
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

fn init(topology: u64, seq: u64, outer: layout.InlineMeasurement, inner: layout.InlineMeasurement, eligible: bool) !State {
    const g = topology;
    const o = id(g, 1);
    const i = id(g, 3);
    const ot = id(g, 2);
    const it = id(g, 4);
    const rule = id(g, test_id);
    return worklist.Worklist.init(.{ .generation = g, .scope = .complete_nearest_first, .root_font_px64 = 16 * 64 }, seq, &.{
        .{ .id = o, .fact = .{ .generation = g, .names = &.{"route"}, .containment = .inline_size, .writing_mode = .horizontal, .principal = principal(outer) } },
        .{ .id = ot, .parent = o, .fact = .{ .generation = g, .containment = .none, .writing_mode = .horizontal, .principal = .absent } },
        .{ .id = i, .parent = o, .fact = .{ .generation = g, .names = &.{"route"}, .containment = if (eligible) .inline_size else .none, .writing_mode = .horizontal, .principal = principal(inner) } },
        .{ .id = it, .parent = i, .fact = .{ .generation = g, .containment = .none, .writing_mode = .horizontal, .principal = .absent } },
    }, &.{
        .{ .subject = ot, .rule = rule, .source_order = gate_ordinal, .layer_rank = null, .prelude = query_prelude },
        .{ .subject = it, .rule = rule, .source_order = gate_ordinal, .layer_rank = null, .prelude = query_prelude },
    });
}

const Point = struct { x: u32, y: u32 };
const Frame = struct {
    seq: u64,
    boxes: [5]layout.Box,
    colors: [5]css.Color,
    border: [5]?css.Borders,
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
            if (b.actionable and b.containsVisible(point.x, point.y)) return b.id;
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

fn solve(gpa: std.mem.Allocator, row: Row, seq: u64, work: *?State, previous_point: *?Point, published: *?Frame, mismatch_fault: bool) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const g = row.topology;
    const inner_css = try std.fmt.allocPrint(a, "#inner{{width:{d}px;height:180px;box-sizing:border-box;padding:8px 14px;border:6px solid #314158;background-color:#f3f4f6;}}", .{row.width});
    const source = try std.mem.concat(a, u8, &.{ base_rules, inner_css, expected_query });
    const program = try a.create(css.Program);
    try css.parseCompactInto(source, .inline_only, program, a);
    const offset = base_rules.len + inner_css.len;
    var gate: Gate = .{ .work = null, .which = 1, .topology = g, .expected_offset = offset };
    const frontier: css.RuleFrontier = .{ .program = program, .generation = seq, .ctx = &gate, .state = Gate.classify };
    const outer = try program.computeAtFrontier(seq, frontier, elements[0], &.{}, null, .{}, a, gpa);
    gate.which = 3;
    const inner = try program.computeAtFrontier(seq, frontier, elements[2], &.{elements[0]}, null, outer, a, gpa);
    if (gate.calls != 0) return error.NonmatchingQuery;
    var blocks: [5]layout.Block = undefined;
    blocks[0] = try asBlock(outer.style, 1, null, false);
    blocks[2] = try asBlock(inner.style, 3, 0, false);
    const wm_outer = (try layout.measureIndependentInline(blocks[0], .{
        .generation = seq,
        .flow_index = 0,
        .containing = .{ .initial_containing_block_px = viewport.width },
        .ordinary_unfragmented_no_scrollbar = true,
    })) orelse return error.OuterUnmeasured;
    const wm_inner = (try layout.measureIndependentInline(blocks[2], .{
        .generation = seq,
        .flow_index = 2,
        .containing = .{ .solved_parent = wm_outer },
        .ordinary_unfragmented_no_scrollbar = true,
    })) orelse return error.InnerUnmeasured;
    var staged: State = undefined;
    var evals: usize = 0;
    const reset = if (work.*) |*previous| previous.generation != g else true;
    if (reset) {
        staged = try init(g, seq, wm_outer, wm_inner, row.eligible);
    } else {
        staged = work.*.?;
        const report = try staged.apply(.{
            .generation = g,
            .base = staged.seq,
            .next = seq,
            .box_changes = &.{.{ .container = id(g, 3), .principal = principal(wm_inner) }},
        });
        evals = report.evaluations;
        if (report.changed != 1 or report.entries()[0].subject.value != 4) return error.NonLocalWork;
    }
    const audit = try staged.auditFull();
    if (reset) evals = audit.evaluations;
    if ((!reset and evals != 1) or audit.evaluations != 2) return error.UnexpectedWork;
    gate.work = &staged;
    gate.which = 2;
    const outer_target = try program.computeAtFrontier(seq, frontier, elements[1], &.{elements[0]}, null, outer, a, gpa);
    gate.which = 4;
    const inner_target = try program.computeAtFrontier(seq, frontier, elements[3], &.{ elements[2], elements[0] }, null, inner, a, gpa);
    gate.which = 5;
    const follower = try program.computeAtFrontier(seq, frontier, elements[4], &.{ elements[2], elements[0] }, null, inner, a, gpa);
    if (gate.calls != 2) return error.MissingGate;
    blocks[1] = try asBlock(outer_target.style, 2, 0, true);
    blocks[3] = try asBlock(inner_target.style, 4, 2, true);
    blocks[4] = try asBlock(follower.style, 5, 2, true);
    if (mismatch_fault) blocks[2].content_width.? += 1;
    var frame: Frame = .{ .seq = seq, .boxes = undefined, .colors = undefined, .border = undefined, .pixels = undefined };
    var measured: [5]layout.InlineMeasurement = undefined;
    var lines: [16]layout.Line = undefined;
    _ = try layout.layoutWithInlineMeasurements(&blocks, viewport, &frame.boxes, &lines, seq, &measured);
    if (!wm_outer.confirms(measured[0]) or !wm_inner.confirms(measured[2])) return error.ExtentMismatch;
    const styles = [_]css.Style{ outer.style, outer_target.style, inner.style, inner_target.style, follower.style };
    for (styles, 0..) |s, index| {
        frame.colors[index] = s.background_color orelse return error.UnsupportedPaint;
        frame.border[index] = s.borders;
    }
    try raster(a, &frame);
    const inner_to = (try staged.selectedContainer(id(g, 4), id(g, test_id))) orelse return error.Unselected;
    const outer_to = (try staged.selectedContainer(id(g, 2), id(g, test_id))) orelse return error.Unselected;
    const inner_state = try staged.get(id(g, 4), id(g, test_id));
    const outer_state = try staged.get(id(g, 2), id(g, test_id));
    if (previous_point.* == null) previous_point.* = .{ .x = frame.boxes[3].rect.x + 170, .y = frame.boxes[3].rect.y + 58 };
    const old = previous_point.*.?;
    const old_hit = frame.hit(old);
    const stale_accepted = if (frame.handle(1, old)) |_| true else |_| false;
    const hex = std.fmt.bytesToHex(frame.pixels, .lower);
    std.debug.print("{d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {s}", .{
        seq,                                   g,                                     wm_outer.content_px64, wm_inner.content_px64, outer_to.value,             inner_to.value,
        @intFromBool(outer_state == .matches), @intFromBool(inner_state == .matches), evals,                 audit.evaluations,     frame.hit(frame.center(1)), frame.hit(frame.center(3)),
        old_hit,                               hex,
    });
    std.debug.print(" {d}", .{@intFromBool(stale_accepted)});
    for (frame.boxes) |b| std.debug.print(" {d} {d} {d} {d}", .{ b.rect.x, b.rect.y, b.rect.width, b.rect.height });
    for (styles) |s| {
        const c = s.color orelse css.Color{ .r = 0, .g = 0, .b = 0 };
        std.debug.print(" {d} {d} {d}", .{ c.r, c.g, c.b });
    }
    std.debug.print("\n", .{});
    // No work state becomes visible until all layout and opaque-paint checks.
    work.* = staged;
    published.* = frame;
}

pub fn main(init_process: std.process.Init) !void {
    var w: ?State = null;
    var previous_point: ?Point = null;
    var published: ?Frame = null;
    for (authored, 1..) |row, seq| {
        if (seq == 2) {
            const earlier = published.?;
            const old_seq = w.?.seq;
            if (solve(init_process.gpa, row, seq, &w, &previous_point, &published, true)) |_| {
                return error.BadPublication;
            } else |failure| if (failure != error.ExtentMismatch) return failure;
            if (w.?.seq != old_seq or published.?.seq != earlier.seq or
                !std.mem.eql(u8, &published.?.pixels, &earlier.pixels) or
                published.?.hit(previous_point.?) != earlier.hit(previous_point.?)) return error.RollbackLost;
            std.debug.print("rollback {d} {d} {d} {s}\n", .{
                old_seq,                                         published.?.seq, published.?.hit(previous_point.?),
                &std.fmt.bytesToHex(published.?.pixels, .lower),
            });
        }
        try solve(init_process.gpa, row, seq, &w, &previous_point, &published, false);
    }
}

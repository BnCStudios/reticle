const std = @import("std");
const collector = @import("steps_grid_collector.zig");
const step_grid = @import("step_triplet_grid.zig");
const step_desc = @import("step_inline_description.zig");
const step_code = @import("step_code_track.zig");

pub const max_steps: usize = collector.max_steps;
pub const max_items: usize = max_steps * 3;
pub const max_desc_lines: usize = 16;
pub const max_desc_fragments: usize = 64;
pub const max_code_lines: usize = collector.max_code_lines;
pub const max_line_tokens: usize = collector.max_line_tokens;

pub const Error = error{
    EmptyCollection,
    InvalidStepSpec,
    MeasureFailed,
    GeometryOverflow,
};

pub const StepSpec = struct {
    badge_inline_64: u32,
    badge_block_64: u32,
    desc_span: u8,
    code_authored: step_grid.Lines,
    code_margins: step_grid.Margins = .{},
    desc_context: step_desc.Context,
    code_source: step_code.Source,
    highlighted_lines: [max_code_lines]bool = @splat(false),
    highlight_pad_start_64: u32 = 0,
    highlight_pad_end_64: u32 = 0,
    highlight_border_start_64: u32 = 0,
    highlight_margin_start_64: i32 = 0,
    highlight_margin_end_64: i32 = 0,
    line_min_block_64: u32,
    last_line_min_block_64: u32,
};

pub const Callbacks = struct {
    ctx: *const anyopaque,
    desc_advance: *const fn (*const anyopaque, usize, step_desc.Face, []const u8) ?u32,
    code_advance: *const fn (*const anyopaque, usize, []const u8) ?u32,
};

pub const StepLayout = struct {
    desc_result: step_desc.Result = undefined,
    desc_lines: [max_desc_lines]step_desc.Line = undefined,
    desc_fragments: [max_desc_fragments]step_desc.Fragment = undefined,
    code_result: step_code.Result = undefined,
    code_placed: [max_code_lines]step_code.Placed = undefined,
    code_line_count: usize = 0,
};

pub const LayoutResult = struct {
    grid: step_grid.Result,
    step_count: usize,
    items: [max_items]step_grid.Item = undefined,
    steps: [max_steps]StepLayout = undefined,
};

fn mapFace(kind: collector.RunKind) step_desc.Face {
    return switch (kind) {
        .text => .body_regular,
        .link => .link_semibold,
        .code => .inline_code,
        .emphasis => .emphasis_italic,
    };
}

fn buildRuns(
    nodes: []const collector.Node,
    step: *const collector.Step,
    out: *[collector.max_desc_runs]step_desc.Run,
) Error![]const step_desc.Run {
    for (step.runs[0..step.run_count], 0..) |r, idx| {
        if (r.text_node >= nodes.len) return error.InvalidStepSpec;
        out[idx] = .{
            .id = r.text_node,
            .parent = r.element orelse step.paragraph,
            .text = nodes[r.text_node].value,
            .face = mapFace(r.kind),
        };
    }
    return out[0..step.run_count];
}

fn buildCodeLines(
    nodes: []const collector.Node,
    step: *const collector.Step,
    spec: *const StepSpec,
    token_buf: *[max_code_lines][max_line_tokens]step_code.Token,
    line_buf: *[max_code_lines]step_code.Line,
) Error![]const step_code.Line {
    for (step.lines[0..step.line_count], 0..) |cl, li| {
        for (cl.tokens[0..cl.token_count], 0..) |tk, ti| {
            if (tk.text_node >= nodes.len) return error.InvalidStepSpec;
            token_buf[li][ti] = .{ .id = tk.span, .text = nodes[tk.text_node].value };
        }
        const is_last = li + 1 == step.line_count;
        const hl = spec.highlighted_lines[li];
        line_buf[li] = .{
            .id = cl.span,
            .parent = step.code_elem,
            .tokens = token_buf[li][0..cl.token_count],
            .min_block_64 = if (is_last) spec.last_line_min_block_64 else spec.line_min_block_64,
            .margin_l = if (hl) spec.highlight_margin_start_64 else 0,
            .margin_r = if (hl) spec.highlight_margin_end_64 else 0,
            .border_l = if (hl) spec.highlight_border_start_64 else 0,
            .pad_l = if (hl) spec.highlight_pad_start_64 else 0,
            .pad_r = if (hl) spec.highlight_pad_end_64 else 0,
        };
    }
    return line_buf[0..step.line_count];
}

const StepMeasureContext = struct {
    nodes: []const collector.Node,
    collection: *const collector.Collection,
    specs: []const StepSpec,
    callbacks: Callbacks,

    const DescBridge = struct {
        callbacks: Callbacks,
        step_index: usize,

        fn at(raw: *const anyopaque, face: step_desc.Face, text: []const u8) ?u32 {
            const self: *const DescBridge = @ptrCast(@alignCast(raw));
            return self.callbacks.desc_advance(self.callbacks.ctx, self.step_index, face, text);
        }
    };

    const CodeBridge = struct {
        callbacks: Callbacks,
        step_index: usize,

        fn advance(raw: *const anyopaque, text: []const u8) ?u32 {
            const self: *const CodeBridge = @ptrCast(@alignCast(raw));
            return self.callbacks.code_advance(self.callbacks.ctx, self.step_index, text);
        }
    };

    fn findStep(self: *const StepMeasureContext, src: step_grid.Source) ?usize {
        for (self.collection.steps[0..self.collection.step_count], 0..) |st, idx| {
            const target: u32 = switch (src.role) {
                .badge => st.badge_item,
                .description => st.desc_item,
                .code => st.code_item,
            };
            if (target == src.id) return idx;
        }
        return null;
    }

    fn measure(raw: *const anyopaque, src: step_grid.Source, width: u32) ?u32 {
        const self: *const StepMeasureContext = @ptrCast(@alignCast(raw));
        const idx = self.findStep(src) orelse return null;
        const step = &self.collection.steps[idx];
        const spec = &self.specs[idx];
        return switch (src.role) {
            .badge => spec.badge_block_64,
            .description => blk: {
                var runs_buf: [collector.max_desc_runs]step_desc.Run = undefined;
                const runs = buildRuns(self.nodes, step, &runs_buf) catch break :blk null;
                var ctx = spec.desc_context;
                ctx.width = width;
                var lines: [max_desc_lines]step_desc.Line = undefined;
                var frags: [max_desc_fragments]step_desc.Fragment = undefined;
                const bridge: DescBridge = .{ .callbacks = self.callbacks, .step_index = idx };
                const res = step_desc.format(ctx, runs, .{ .ctx = &bridge, .at = DescBridge.at }, &lines, &frags) catch break :blk null;
                break :blk res.natural_block;
            },
            .code => blk: {
                var token_buf: [max_code_lines][max_line_tokens]step_code.Token = undefined;
                var line_buf: [max_code_lines]step_code.Line = undefined;
                const code_lines = buildCodeLines(self.nodes, step, spec, &token_buf, &line_buf) catch break :blk null;
                var source = spec.code_source;
                source.used_inline = width;
                var placed: [max_code_lines]step_code.Placed = undefined;
                const bridge: CodeBridge = .{ .callbacks = self.callbacks, .step_index = idx };
                const res = step_code.produce(source, code_lines, .{ .ctx = &bridge, .advance = CodeBridge.advance }, &placed) catch break :blk null;
                break :blk res.natural_block;
            },
        };
    }
};

pub fn layoutAll(
    nodes: []const collector.Node,
    grid: step_grid.Grid,
    collection: *const collector.Collection,
    specs: []const StepSpec,
    callbacks: Callbacks,
    out: *LayoutResult,
) Error!void {
    if (collection.step_count == 0 or collection.step_count > max_steps) return error.EmptyCollection;
    if (specs.len != collection.step_count) return error.InvalidStepSpec;
    var sources: [max_items]step_grid.Source = undefined;
    for (collection.steps[0..collection.step_count], 0..) |step, idx| {
        const spec = &specs[idx];
        if (spec.badge_inline_64 == 0 or spec.badge_block_64 == 0) return error.InvalidStepSpec;
        if (spec.desc_span != 2 and spec.desc_span != 5) return error.InvalidStepSpec;
        const base = idx * 3;
        sources[base] = .{
            .id = step.badge_item,
            .role = .badge,
            .badge_intrinsic_inline = spec.badge_inline_64,
        };
        sources[base + 1] = .{
            .id = step.desc_item,
            .role = .description,
            .authored = .{ .span = spec.desc_span },
        };
        sources[base + 2] = .{
            .id = step.code_item,
            .role = .code,
            .authored = spec.code_authored,
            .margins = spec.code_margins,
        };
    }
    const item_count = @as(usize, collection.step_count) * 3;
    const mctx: StepMeasureContext = .{
        .nodes = nodes,
        .collection = collection,
        .specs = specs,
        .callbacks = callbacks,
    };
    const grid_res = step_grid.format(
        grid,
        sources[0..item_count],
        .{ .ctx = &mctx, .at = StepMeasureContext.measure },
        out.items[0..item_count],
    ) catch |err| return switch (err) {
        error.GeometryOverflow => error.GeometryOverflow,
        else => error.MeasureFailed,
    };
    out.grid = grid_res;
    out.step_count = collection.step_count;
    for (collection.steps[0..collection.step_count], 0..) |step, idx| {
        const spec = &specs[idx];
        const base = idx * 3;
        const dbox = out.items[base + 1].used;
        const cbox = out.items[base + 2].used;
        var runs_buf: [collector.max_desc_runs]step_desc.Run = undefined;
        const runs = try buildRuns(nodes, &step, &runs_buf);
        var dctx = spec.desc_context;
        dctx.width = dbox.width;
        const dbridge: StepMeasureContext.DescBridge = .{ .callbacks = callbacks, .step_index = idx };
        out.steps[idx].desc_result = step_desc.format(
            dctx,
            runs,
            .{ .ctx = &dbridge, .at = StepMeasureContext.DescBridge.at },
            &out.steps[idx].desc_lines,
            &out.steps[idx].desc_fragments,
        ) catch return error.MeasureFailed;
        var token_buf: [max_code_lines][max_line_tokens]step_code.Token = undefined;
        var line_buf: [max_code_lines]step_code.Line = undefined;
        const code_lines = try buildCodeLines(nodes, &step, spec, &token_buf, &line_buf);
        var csrc = spec.code_source;
        csrc.used_inline = cbox.width;
        const cbridge: StepMeasureContext.CodeBridge = .{ .callbacks = callbacks, .step_index = idx };
        out.steps[idx].code_result = step_code.produce(
            csrc,
            code_lines,
            .{ .ctx = &cbridge, .advance = StepMeasureContext.CodeBridge.advance },
            out.steps[idx].code_placed[0..step.line_count],
        ) catch return error.MeasureFailed;
        out.steps[idx].code_line_count = step.line_count;
    }
}

test "layoutAll formats two mixed steps in adjacent desktop mode" {
    const p: u32 = 64;
    var nodes: [90]collector.Node = @splat(.{ .kind = .element, .parent = null, .value = "div" });
    nodes[23] = .{ .kind = .text, .parent = 22, .value = "Start with " };
    nodes[25] = .{ .kind = .text, .parent = 24, .value = "Vite" };
    nodes[26] = .{ .kind = .text, .parent = 22, .value = "." };
    nodes[41] = .{ .kind = .text, .parent = 40, .value = "npm create vite@latest" };
    nodes[44] = .{ .kind = .text, .parent = 43, .value = "cd my-project" };
    nodes[63] = .{ .kind = .text, .parent = 62, .value = "Install " };
    nodes[65] = .{ .kind = .text, .parent = 64, .value = "tailwindcss" };
    nodes[81] = .{ .kind = .text, .parent = 80, .value = "npm install tailwindcss" };

    var col: collector.Collection = .{
        .grid_node = 10,
        .subtree_end = 85,
        .step_count = 2,
    };
    col.steps[0] = .{
        .badge_item = 11,
        .desc_item = 18,
        .heading = 19,
        .paragraph = 22,
        .anchor = 24,
        .run_count = 3,
        .code_item = 27,
        .code_shell = 28,
        .code_header = 30,
        .code_pre = 37,
        .code_elem = 38,
        .line_count = 2,
    };
    col.steps[0].runs[0] = .{ .kind = .text, .element = null, .text_node = 23 };
    col.steps[0].runs[1] = .{ .kind = .link, .element = 24, .text_node = 25 };
    col.steps[0].runs[2] = .{ .kind = .text, .element = null, .text_node = 26 };
    col.steps[0].lines[0] = .{ .span = 39, .token_count = 1 };
    col.steps[0].lines[0].tokens[0] = .{ .span = 40, .text_node = 41 };
    col.steps[0].lines[1] = .{ .span = 42, .token_count = 1 };
    col.steps[0].lines[1].tokens[0] = .{ .span = 43, .text_node = 44 };

    col.steps[1] = .{
        .badge_item = 51,
        .desc_item = 58,
        .heading = 59,
        .paragraph = 62,
        .anchor = null,
        .run_count = 2,
        .code_item = 66,
        .code_shell = 68,
        .code_header = 70,
        .code_pre = 77,
        .code_elem = 78,
        .line_count = 1,
    };
    col.steps[1].runs[0] = .{ .kind = .text, .element = null, .text_node = 63 };
    col.steps[1].runs[1] = .{ .kind = .code, .element = 64, .text_node = 65 };
    col.steps[1].lines[0] = .{ .span = 79, .token_count = 1 };
    col.steps[1].lines[0].tokens[0] = .{ .span = 80, .text_node = 81 };

    const specs = [2]StepSpec{
        .{
            .badge_inline_64 = 28 * p,
            .badge_block_64 = 28 * p,
            .desc_span = 2,
            .code_authored = .{ .span = 3 },
            .desc_context = .{
                .item = 18,
                .heading = 19,
                .paragraph = 22,
                .anchor = 24,
                .width = 0,
                .heading_block = 24 * p,
                .heading_after = 8 * p,
                .line_strut = 28 * p,
                .underline = true,
                .underline_offset = 3 * p,
                .underline_thickness = p,
                .authored_href = "https://vite.dev",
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
        },
        .{
            .badge_inline_64 = 28 * p,
            .badge_block_64 = 28 * p,
            .desc_span = 2,
            .code_authored = .{ .span = 3 },
            .desc_context = .{
                .item = 58,
                .heading = 59,
                .paragraph = 62,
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
                .item = 66,
                .shell = 68,
                .header = 70,
                .port = 77,
                .code = 78,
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
        },
    };

    const Mock = struct {
        fn desc(_: *const anyopaque, _: usize, _: step_desc.Face, text: []const u8) ?u32 {
            return @as(u32, @intCast(text.len)) * 8 * p;
        }
        fn code(_: *const anyopaque, _: usize, text: []const u8) ?u32 {
            return @as(u32, @intCast(text.len)) * 8 * p;
        }
    };
    const dummy: u8 = 0;
    var out: LayoutResult = undefined;
    try layoutAll(
        &nodes,
        .{ .inline_size = 960 * p, .column_gap = 24 * p, .row_gap = 40 * p, .mode = .adjacent },
        &col,
        &specs,
        .{ .ctx = &dummy, .desc_advance = Mock.desc, .code_advance = Mock.code },
        &out,
    );
    try std.testing.expectEqual(@as(usize, 2), out.step_count);
    try std.testing.expect(out.grid.auto_track >= 28 * p);
    try std.testing.expect(out.items[3].used.y > out.items[0].used.y);
    try std.testing.expectEqual(@as(usize, 2), out.steps[0].code_line_count);
    try std.testing.expectEqual(@as(usize, 1), out.steps[1].code_line_count);
}

test "layoutAll refuses empty collection or mismatched spec count" {
    const p: u32 = 64;
    const empty: collector.Collection = .{
        .grid_node = 1,
        .subtree_end = 1,
        .step_count = 0,
    };
    const Mock = struct {
        fn desc(_: *const anyopaque, _: usize, _: step_desc.Face, _: []const u8) ?u32 {
            return 0;
        }
        fn code(_: *const anyopaque, _: usize, _: []const u8) ?u32 {
            return 0;
        }
    };
    const dummy: u8 = 0;
    var out: LayoutResult = undefined;
    try std.testing.expectError(
        error.EmptyCollection,
        layoutAll(
            &.{},
            .{ .inline_size = 960 * p, .column_gap = 24 * p, .row_gap = 40 * p, .mode = .adjacent },
            &empty,
            &.{},
            .{ .ctx = &dummy, .desc_advance = Mock.desc, .code_advance = Mock.code },
            &out,
        ),
    );
    var one: collector.Collection = empty;
    one.step_count = 1;
    try std.testing.expectError(
        error.InvalidStepSpec,
        layoutAll(
            &.{},
            .{ .inline_size = 960 * p, .column_gap = 24 * p, .row_gap = 40 * p, .mode = .adjacent },
            &one,
            &.{},
            .{ .ctx = &dummy, .desc_advance = Mock.desc, .code_advance = Mock.code },
            &out,
        ),
    );
}

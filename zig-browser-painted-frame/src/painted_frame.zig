const std = @import("std");
const burin = @import("burin");
const live = @import("live_form");
const flow = @import("flow_layout");
const Instance = burin.instance.Instance;
const Kind = burin.instance.Kind;

const max_lines = 512;
const max_instances = 4096;
const max_axis = 2048;
const ink = [4]f32{ 0.11, 0.17, 0.24, 1 };
const paper = [4]f32{ 0.96, 0.97, 0.98, 1 };
const primary = [4]f32{ 0.16, 0.37, 0.74, 1 };
const muted = [4]f32{ 0.41, 0.47, 0.55, 1 };
const white = [4]f32{ 1, 1, 1, 1 };

pub const ActionGeometry = struct { id: u32, rect: flow.Rect };

pub const Frame = struct {
    instances: [max_instances]Instance = undefined,
    actions: [flow.max_blocks]ActionGeometry = undefined,
    options: flow.Options = .{ .width = 0, .height = 0 },
    generation: u32 = 0,
    instance_count: usize = 0,
    action_count: usize = 0,
    valid: bool = false,

    pub fn capture(self: *Frame, engine: *const live.Engine, options: flow.Options) !void {
        self.valid = false;
        self.instance_count = 0;
        self.action_count = 0;
        if (options.width == 0 or options.width > max_axis or
            options.height == 0 or options.height > max_axis) return error.UnsupportedViewport;
        if (engine.displayCount() == 0) return error.NoCommittedPage;

        var blocks: [flow.max_blocks]flow.Block = undefined;
        var box_storage: [flow.max_blocks]flow.Box = undefined;
        var line_storage: [max_lines]flow.Line = undefined;
        var block_count: usize = 0;
        for (0..engine.displayCount()) |index| {
            const node = engine.displayNode(index) orelse return error.InvalidProjection;
            const id: u32 = @intCast(index + 1);
            const is_control = node.kind == .button;
            if (is_control) {
                if (node.action != id) return error.InvalidProjection;
            } else {
                if (node.action != null) return error.UnsupportedAction;
                if (node.text.len == 0) continue;
            }
            if (block_count == blocks.len) return error.ProjectionLimit;
            blocks[block_count] = .{
                .id = id,
                .text = node.text,
                .kind = if (is_control) .control else .text,
                .disabled = is_control and node.disabled,
            };
            block_count += 1;
        }

        const result = try flow.layout(blocks[0..block_count], options, &box_storage, &line_storage);
        const clip = [4]f32{ 0, 0, float(options.width), float(options.height) };
        for (box_storage[0..result.boxes_written], blocks[0..block_count]) |box, block| {
            const visible = box.visible orelse continue;
            if (block.kind == .control) {
                if (box.actionable) {
                    self.actions[self.action_count] = .{ .id = box.id, .rect = visible };
                    self.action_count += 1;
                }
                try self.push(.{
                    .kind = @backingInt(Kind.rect),
                    .rect = rectFloats(visible),
                    .fill_rgba = if (block.disabled) muted else primary,
                    .node_id = box.id,
                });
            }
            for (line_storage[box.first_line..][0..box.line_count]) |line| {
                const end_y = line.rect.y + line.rect.height;
                if (end_y <= options.scroll_y or line.rect.y >= options.scroll_y + options.height) continue;
                const line_y = @as(f32, @floatFromInt(@as(i64, line.rect.y) - options.scroll_y));
                for (block.text[line.byte_start..line.byte_end], 0..) |byte, offset| {
                    if (byte == ' ') continue;
                    const column: u32 = @intCast(offset);
                    try self.push(.{
                        .kind = @backingInt(Kind.glyph),
                        .flags = Instance.packGlyphCodepoint(byte) | Instance.FLAG_CLIP_ENABLED,
                        .rect = .{
                            float(line.rect.x + column * options.cell_width),
                            line_y,
                            float(options.cell_width),
                            float(line.rect.height),
                        },
                        .clip_rect = clip,
                        .fill_rgba = if (block.kind == .control) white else ink,
                        .node_id = box.id,
                    });
                }
            }
        }

        self.generation = engine.rev;
        self.options = options;
        self.valid = true;
    }

    fn push(self: *Frame, value: Instance) !void {
        if (self.instance_count == self.instances.len) return error.PaintLimit;
        var next = value;
        next.z_order = @intCast(self.instance_count);
        next.assertValid();
        self.instances[self.instance_count] = next;
        self.instance_count += 1;
    }

    pub fn hitAction(self: *const Frame, x: u32, y: u32) ?u32 {
        if (!self.valid) return null;
        for (self.actions[0..self.action_count]) |action| {
            if (action.rect.contains(x, y)) return action.id;
        }
        return null;
    }

    pub fn writeSvg(self: *const Frame, out: *std.Io.Writer) !void {
        if (!self.valid) return error.NoPaintedFrame;
        try burin.svg_export.writeSvg(out, self.options.width, self.options.height, paper, self.instances[0..self.instance_count]);
    }

    pub fn writeGeometry(self: *const Frame, out: *std.Io.Writer) !void {
        if (!self.valid) return error.NoPaintedFrame;
        try std.json.Stringify.value(.{
            .schema = @as(u8, 1),
            .generation = self.generation,
            .viewport = .{ .width = self.options.width, .height = self.options.height, .scroll_y = self.options.scroll_y },
            .actions = self.actions[0..self.action_count],
        }, .{}, out);
        try out.writeByte('\n');
    }
};

fn rectFloats(rect: flow.Rect) [4]f32 {
    return .{ float(rect.x), float(rect.y), float(rect.width), float(rect.height) };
}

fn float(value: u32) f32 {
    return @floatFromInt(value);
}

fn load(engine: *live.Engine, input: []const u8) !void {
    @memcpy(engine.staging[0..input.len], input);
    if (engine.load(input.len) != .loaded) return error.DocumentRejected;
}

test "Burin paint, hit testing, and agent action use the same live frame" {
    const gpa = std.testing.allocator;
    const engine = try gpa.create(live.Engine);
    defer gpa.destroy(engine);
    engine.* = .{};
    const frame = try gpa.create(Frame);
    defer gpa.destroy(frame);
    frame.* = .{};

    try load(engine, "<h1>Schedule</h1><form><button disabled>Closed</button><button>Confirm shift</button></form>");
    try frame.capture(engine, .{ .width = 312, .height = 150, .cell_width = 9, .line_height = 17 });
    try std.testing.expectEqual(@as(usize, 1), frame.action_count);
    const action = frame.actions[0];
    const node = engine.displayNode(action.id - 1).?;
    try std.testing.expectEqualStrings("Confirm shift", node.text);
    try std.testing.expectEqual(node.action, frame.hitAction(action.rect.x, action.rect.y));
    try std.testing.expect(frame.hitAction(action.rect.x + action.rect.width, action.rect.y) == null);

    var svg: std.Io.Writer.Allocating = .init(gpa);
    defer svg.deinit();
    try frame.writeSvg(&svg.writer);
    try std.testing.expect(std.mem.find(u8, svg.written(), "<svg ") != null);
    try std.testing.expect(std.mem.find(u8, svg.written(), "<use data-kind=\"glyph\"") != null);
    var geometry: std.Io.Writer.Allocating = .init(gpa);
    defer geometry.deinit();
    try frame.writeGeometry(&geometry.writer);
    try std.testing.expect(std.mem.find(u8, geometry.written(), "\"generation\":1") != null);
    const rev = frame.generation;
    try load(engine, "<h1>Updated</h1><form><button disabled>Closed</button><button>Confirm shift</button></form>");
    try std.testing.expectEqual(.stale, engine.act(rev, action.id));
    try frame.capture(engine, .{ .width = 312, .height = 150 });
    try std.testing.expectEqual(action.id, frame.actions[0].id);
    try std.testing.expectEqual(.applied, engine.act(frame.generation, frame.actions[0].id));
    try frame.capture(engine, .{ .width = 312, .height = 150 });
    try std.testing.expectEqual(@as(usize, 0), frame.action_count);
}

test "scroll clips interaction geometry and invalid input does not publish a frame" {
    const gpa = std.testing.allocator;
    const engine = try gpa.create(live.Engine);
    defer gpa.destroy(engine);
    engine.* = .{};
    const frame = try gpa.create(Frame);
    defer gpa.destroy(frame);
    frame.* = .{};

    try load(engine, "<button>Action</button>");
    try frame.capture(engine, .{ .width = 180, .height = 15, .scroll_y = 20 });
    const hit = frame.actions[0];
    try std.testing.expectEqual(@as(u32, 0), hit.rect.y);
    try std.testing.expectEqual(@as(u32, 12), hit.rect.height);
    try std.testing.expectEqual(@as(?u32, null), frame.hitAction(hit.rect.x, 12));
    try load(engine, "<h1>Volunteer €</h1>");
    try std.testing.expectError(error.UnsupportedText, frame.capture(engine, .{ .width = 180, .height = 90 }));
    try std.testing.expectEqual(@as(?u32, null), frame.hitAction(8, 0));
    var written: [20]u8 = undefined;
    var sink: std.Io.Writer = .fixed(&written);
    try std.testing.expectError(error.NoPaintedFrame, frame.writeSvg(&sink));
    try std.testing.expectEqual(@as(usize, 0), sink.buffered().len);
}

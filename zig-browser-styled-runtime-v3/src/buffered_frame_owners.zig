const std = @import("std");
const layout = @import("layout");

pub const Key = struct { slot: usize, source: u32, geometry_id: u32 };
pub const Aperture = struct { width: u32, height: u32, scroll_y: u32 };
pub const ActionInput = struct { name: []const u8, token: ?[]const u8 };
pub const Control = enum { none, disabled, observed_control };
pub const Input = struct {
    key: Key,
    paint_order: i64,
    geometry: layout.Box,
    lines: []const layout.Line,
    label: []const u8,
    control: Control,
    action: ?ActionInput,
};
pub const Limits = struct { owners: usize, lines: usize, text_bytes: usize, actions: usize, total_bytes: usize, work: usize };
const Span = struct { start: usize, len: usize };
const Owner = struct {
    key: Key,
    paint_order: i64,
    geometry: layout.Box,
    label: Span,
    // Accessibility visibility is not inferred from an offscreen DOM
    // control. Its stable owner and text remain available, not its hit.
    control: Control,
    action: ?struct { name: Span, token: ?Span },
};
pub const Action = struct {
    key: Key,
    generation: u32,
    name: []const u8,
    token: ?[]const u8,
    rect: layout.Rect,
    vertical_64: ?layout.VerticalGeometry,
};

/// This owns only native logical geometry, labels and action metadata.
/// It grants no CSS ink, navigation, or higher Frame publication.
pub const Buffer = struct {
    owners: []Owner,
    lines: []layout.Line,
    bytes: []u8,
    order: []usize,
    generation: u32,
    aperture: Aperture,
    result: layout.Result,
    action_limit: usize,
    owner_used: usize = 0,
    line_used: usize = 0,
    byte_used: usize = 0,
    action_used: usize = 0,
    sealed: bool = false,

    pub fn init(a: std.mem.Allocator, aperture: Aperture, generation: u32, result: layout.Result, text_capacity: usize, limits: Limits) !Buffer {
        if (generation == 0 or aperture.width == 0 or aperture.height == 0 or aperture.width > layout.max_viewport_axis or
            aperture.height > layout.max_viewport_axis or aperture.scroll_y > layout.max_document_height or
            result.document_height > layout.max_document_height)
            return error.UnprovedBufferedOwner;
        const end_limit = @as(u64, layout.max_document_height) * layout.subpixels_per_px;
        if (result.document_height_64) |exact| {
            if (exact > end_limit or layout.ceilPx(exact) != result.document_height)
                return error.UnprovedBufferedOwner;
        }
        if (result.visible_child_overflow_end_64) |end| {
            if (end > end_limit) return error.UnprovedBufferedOwner;
        }
        const count = result.boxes_written;
        const rows = std.math.mul(usize, count, @sizeOf(Owner) + @sizeOf(usize)) catch return error.BufferedFrameCapacity;
        const line_bytes = std.math.mul(usize, result.lines_written, @sizeOf(layout.Line)) catch return error.BufferedFrameCapacity;
        const total = std.math.add(usize, rows, line_bytes) catch return error.BufferedFrameCapacity;
        const all_bytes = std.math.add(usize, total, text_capacity) catch return error.BufferedFrameCapacity;
        const levels: usize = @bitSizeOf(usize) - @as(usize, @clz(count));
        const sort_work = std.math.mul(usize, count, 8 * (levels + 1)) catch return error.BufferedFrameCapacity;
        const hit_work = std.math.mul(usize, count, @min(limits.actions, count)) catch return error.BufferedFrameCapacity;
        const phase_work = std.math.add(usize, sort_work, hit_work) catch return error.BufferedFrameCapacity;
        const work = std.math.add(usize, phase_work, all_bytes) catch return error.BufferedFrameCapacity;
        if (count > limits.owners or result.lines_written > limits.lines or text_capacity > limits.text_bytes or
            all_bytes > limits.total_bytes or work > limits.work)
            return error.BufferedFrameCapacity;
        const owners = try a.alloc(Owner, count);
        errdefer a.free(owners);
        const lines = try a.alloc(layout.Line, result.lines_written);
        errdefer a.free(lines);
        const bytes = try a.alloc(u8, text_capacity);
        errdefer a.free(bytes);
        return .{
            .owners = owners,
            .lines = lines,
            .bytes = bytes,
            .order = try a.alloc(usize, count),
            .generation = generation,
            .aperture = aperture,
            .result = result,
            .action_limit = limits.actions,
        };
    }

    pub fn deinit(self: *Buffer, a: std.mem.Allocator) void {
        a.free(self.order);
        a.free(self.bytes);
        a.free(self.lines);
        a.free(self.owners);
        self.* = undefined;
    }

    fn put(self: *Buffer, bytes: []const u8) Span {
        const span: Span = .{ .start = self.byte_used, .len = bytes.len };
        @memcpy(self.bytes[span.start..][0..span.len], bytes);
        self.byte_used += span.len;
        return span;
    }

    pub fn append(self: *Buffer, input: Input) !void {
        if (self.sealed or self.owner_used == self.owners.len) return error.BufferedFrameCapacity;
        const key = input.key;
        const g = input.geometry;
        if (key.slot != self.owner_used or key.source == 0 or key.geometry_id != key.source or key.geometry_id != g.id or
            (key.slot != 0 and key.source <= self.owners[key.slot - 1].key.source) or
            g.continuations != null or g.visible_text_overflow or g.horizontal != null or
            g.rect.x > self.aperture.width or g.rect.width > self.aperture.width - g.rect.x or
            g.rect.y > layout.max_document_height or g.rect.height > layout.max_document_height - g.rect.y)
            return error.UnprovedBufferedOwner;
        if (g.precise) |v| if (@as(u64, v.y_64) + v.height_64 > @as(u64, layout.max_document_height) * layout.subpixels_per_px)
            return error.UnprovedBufferedOwner;
        const clip = layout.clipVertical(g.rect, g.precise, self.aperture.height, self.aperture.scroll_y);
        if (!std.meta.eql(g.visible, if (clip) |c| c.rect else null) or
            !std.meta.eql(g.visible_precise, if (clip) |c| c.precise else null)) return error.UnprovedBufferedOwner;
        if (g.actionable and (g.visible == null or input.control != .observed_control)) return error.UnprovedBufferedAction;
        if (input.action != null and !g.actionable) return error.UnprovedBufferedAction;
        if (input.action != null and self.action_used == self.action_limit) return error.BufferedFrameCapacity;
        if (g.line_count != input.lines.len or input.lines.len > self.lines.len - self.line_used or
            (g.line_count != 0 and g.first_line != self.line_used))
            return error.UnprovedBufferedOwner;
        var prior: usize = 0;
        for (input.lines) |line| {
            if (line.node_id != key.geometry_id or line.byte_start < prior or line.byte_end < line.byte_start or line.byte_end > input.label.len)
                return error.UnprovedBufferedOwner;
            prior = line.byte_end;
        }
        var needed = input.label.len;
        if (input.action) |action| {
            needed = std.math.add(usize, needed, action.name.len) catch return error.BufferedFrameCapacity;
            if (action.token) |token| needed = std.math.add(usize, needed, token.len) catch return error.BufferedFrameCapacity;
        }
        if (needed > self.bytes.len - self.byte_used) return error.BufferedFrameCapacity;

        // Everything above preflights this row before mutating any cursor.
        const label_span = self.put(input.label);
        const action = if (input.action) |act| value: {
            const name = self.put(act.name);
            const token = if (act.token) |t| self.put(t) else null;
            self.action_used += 1;
            break :value @as(@FieldType(Owner, "action"), .{ .name = name, .token = token });
        } else null;
        @memcpy(self.lines[self.line_used..][0..input.lines.len], input.lines);
        self.line_used += input.lines.len;
        self.owners[self.owner_used] = .{
            .key = key,
            .paint_order = input.paint_order,
            .geometry = g,
            .label = label_span,
            .control = input.control,
            .action = action,
        };
        self.owner_used += 1;
    }

    fn earlier(owners: []const Owner, a: usize, b: usize) bool {
        const x = owners[a].paint_order;
        const y = owners[b].paint_order;
        return x < y or (x == y and a < b);
    }

    pub fn seal(self: *Buffer) !void {
        if (self.sealed or self.owner_used != self.owners.len or self.line_used != self.lines.len)
            return error.IncompleteBufferedFrame;
        for (self.owners) |*row| if (row.action != null) {
            const rect = row.geometry.visible.?;
            const y = if (row.geometry.visible_precise) |v| (v.y_64 + 63) / 64 else rect.y;
            const hit = self.findHit(rect.x, y) orelse return error.UnprovedBufferedAction;
            if (!std.meta.eql(hit, row.key)) return error.UnprovedBufferedAction;
        };
        for (self.order, 0..) |*slot, i| slot.* = i;
        // Unique (paint_order, original slot) comparator preserves the old
        // tie order with a bounded heap, not a truncated aperture slice.
        std.sort.heap(usize, self.order, @as([]const Owner, self.owners), earlier);
        self.sealed = true;
    }

    fn findHit(self: *const Buffer, x: u32, y: u32) ?Key {
        for (self.owners) |*row| if (row.geometry.actionable and row.geometry.containsVisible(x, y))
            return row.key;
        return null;
    }

    pub fn presentation(self: *const Buffer, aperture: Aperture, generation: u32) !View {
        if (!self.sealed or generation != self.generation or !std.meta.eql(aperture, self.aperture))
            return error.UnprovedBufferedAperture;
        return .{ .owner_buffer = self };
    }

    pub const View = struct {
        owner_buffer: *const Buffer,

        pub fn paintOrder(self: View) []const usize {
            return self.owner_buffer.order;
        }

        pub fn ownerKey(self: View, slot: usize) !Key {
            if (slot >= self.owner_buffer.owners.len) return error.UnprovedBufferedOwner;
            return self.owner_buffer.owners[slot].key;
        }

        pub fn extent(self: View) layout.Result {
            return self.owner_buffer.result;
        }

        pub fn geometry(self: View, key: Key) !*const layout.Box {
            if (key.slot >= self.owner_buffer.owners.len) return error.UnprovedBufferedOwner;
            const row = &self.owner_buffer.owners[key.slot];
            if (!std.meta.eql(row.key, key)) return error.UnprovedBufferedOwner;
            return &row.geometry;
        }

        fn text(self: View, span: Span) []const u8 {
            return self.owner_buffer.bytes[span.start..][0..span.len];
        }

        pub fn label(self: View, key: Key) ![]const u8 {
            _ = try self.geometry(key);
            return self.text(self.owner_buffer.owners[key.slot].label);
        }

        pub fn lineRange(self: View, key: Key) ![]const layout.Line {
            const box = try self.geometry(key);
            if (box.line_count == 0) return &.{};
            return self.owner_buffer.lines[box.first_line..][0..box.line_count];
        }

        pub fn actionAt(self: View, ordered_index: usize) ?Action {
            if (ordered_index >= self.owner_buffer.order.len) return null;
            const row = &self.owner_buffer.owners[self.owner_buffer.order[ordered_index]];
            const action = row.action orelse return null;
            return .{
                .key = row.key,
                .generation = self.owner_buffer.generation,
                .name = self.text(action.name),
                .token = if (action.token) |t| self.text(t) else null,
                .rect = row.geometry.visible.?,
                .vertical_64 = row.geometry.visible_precise,
            };
        }

        pub fn hit(self: View, x: u32, y: u32) ?Key {
            // Current ordinary hit traversal is source slot order, not paint
            // order, and gated by actual measured actionable rectangles.
            return self.owner_buffer.findHit(x, y);
        }
    };
};

test "bounded frame schema retains all 263 geometry owners and orders two real aperture actions" {
    const a = std.testing.allocator;
    const count: usize = 263;
    const aperture: Aperture = .{ .width = 360, .height = 120, .scroll_y = 1000 };
    const limits: Limits = .{ .owners = count, .lines = 0, .text_bytes = 64, .actions = 2, .total_bytes = 512 * 1024, .work = 1024 * 1024 };
    const result: layout.Result = .{ .boxes_written = count, .lines_written = 0, .document_height = 1450, .document_height_64 = 1450 * 64 };
    var staged = try Buffer.init(a, aperture, 17, result, 64, limits);
    defer staged.deinit(a);
    for (0..count) |slot| {
        const id: u32 = @intCast(slot + 1);
        const enabled = slot >= count - 2;
        const rect: layout.Rect = .{
            .x = 0,
            .y = if (enabled) @intCast(1026 + (slot - (count - 2)) * 24) else @intCast(slot * 2),
            .width = 120,
            .height = 8,
        };
        const clip = layout.clipVertical(rect, null, aperture.height, aperture.scroll_y);
        const label: []const u8 = if (slot == count - 2) "earlier" else if (enabled) "later" else "";
        const input: Input = .{
            .key = .{ .slot = slot, .source = id, .geometry_id = id },
            .paint_order = if (slot == count - 2) 5 else 0,
            .geometry = .{ .id = id, .rect = rect, .visible = if (clip) |c| c.rect else null, .first_line = 0, .line_count = 0, .actionable = enabled },
            .lines = &.{},
            .label = label,
            .control = if (enabled) .observed_control else .none,
            .action = if (enabled) .{ .name = label, .token = "proof" } else null,
        };
        if (slot == count - 1) {
            var wrong = input;
            wrong.key.source -= 1;
            try std.testing.expectError(error.UnprovedBufferedOwner, staged.append(wrong));
            try std.testing.expectError(error.IncompleteBufferedFrame, staged.seal());
            try std.testing.expectError(error.UnprovedBufferedAperture, staged.presentation(aperture, 17));
        }
        try staged.append(input);
    }
    try staged.seal();
    const view = try staged.presentation(aperture, 17);
    try std.testing.expectEqual(count, view.paintOrder().len);
    try std.testing.expectEqual(@as(usize, count - 1), view.paintOrder()[count - 2]);
    try std.testing.expectEqual(@as(usize, count - 2), view.paintOrder()[count - 1]);
    try std.testing.expectEqualDeep(result, view.extent());
    const key = try view.ownerKey(0);
    try std.testing.expectEqual(Key{ .slot = 0, .source = 1, .geometry_id = 1 }, key);
    const early_owner = try view.geometry(key);
    try std.testing.expect(early_owner.visible == null);
    try std.testing.expectEqual(@as(u32, 0), early_owner.rect.y);
    try std.testing.expectEqualStrings("later", view.actionAt(count - 2).?.name);
    try std.testing.expectEqualStrings("earlier", view.actionAt(count - 1).?.name);
    try std.testing.expectEqual(@as(u32, count - 1), view.hit(5, 27).?.source);
}

test "overlapping action ownership cannot seal a partial publication" {
    const a = std.testing.allocator;
    const aperture: Aperture = .{ .width = 100, .height = 100, .scroll_y = 0 };
    const limits: Limits = .{ .owners = 2, .lines = 0, .text_bytes = 16, .actions = 2, .total_bytes = 8192, .work = 8192 };
    const result: layout.Result = .{ .boxes_written = 2, .lines_written = 0, .document_height = 100 };
    var staged = try Buffer.init(a, aperture, 4, result, 16, limits);
    defer staged.deinit(a);
    const rect: layout.Rect = .{ .x = 10, .y = 10, .width = 12, .height = 12 };
    for (0..2) |slot| {
        const id: u32 = @intCast(slot + 1);
        try staged.append(.{
            .key = .{ .slot = slot, .source = id, .geometry_id = id },
            .paint_order = @intCast(slot),
            .geometry = .{ .id = id, .rect = rect, .visible = rect, .first_line = 0, .line_count = 0, .actionable = true },
            .lines = &.{},
            .label = "act",
            .control = .observed_control,
            .action = .{ .name = "act", .token = null },
        });
    }
    try std.testing.expectError(error.UnprovedBufferedAction, staged.seal());
    try std.testing.expectError(error.UnprovedBufferedAperture, staged.presentation(aperture, 4));
}

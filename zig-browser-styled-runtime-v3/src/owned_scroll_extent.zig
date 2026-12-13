//! Certified normal in-flow extent for the narrow pinned action-aware scroll.
//! Intake proves normal flow plus at most one opaque viewport-fixed leaf.
const std = @import("std");
const intake = @import("intake");
const layout = @import("layout");
const root = @import("root_scroll_extent.zig");

pub const Certified = struct {
    max_y: u32,
    vertical_flow: [32]u8,
    keyboard_roster: ?FocusRoster = null,
};

pub const FocusRoster = struct {
    const Owner = struct {
        id: u32,
        rect: layout.Rect,
        href_buf: [512]u8 = undefined,
        href_len: usize,

        pub fn href(self: *const Owner) []const u8 {
            return self.href_buf[0..self.href_len];
        }
    };

    buf: [16]Owner = undefined,
    count: usize = 0,

    pub fn entries(self: *const FocusRoster) []const Owner {
        return self.buf[0..self.count];
    }

    fn append(self: *FocusRoster, id: u32, rect: layout.Rect, href: []const u8) !void {
        if (self.count == self.buf.len or href.len > @sizeOf([512]u8))
            return error.UnsupportedOwnedKeyboardRoster;
        self.buf[self.count] = .{ .id = id, .rect = rect, .href_len = href.len };
        @memcpy(self.buf[self.count].href_buf[0..href.len], href);
        self.count += 1;
    }
};

const Hash = std.crypto.hash.sha2.Sha256;

fn hashLength(hash: *Hash, value: u32) void {
    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, value, .little);
    hash.update(&bytes);
}

pub fn certify(page: *const intake.Frame, options: layout.Options, keyboard_scroll: bool) !Certified {
    const body = page.body_geometry orelse return error.UnsupportedOwnedScrollExtent;
    const body_used = page.body_geometry_precision orelse layout.VerticalGeometry.fromRect(body);
    const unit = layout.subpixels_per_px;
    const flow_end = page.result.document_height_64 orelse page.result.document_height * unit;
    if (body.x != 0 or body.width != options.width or body_used.y_64 != 0 or body_used.height_64 != flow_end or
        page.backdrops.count != 0 or page.badge_source_paint != null or page.result.visible_child_overflow_end_64 != null)
        return error.UnsupportedOwnedScrollExtent;

    var extent = try root.Extent.init(options.width, options.height);
    try extent.add(.{ .root_flow_end_64 = flow_end });
    var flow = Hash.init(.{});
    hashLength(&flow, flow_end);
    const boxes = page.boxes[0..page.result.boxes_written];
    var fixed_seen = false;
    var roster: FocusRoster = .{};
    for (boxes, 0..) |item, i| {
        const geometry = item.geometry;
        const rect = geometry.rect;
        if (keyboard_scroll) if (page.navigationHref(i)) |href| {
            // The intake proved these are direct selectable source anchors.
            // These boxes are not presentation/agent pointer targets.
            try roster.append(item.source_node, rect, href);
        };
        const used = geometry.precise orelse layout.VerticalGeometry.fromRect(rect);
        if (geometry.horizontal != null or geometry.continuations != null or item.control or
            (!item.programmatic_viewport_fixed and @as(i64, used.y_64) + used.height_64 > flow_end))
            return error.UnsupportedOwnedScrollExtent;
        const bounds: root.Box = .{
            .x0 = @as(i64, rect.x) * unit,
            .x1 = (@as(i64, rect.x) + rect.width) * unit,
            .y0 = used.y_64,
            .y1 = @as(i64, used.y_64) + used.height_64,
        };
        if (item.programmatic_viewport_fixed) {
            const scroll_top = @as(i64, options.scroll_y) * unit;
            if (fixed_seen or geometry.actionable or geometry.line_count != 0 or geometry.precise != null or
                bounds.x0 < 0 or bounds.x0 >= bounds.x1 or bounds.x1 > @as(i64, options.width) * unit or
                bounds.y0 < scroll_top or bounds.y0 >= bounds.y1 or
                bounds.y1 > scroll_top + @as(i64, options.height) * unit)
                return error.UnsupportedOwnedScrollFixed;
            for (boxes) |candidate| {
                const r = candidate.geometry.rect;
                // No opaque fixed paint over any part of any actionable
                // x-band at any offset. The hit protocol has no z-map.
                if (candidate.geometry.actionable and bounds.x0 < (@as(i64, r.x) + r.width) * unit and
                    @as(i64, r.x) * unit < bounds.x1)
                    return error.UnsupportedOwnedScrollFixed;
            }
            fixed_seen = true;
            try extent.add(.{ .viewport_fixed = bounds });
        } else {
            // Only in-flow anchors matter to the resize certification.
            // Include source-ordered y/height, not scroll-dependent clipping.
            flow.update("box:");
            hashLength(&flow, item.source_node);
            hashLength(&flow, used.y_64);
            hashLength(&flow, used.height_64);
            try extent.add(.{ .root_propagated = bounds });
        }
    }
    for (page.lines[0..page.result.lines_written]) |line| {
        const rect = line.rect;
        flow.update("line:");
        hashLength(&flow, line.node_id);
        hashLength(&flow, @intCast(line.byte_start));
        hashLength(&flow, @intCast(line.byte_end));
        if (line.font) |font| {
            flow.update("typed:");
            hashLength(&flow, font.top_64);
            hashLength(&flow, font.line_height_64);
        }
        hashLength(&flow, rect.y);
        hashLength(&flow, rect.height);
        if ((@as(i64, rect.y) + rect.height) * unit > flow_end)
            return error.UnsupportedOwnedScrollExtent;
        try extent.add(.{ .root_propagated = .{
            .x0 = @as(i64, rect.x) * unit,
            .x1 = (@as(i64, rect.x) + rect.width) * unit,
            .y0 = @as(i64, rect.y) * unit,
            .y1 = (@as(i64, rect.y) + rect.height) * unit,
        } });
    }
    const range = try extent.finishPinnedDpr1();
    _ = try range.exactOffset(options.scroll_y);
    return .{ .max_y = range.max_scroll_y, .vertical_flow = flow.finalResult(), .keyboard_roster = if (keyboard_scroll) roster else null };
}

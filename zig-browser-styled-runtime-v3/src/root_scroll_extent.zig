//! Narrow geometry seam for a future linked host-programmatic-scroll
//! snapshot. The intake caller must first prove viewport ownership,
//! immutable no-pointer/focus state, and supply one record for each
//! potentially scrollable contributor. This does not process wheel input.
const std = @import("std");
const unit = 64;

pub const Box = struct {
    x0: i64,
    y0: i64,
    x1: i64,
    y1: i64,

    fn ordered(self: Box) bool {
        return self.x0 <= self.x1 and self.y0 <= self.y1;
    }

    fn contains(self: Box, nested: Box) bool {
        return self.x0 <= nested.x0 and self.y0 <= nested.y0 and
            self.x1 >= nested.x1 and self.y1 >= nested.y1;
    }
};

pub const Contribution = union(enum) {
    /// Normal-flow root-y overflow already resolved by layout (including
    /// independently proved end margins/padding) rather than a body-box guess.
    root_flow_end_64: i64,
    /// Box with proved root-propagated overflow; include the full measured
    /// overflow box, not only border paint. No transforms, clipping ancestry,
    /// fragmentation, legacy relative-offset reduction, or scroll chaining.
    root_propagated: Box,
    /// Only in-flow sticky normal geometry contributes in this lane.
    /// Positioned overflow must remain inside the proved containing range.
    contained_sticky: struct { normal: Box, resolved: Box, enclosing: Box },
    /// A proved initial containing-block fixed subtree is not root scrolling
    /// content. A transform-established fixed containing block is not this case.
    viewport_fixed: Box,
    /// Independent scrollport with no effective overflow; all actual
    /// scrolling contributions are proved to lie inside its padding box.
    fit_scrollport: struct { border: Box, padding: Box, contents: Box },
    unproved,
};

pub const Range = struct {
    scrolling_height: u32,
    max_scroll_y: u32,

    /// Native fixed-offset snapshots deliberately refuse an impossible
    /// requested coordinate; a later host scrollTo API may clamp explicitly.
    pub fn exactOffset(self: Range, requested: u32) !u32 {
        if (requested > self.max_scroll_y) return error.UnsupportedRootScrollOffset;
        return requested;
    }
};

pub const Extent = struct {
    width_64: i64,
    height: u32,
    end_64: i64,
    has_flow: bool = false,

    pub fn init(viewport_width: u32, viewport_height: u32) !Extent {
        if (viewport_width == 0 or viewport_height == 0 or viewport_width > 4096 or viewport_height > 4096)
            return error.UnsupportedRootScrollExtent;
        return .{ .width_64 = @as(i64, viewport_width) * unit, .height = viewport_height, .end_64 = @as(i64, viewport_height) * unit };
    }

    fn rootBox(self: *Extent, box: Box) !void {
        if (!box.ordered() or box.x0 < 0 or box.x1 > self.width_64 or box.y0 < 0)
            return error.UnsupportedRootScrollExtent;
        self.end_64 = @max(self.end_64, box.y1);
    }

    pub fn add(self: *Extent, used: Contribution) !void {
        switch (used) {
            .root_flow_end_64 => |end| {
                if (self.has_flow or end < 0) return error.UnsupportedRootScrollExtent;
                self.has_flow = true;
                self.end_64 = @max(self.end_64, end);
            },
            .root_propagated => |box| try self.rootBox(box),
            .contained_sticky => |sticky| {
                if (!sticky.enclosing.ordered() or !sticky.resolved.ordered() or
                    !sticky.enclosing.contains(sticky.normal) or !sticky.enclosing.contains(sticky.resolved))
                    return error.UnsupportedRootScrollExtent;
                try self.rootBox(sticky.normal);
            },
            .viewport_fixed => |box| if (!box.ordered()) return error.UnsupportedRootScrollExtent,
            .fit_scrollport => |scrollport| {
                if (!scrollport.padding.ordered() or !scrollport.contents.ordered() or
                    !scrollport.border.contains(scrollport.padding) or !scrollport.padding.contains(scrollport.contents))
                    return error.UnsupportedRootScrollExtent;
                try self.rootBox(scrollport.border);
            },
            .unproved => return error.UnsupportedRootScrollExtent,
        }
    }

    pub fn finishPinnedDpr1(self: Extent) !Range {
        if (!self.has_flow) return error.UnsupportedRootScrollExtent;
        const axis = try @import("layout").root_scroll_axis.pinnedDpr1(self.end_64, self.height);
        return .{ .scrolling_height = axis.scrolling_height, .max_scroll_y = axis.max_scroll_y };
    }

    pub fn finish(self: Extent) !Range {
        // Fractional bottom scrolling and scrollbar-dependent horizontal
        // propagation need their own Chromium witnesses; do not round away
        // the distinction in this first contract.
        if (!self.has_flow or @mod(self.end_64, unit) != 0 or self.end_64 > 16_777_216 * unit)
            return error.UnsupportedRootScrollExtent;
        const height: u32 = @intCast(@divExact(self.end_64, unit));
        return .{ .scrolling_height = height, .max_scroll_y = height - self.height };
    }
};

fn rect(x0: u32, y0: u32, x1: u32, y1: u32) Box {
    return .{ .x0 = @as(i64, x0) * unit, .y0 = @as(i64, y0) * unit, .x1 = @as(i64, x1) * unit, .y1 = @as(i64, y1) * unit };
}

test "normal flow stays authoritative when fixed paint and contained sticky move" {
    var extent = try Extent.init(1280, 480);
    try extent.add(.{ .root_flow_end_64 = 708 * unit });
    try extent.add(.{ .contained_sticky = .{ .normal = rect(0, 0, 1280, 48), .resolved = rect(0, 228, 1280, 276), .enclosing = rect(0, 0, 1280, 708) } });
    try extent.add(.{ .viewport_fixed = rect(1120, 680, 1264, 1500) });
    try extent.add(.{ .fit_scrollport = .{ .border = rect(0, 48, 230, 480), .padding = rect(2, 50, 228, 478), .contents = rect(10, 58, 210, 420) } });
    const range = try extent.finish();
    try std.testing.expectEqual(Range{ .scrolling_height = 708, .max_scroll_y = 228 }, range);
    try std.testing.expectEqual(@as(u32, 228), try range.exactOffset(228));
    try std.testing.expectError(error.UnsupportedRootScrollOffset, range.exactOffset(229));
}

test "root-propagated overflow contributes beyond ordinary flow" {
    var extent = try Extent.init(100, 80);
    try extent.add(.{ .root_flow_end_64 = 120 * unit });
    try extent.add(.{ .root_propagated = rect(5, 90, 90, 170) });
    try std.testing.expectEqual(Range{ .scrolling_height = 170, .max_scroll_y = 90 }, try extent.finish());
}

test "dynamic scrollport, protruding sticky, cross-axis overflow fail without changing extent" {
    var extent = try Extent.init(100, 80);
    try extent.add(.{ .root_flow_end_64 = 120 * unit });
    try std.testing.expectError(error.UnsupportedRootScrollExtent, extent.add(.{ .fit_scrollport = .{ .border = rect(0, 0, 100, 50), .padding = rect(2, 2, 98, 48), .contents = rect(5, 30, 90, 49) } }));
    try std.testing.expectError(error.UnsupportedRootScrollExtent, extent.add(.{ .contained_sticky = .{ .normal = rect(5, 30, 90, 48), .resolved = rect(5, 31, 90, 49), .enclosing = rect(0, 0, 100, 48) } }));
    try std.testing.expectError(error.UnsupportedRootScrollExtent, extent.add(.{ .root_propagated = rect(5, 30, 101, 240) }));
    try std.testing.expectEqual(Range{ .scrolling_height = 120, .max_scroll_y = 40 }, try extent.finish());
}

test "flow absence and fractional final extent are not rounded into proof" {
    var extent = try Extent.init(100, 80);
    try std.testing.expectError(error.UnsupportedRootScrollExtent, extent.finish());
    try extent.add(.{ .root_flow_end_64 = 120 * unit + 16 });
    try std.testing.expectError(error.UnsupportedRootScrollExtent, extent.finish());
}

test "fit scrollport contributes its border, not the smaller padding box" {
    var extent = try Extent.init(100, 80);
    try extent.add(.{ .root_flow_end_64 = 120 * unit });
    try extent.add(.{ .fit_scrollport = .{ .border = rect(0, 90, 100, 150), .padding = rect(2, 92, 98, 148), .contents = rect(2, 92, 96, 145) } });
    try std.testing.expectEqual(Range{ .scrolling_height = 150, .max_scroll_y = 70 }, try extent.finish());
}

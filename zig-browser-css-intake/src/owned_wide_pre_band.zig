//! Native device-band proof inside a finalized rounded PRE padding edge.
//! One border-box background and one opaque physical start edge. No
//! coverage approximation, arbitrary clips, additional layers or scroll.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const attach = @import("source_attachment.zig");
const u = layout.subpixels_per_px;
pub const hold = error.UnprovedWidePreBand;
pub const Rect64 = attach.Rect64;
pub const Device = layout.Rect;
pub const Source = struct {
    slot: usize,
    node: u32,
    port_slot: usize,
    port_node: u32,
    rank: i64,
    edge_width_px: u32,
    background: cascade.ColorCSSOM.WideInk,
    rail: cascade.ColorCSSOM.WideInk,
};

pub const Store = struct {
    const limit = 12;
    items: [limit]Source = undefined,
    count: usize = 0,

    pub fn put(s: *Store, item: Source) !void {
        if (s.count == s.items.len or item.node == 0 or item.port_node == 0 or item.port_node >= item.node or
            item.port_slot >= item.slot or item.edge_width_px == 0 or item.edge_width_px > 32 or
            item.rail.alpha != 1 or item.rail.opaqueSdrSourceOver() == null or item.background.alpha <= 0 or
            item.background.opaqueSdrSourceOver() == null or s.at(item.slot) != null) return hold;
        for (s.items[0..s.count]) |x| if (x.node == item.node) return hold;
        s.items[s.count] = item;
        s.count += 1;
    }

    pub fn at(s: *const Store, slot: usize) ?*const Source {
        for (s.items[0..s.count]) |*x| if (x.slot == slot) return x;
        return null;
    }
};

pub const Placed = struct {
    full: Device,
    edge: Device,
    background: cascade.ColorCSSOM.OpaqueSdrSourceOver,
    rail: cascade.ColorCSSOM.OpaqueSdrSourceOver,

    pub fn settle(p: *const Placed, prior: [3]u8) ![2][3]u8 {
        // An opaque edge overwrites its underlying fill exactly; no
        // quantized translucent intermediate can affect this band.
        return .{ p.background.sample(prior, 65535) orelse return hold, p.rail.sample(prior, 65535) orelse return hold };
    }
};

fn add(a: u32, b: u32) !u32 {
    return std.math.add(u32, a, b) catch hold;
}

fn snap(a: u32) !u32 {
    return (try add(a, u / 2)) / u;
}

/// Both layout boxes and the emitted scroll glyph clip are supplied from
/// the actual same Frame/ordered paint event, not an adjacent document.
/// The stock rounded padding edge snaps once and spans the entire band
/// here. Curved intersections and slanted/fractional y remain unresolved.
pub fn place(source: *const Source, row: Rect64, port: Rect64, physical_port: Device, uniform_radius: f64, options: layout.Options) !Placed {
    if (row.x != port.x or row.width < port.width or row.y <= port.y or row.height == 0 or
        port.width == 0 or port.height == 0 or row.y % u != 0 or row.height % u != 0 or
        port.y % u != 0 or port.height % u != 0 or options.scroll_y != 0 or
        !std.math.isFinite(uniform_radius) or uniform_radius <= 0 or uniform_radius > 64 or
        source.rail.alpha != 1) return hold;
    const y = row.y / u;
    const h = row.height / u;
    const right = try snap(try add(port.x, port.width));
    const left = try snap(port.x);
    const vertical_top = port.y / u;
    const vertical_bottom = try add(vertical_top, port.height / u);
    const bottom = try add(y, h);
    const safe_corner = @as(u32, @intFromFloat(@ceil(uniform_radius))) + 1;
    const guard_top = try add(vertical_top, safe_corner);
    const guard_bottom = try add(bottom, safe_corner);
    if (right <= left or try add(left, source.edge_width_px) >= right or
        right > options.width or bottom > options.height or h > 128 or right - left > 1024 or
        y < guard_top or guard_bottom > vertical_bottom or
        !std.meta.eql(physical_port, Device{ .x = left, .y = vertical_top, .width = right - left, .height = vertical_bottom - vertical_top }))
        return hold;
    const edge_end = try snap(try add(row.x, std.math.mul(u32, source.edge_width_px, u) catch return hold));
    if (edge_end != try add(left, source.edge_width_px)) return hold;
    return .{
        .full = .{ .x = left, .y = y, .width = right - left, .height = h },
        .edge = .{ .x = left, .y = y, .width = edge_end - left, .height = h },
        .background = source.background.opaqueSdrSourceOver() orelse return hold,
        .rail = source.rail.opaqueSdrSourceOver() orelse return hold,
    };
}

test "initial stock-radius band is snapped by real port and composes pigment after actual prior" {
    const source: Source = .{
        .slot = 7,
        .node = 22,
        .port_slot = 4,
        .port_node = 18,
        .rank = 22,
        .edge_width_px = 2,
        .background = cascade.ColorCSSOM.resolveWideInk("color-mix(in oklab, lab(80.3307 -20.2945 -31.385) 15%, transparent)", .{}).?,
        .rail = cascade.ColorCSSOM.resolveWideInk("lab(70.687 -23.6078 -45.9483)", .{}).?,
    };
    const port = Rect64{ .x = 742 * u + 26, .y = 863 * u, .width = 470 * u - 26, .height = 200 * u };
    var row = Rect64{ .x = port.x, .y = 903 * u, .width = port.width + 8 * u, .height = 20 * u };
    const aperture: Device = .{ .x = 742, .width = 470, .y = 863, .height = 200 };
    const options: layout.Options = .{ .width = 1280, .height = 1000 };
    const p = try place(&source, row, port, aperture, 8, options);
    try std.testing.expectEqual(Device{ .x = 742, .y = 903, .width = 470, .height = 20 }, p.full);
    try std.testing.expectEqual(Device{ .x = 742, .y = 903, .width = 2, .height = 20 }, p.edge);
    const dark = try p.settle(.{ 7, 13, 23 });
    const light = try p.settle(.{ 230, 240, 250 });
    try std.testing.expect(!std.meta.eql(dark[0], light[0]));
    try std.testing.expectEqual(dark[1], light[1]);
    try std.testing.expectError(hold, place(&source, row, port, aperture, 8, .{ .width = 1280, .height = 800 }));
    row.y = 868 * u;
    try std.testing.expectError(hold, place(&source, row, port, aperture, 8, options));
    row.y = 903 * u + 1;
    try std.testing.expectError(hold, place(&source, row, port, aperture, 8, options));
    var store: Store = .{};
    try store.put(source);
    try std.testing.expectError(hold, store.put(source));
    try std.testing.expectEqual(source.node, store.at(source.slot).?.node);
}

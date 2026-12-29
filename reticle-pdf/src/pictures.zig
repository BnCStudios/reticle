//! Pixels in a document: the pictures of a page, and what has no form there but pixels.

const std = @import("std");
const layout = @import("layout");
const render = @import("render");
const document_mod = @import("document.zig");

const Allocator = std.mem.Allocator;
const Rect = layout.Rect;
const Ref = document_mod.Ref;
const RenderCommand = render.RenderCommand;

/// Writes the picture as an object. Null when nothing of it can be seen.
pub fn write(doc: *document_mod.Document, width: u32, height: u32, rgba: []const u8, smooth: bool) document_mod.Error!?Ref {
    const gpa = doc.gpa;
    const count = std.math.mul(usize, width, height) catch return null;
    if (count == 0 or rgba.len / 4 < count) return null;
    var darkest: u8 = 0;
    var clearest: u8 = 255;
    for (0..count) |i| {
        darkest = @max(darkest, rgba[i * 4 + 3]);
        clearest = @min(clearest, rgba[i * 4 + 3]);
    }
    if (darkest == 0) return null;

    var entries: std.ArrayList(u8) = .empty;
    defer entries.deinit(gpa);
    try entries.print(gpa, "/Type/XObject/Subtype/Image/Width {d}/Height {d}/BitsPerComponent 8/ColorSpace/", .{ width, height });
    const shared = entries.items.len;
    const smoothing = if (smooth) "/Interpolate true" else "";

    var mask: ?Ref = null;
    if (clearest != 255) {
        mask = try doc.reserve();
        const alpha = try gpa.alloc(u8, count);
        defer gpa.free(alpha);
        for (alpha, 0..) |*a, i| a.* = rgba[i * 4 + 3];
        try entries.print(gpa, "DeviceGray{s}", .{smoothing});
        try doc.stream(mask.?, entries.items, alpha);
        entries.shrinkRetainingCapacity(shared);
    }

    // Each byte is the difference to the one above it, which compresses better.
    const row = @as(usize, width) * 3 + 1;
    const colors = try gpa.alloc(u8, row * height);
    defer gpa.free(colors);
    for (0..height) |y| {
        const out = colors[y * row ..][0..row];
        out[0] = 2;
        for (0..width) |x| {
            const at = (y * width + x) * 4;
            for (0..3) |c| {
                const above = if (y == 0) 0 else rgba[at - @as(usize, width) * 4 + c];
                out[1 + x * 3 + c] = rgba[at + c] -% above;
            }
        }
    }
    try entries.print(gpa, "DeviceRGB{s}/DecodeParms<</Predictor 15/Colors 3/Columns {d}>>", .{ smoothing, width });
    if (mask) |m| try entries.print(gpa, "/SMask {f}", .{m});
    const ref = try doc.reserve();
    try doc.stream(ref, entries.items, colors);
    return ref;
}

/// What `command` shows when it lies elsewhere.
pub fn moved(command: RenderCommand, dx: f32, dy: f32) RenderCommand {
    var out = command;
    out.rect.x += dx;
    out.rect.y += dy;
    out.baseline += dy;
    if (out.ellipsis_max_x) |*x| x.* += dx;
    // Turns around the same point, which now lies elsewhere.
    const m = command.matrix;
    out.matrix.e += dx - (m.a * dx + m.c * dy);
    out.matrix.f += dy - (m.b * dx + m.d * dy);
    return out;
}

/// Paints `commands`, as painting the page would, on nothing. `area` is in whole pixels.
pub fn paint(gpa: Allocator, page: *const render.PageContext, commands: []const RenderCommand, area: Rect) !render.Framebuffer {
    var list: std.ArrayList(RenderCommand) = .empty;
    defer list.deinit(gpa);
    try list.ensureTotalCapacityPrecise(gpa, commands.len);
    for (commands) |command| list.appendAssumeCapacity(moved(command, -area.x, -area.y));
    var copy = page.*;
    copy.render_list.commands = list;
    var out: render.Framebuffer = try .init(gpa, @intFromFloat(area.w), @intFromFloat(area.h));
    errdefer out.deinit();
    try render.rasterize(&copy, &out, .transparent);
    return out;
}

/// `paint` for one command with other effects than its box has.
pub fn paintWith(gpa: Allocator, page: *const render.PageContext, command: RenderCommand, extra: render.NodePaintExtra, shadows: []const render.BoxShadow, area: Rect) !render.Framebuffer {
    var own = [1]render.NodePaintExtra{extra};
    var copy = page.*;
    copy.node_extras = .fromOwnedSlice(&own);
    if (shadows.len > 0) {
        copy.shadows = .fromOwnedSlice(@constCast(shadows));
        own[0].shadows = .{ .start = 0, .len = @intCast(shadows.len) };
    }
    var alone = command;
    alone.node_id = 0;
    return paint(gpa, &copy, &.{alone}, area);
}

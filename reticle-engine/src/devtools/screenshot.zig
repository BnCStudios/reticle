//! `Page.captureScreenshot`, and the sizes that a client needs for it.

const std = @import("std");
const devtools_mod = @import("devtools");
const images_mod = @import("../engine/images.zig");
const render_mod = @import("render");
const Request = @import("request.zig").Request;

const Part = render_mod.picture.Part;

/// No document is laid out as far as this, and a picture has to be of whole pixels.
const max_offset = 1 << 24;

pub fn capture(it: Request) ![]u8 {
    if (it.string("format")) |format| if (!std.mem.eql(u8, format, "png")) return it.refuse("Only pictures in the format png can be made");
    const is_beyond = it.boolean("captureBeyondViewport") orelse false;
    const clip = if (it.params) |params| params.get("clip") else null;

    const st = it.engine.state;
    const page = try it.engine.ensureLayout();
    var part: Part = .{ .x = 0, .y = 0, .width = st.options.viewport_width, .height = st.options.viewport_height };
    if (clip) |given| {
        part = partOf(given) orelse return it.invalid("clip: x, y, width, height and a scale of 1 are required");
    } else if (is_beyond) {
        part.x = @intFromFloat(st.scroll_x);
        part.y = @intFromFloat(st.scroll_y);
    }

    const allocator = it.allocator;
    const picture = render_mod.picture;
    if (clip != null and !is_beyond) {
        part.x -= @intFromFloat(st.scroll_x);
        part.y -= @intFromFloat(st.scroll_y);
    }
    images_mod.beginPainting(st);
    const painted = if (is_beyond)
        picture.paintDocument(allocator, page, part, st.options.background)
    else
        picture.paint(allocator, page, part, st.options.background);
    const pixels = painted catch |err| {
        if (is_beyond) st.layout_dirty = true;
        return if (err == error.InvalidDimensions) it.refuse("The picture is too large") else err;
    };
    const png = file: {
        defer allocator.free(pixels);
        break :file try render_mod.encodePng(allocator, part.width, part.height, pixels);
    };
    defer allocator.free(png);
    return devtools_mod.json_rpc.formatDataResponse(allocator, it.id, png);
}

/// The whole pixels around a `Page.Viewport`.
fn partOf(clip: std.json.Value) ?Part {
    const fields: ?std.json.ObjectMap = if (clip == .object) clip.object else return null;
    const number = devtools_mod.json_rpc.getFloatParam;
    if ((number(fields, "scale") orelse 1) != 1) return null;
    var edges: [2][2]f64 = undefined;
    for (&edges, [2][2][]const u8{ .{ "x", "width" }, .{ "y", "height" } }) |*axis, names| {
        const start = number(fields, names[0]) orelse return null;
        const size = number(fields, names[1]) orelse return null;
        if (!(size > 0) or @abs(start) > max_offset or size > max_offset) return null;
        axis.* = .{ @floor(start), @ceil(start + size) };
    }
    return .{
        .x = @intFromFloat(edges[0][0]),
        .y = @intFromFloat(edges[1][0]),
        .width = @intFromFloat(edges[0][1] - edges[0][0]),
        .height = @intFromFloat(edges[1][1] - edges[1][0]),
    };
}

pub fn getLayoutMetrics(it: Request) ![]u8 {
    const st = it.engine.state;
    const page = try it.engine.ensureLayout();
    const content = page.tree.nodes.items[page.tree.root].geom.scroll_size;
    const width = st.options.viewport_width;
    const height = st.options.viewport_height;
    const layout = .{ .pageX = whole(st.scroll_x), .pageY = whole(st.scroll_y), .clientWidth = width, .clientHeight = height };
    const visual = .{
        .offsetX = 0,
        .offsetY = 0,
        .pageX = layout.pageX,
        .pageY = layout.pageY,
        .clientWidth = width,
        .clientHeight = height,
        .scale = 1,
        .zoom = 1,
    };
    const size = .{ .x = 0, .y = 0, .width = @max(width, whole(@ceil(content.w))), .height = @max(height, whole(@ceil(content.h))) };
    // A pixel of the device is one of CSS.
    return it.answer(.{
        .layoutViewport = layout,
        .visualViewport = visual,
        .contentSize = size,
        .cssLayoutViewport = layout,
        .cssVisualViewport = visual,
        .cssContentSize = size,
    });
}

fn whole(px: f32) u32 {
    return if (px > 0) @intFromFloat(@min(px, max_offset)) else 0;
}

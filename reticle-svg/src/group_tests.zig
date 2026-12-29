//! What applies to an element as a whole: opacity, visibility and clip paths
//! in units of its box.

const std = @import("std");
const root = @import("root.zig");

const gpa = std.testing.allocator;

const Pixel = struct { u32, u32, [4]u8 };

/// Colors may differ by two, alpha by none.
fn expectPixels(source: []const u8, expected: []const Pixel) !void {
    errdefer std.debug.print("{s}\n", .{source});
    var image = try root.renderSvg(gpa, source, null, null, .{});
    defer image.deinit();
    for (expected) |e| {
        const c = image.getPixel(e[0], e[1]);
        errdefer std.debug.print("({d}, {d}) is {any}\n", .{ e[0], e[1], c });
        try std.testing.expectEqual(e[2][3], c.a);
        for ([_]u8{ c.r, c.g, c.b }, e[2][0..3]) |got, want| {
            try std.testing.expect(@max(got, want) - @min(got, want) <= 2);
        }
    }
}

const none: [4]u8 = .{ 0, 0, 0, 0 };
const solid: [4]u8 = .{ 0, 0, 0, 255 };

fn document(comptime body: []const u8) []const u8 {
    return "<svg width='40' height='40'>" ++ body ++ "</svg>";
}

test "overlapping children of a translucent group do not show through" {
    const two = "<rect width='40' height='40'/><rect width='40' height='40'/>";
    const half: []const Pixel = &.{.{ 20, 20, .{ 0, 0, 0, 128 } }};
    try expectPixels(comptime document("<g opacity='0.5'>" ++ two ++ "</g>"), half);
    try expectPixels(comptime document("<g opacity='0.5'><g><g>" ++ two ++ "</g></g></g>"), half);
    try expectPixels(comptime document("<defs><g id='a'>" ++ two ++ "</g></defs><use href='#a' style='opacity: 50%'/>"), half);
    try expectPixels("<svg width='40' height='40' opacity='0.5'>" ++ two ++ "</svg>", half);
    // Two groups in one: a quarter.
    try expectPixels(comptime document("<g opacity='0.5'><g opacity='0.5'>" ++ two ++ "</g></g>"), &.{.{ 20, 20, .{ 0, 0, 0, 64 } }});
    // Nothing of a group that is not there.
    try expectPixels(comptime document("<g opacity='0'>" ++ two ++ "</g>"), &.{.{ 20, 20, none }});
}

test "the fill does not show through the stroke of a translucent shape" {
    const shape = "<rect x='10' y='10' width='20' height='20' fill='red' stroke='blue' stroke-width='8' opacity='0.5'/>";
    try expectPixels(comptime document(shape), &.{
        .{ 12, 20, .{ 0, 0, 255, 128 } },
        .{ 8, 20, .{ 0, 0, 255, 128 } },
        .{ 20, 20, .{ 255, 0, 0, 128 } },
        .{ 3, 20, none },
    });
    // The opacities of fill and stroke do apply to each: 128, and half of the rest.
    const own = "<rect x='10' y='10' width='20' height='20' fill='red' stroke='blue' stroke-width='8' fill-opacity='0.5' stroke-opacity='0.5'/>";
    try expectPixels(comptime document(own), &.{.{ 12, 20, .{ 85, 0, 170, 192 } }});
}

test "translucent groups in translucent groups" {
    const inner = "<g opacity='0.5'><rect width='40' height='40' fill='blue'/><rect width='40' height='40' fill='blue'/></g>";
    try expectPixels(comptime document("<g opacity='0.5'><rect width='40' height='40' fill='red'/>" ++ inner ++ "</g>"), &.{
        .{ 20, 20, .{ 128, 0, 128, 128 } },
    });
}

test "a layer grows to hold what is drawn" {
    const group = "<g opacity='0.5'><rect x='20' y='20' width='2' height='2'/><rect x='2' y='3' width='2' height='2'/>" ++
        "<rect x='36' y='1' width='2' height='2'/><rect x='1' y='37' width='38' height='2'/><rect x='20' y='20' width='2' height='2'/></g>";
    const half: [4]u8 = .{ 0, 0, 0, 128 };
    try expectPixels(comptime document(group), &.{
        .{ 20, 20, half }, .{ 21, 21, half }, .{ 2, 3, half },   .{ 3, 4, half },   .{ 36, 1, half }, .{ 37, 2, half },
        .{ 1, 37, half },  .{ 38, 38, half }, .{ 19, 20, none }, .{ 22, 21, none }, .{ 1, 3, none },  .{ 4, 4, none },
        .{ 35, 1, none },  .{ 37, 3, none },  .{ 0, 37, none },  .{ 39, 38, none },
    });
}

test "layers are bounded in size and count as work" {
    const small = "<svg width='64' height='64'><g opacity='0.5'><rect x='9' y='9' width='4' height='4'/><rect x='9' y='9' width='4' height='4'/></g></svg>";
    // The shape with a column on each side.
    var cropped = try root.renderSvg(gpa, small, null, null, .{ .max_layer_pixels = 6 * 4 });
    cropped.deinit();
    try std.testing.expectError(error.LayerLimitExceeded, root.renderSvg(gpa, small, null, null, .{ .max_layer_pixels = 6 * 4 - 1 }));

    const rects = "<rect width='64' height='64'/><rect width='64' height='64'/>";
    const nested = "<svg width='64' height='64'>" ++ "<g opacity='0.5'>" ++ rects ++ "<g opacity='0.5'>" ++ rects ++ "<g opacity='0.5'>" ++ rects ++ "</g></g></g></svg>";
    var three = try root.renderSvg(gpa, nested, null, null, .{ .max_layer_pixels = 3 * 64 * 64 });
    three.deinit();
    try std.testing.expectError(error.LayerLimitExceeded, root.renderSvg(gpa, nested, null, null, .{ .max_layer_pixels = 3 * 64 * 64 - 1 }));
    // Layers one after another give their pixels back.
    const row = "<svg width='64' height='64'>" ++ ("<g opacity='0.5'>" ++ rects ++ "</g>") ++ ("<g opacity='0.5'>" ++ rects ++ "</g>") ++ "</svg>";
    var in_turn = try root.renderSvg(gpa, row, null, null, .{ .max_layer_pixels = 64 * 64 });
    in_turn.deinit();

    // Each rectangle as in the test of the raster budget, their attributes read
    // once more, those of the group, and the layer made and composited.
    const one = "<svg width='64' height='64'><g opacity='0.5'>" ++ rects ++ "</g></svg>";
    const work = 2 * (8 * 4 + 2 + 64 * (64 + 4 * 2)) + 2 * 8 * 4 + 8 * 3 + 2 * 64 * 64;
    var fits = try root.renderSvg(gpa, one, null, null, .{ .max_raster_work = work });
    fits.deinit();
    try std.testing.expectError(error.RenderWorkLimitExceeded, root.renderSvg(gpa, one, null, null, .{ .max_raster_work = work - 1 }));
}

test "the search for overlaps ends" {
    // Translucent groups in each other, each with many children that draw nothing.
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    try text.appendSlice(gpa, "<svg width='8' height='8'>");
    for (0..40) |_| {
        try text.appendSlice(gpa, "<g opacity='.9'>");
        for (0..80) |_| try text.appendSlice(gpa, "<g/>");
    }
    try text.appendSlice(gpa, "<rect width='8' height='8'/>");
    for (0..40) |_| try text.appendSlice(gpa, "</g>");
    try text.appendSlice(gpa, "</svg>");
    var image = try root.renderSvg(gpa, text.items, null, null, .{});
    image.deinit();
}

test "display none hides a subtree" {
    const rect = "<rect width='40' height='40'/>";
    inline for (.{
        "<rect width='40' height='40' display='none'/>",
        "<rect width='40' height='40' style='display: none'/>",
        "<rect width='40' height='40' display='inline' style='display:none'/>",
        "<rect width='40' height='40' display='none' style='display:nonsense'/>",
        "<rect width='40' height='40' style='display:none; display:; display:0'/>",
        "<g display='none'><g display='inline'><rect width='40' height='40' display='block'/></g></g>",
        "<defs>" ++ "<g id='a'>" ++ rect ++ "</g></defs><use href='#a' display='none'/>",
        "<defs>" ++ "<g id='a' display='none'>" ++ rect ++ "</g></defs><use href='#a'/>",
        "<clipPath id='c'><rect width='40' height='40' display='none'/></clipPath><rect width='40' height='40' clip-path='url(#c)'/>",
    }) |body| try expectPixels(comptime document(body), &.{.{ 20, 20, none }});
    try expectPixels("<svg width='40' height='40' display='none'>" ++ rect ++ "</svg>", &.{.{ 20, 20, none }});

    inline for (.{
        "<rect width='40' height='40' display='none' style='display:inline'/>",
        "<rect width='40' height='40' display='none' style='display:Block'/>",
        "<rect width='40' height='40' display='none' style='display:initial'/>",
        "<rect width='40' height='40' display='nonsense'/>",
        // A clip path is used although it is not displayed itself.
        "<g display='none'><clipPath id='c' display='none'>" ++ rect ++ "</clipPath></g><rect width='40' height='40' clip-path='url(#c)'/>",
    }) |body| try expectPixels(comptime document(body), &.{.{ 20, 20, solid }});
}

test "visibility is inherited and may be turned on again" {
    const halves = "<rect width='20' height='40'/><rect x='20' width='20' height='40' visibility='visible'/>";
    inline for (.{
        "<g visibility='hidden'>" ++ halves ++ "</g>",
        "<g visibility='collapse'><g>" ++ halves ++ "</g></g>",
        "<g style='visibility: hidden'>" ++ halves ++ "</g>",
        "<defs><g id='a'>" ++ halves ++ "</g></defs><use href='#a' visibility='hidden'/>",
        "<clipPath id='c' visibility='hidden'>" ++ halves ++ "</clipPath><rect width='40' height='40' clip-path='url(#c)'/>",
        "<g style='visibility:hidden'><clipPath id='c'>" ++ halves ++ "</clipPath></g><rect width='40' height='40' clip-path='url(#c)'/>",
        "<g visibility='hidden' style='visibility: nonsense'>" ++ halves ++ "</g>",
    }) |body| try expectPixels(comptime document(body), &.{ .{ 10, 20, none }, .{ 30, 20, solid } });
}

test "clip paths in units of the box of an element" {
    const half = "<clipPath id='c' clipPathUnits='objectBoundingBox'><rect width='.5' height='1'/></clipPath>";
    inline for (.{
        "<rect x='10' y='10' width='20' height='20' clip-path='url(#c)'/>",
        "<g clip-path='url(#c)'><g transform='translate(10 10)'><rect width='10' height='20'/><rect x='10' width='10' height='20'/></g></g>",
        "<g transform='translate(10 10)'><g clip-path='url(#c)'><rect width='20' height='20'/><rect width='90' height='9' display='none'/></g></g>",
        "<defs><rect id='r' x='5' width='20' height='20'/></defs><use href='#r' x='5' y='10' clip-path='url(#c)'/>",
    }) |body| try expectPixels(comptime document(half ++ body), &.{
        .{ 10, 10, solid }, .{ 19, 29, solid }, .{ 20, 20, none }, .{ 29, 20, none }, .{ 9, 20, none },
    });
    // The transform of the clip path acts in user space.
    try expectPixels(comptime document("<clipPath id='c' clipPathUnits='objectBoundingBox' transform='translate(10 0)'><rect width='.5' height='1'/></clipPath>" ++
        "<rect x='10' y='10' width='20' height='20' clip-path='url(#c)'/>"), &.{ .{ 15, 20, none }, .{ 25, 20, solid } });
    // The root has a box too.
    try expectPixels("<svg width='40' height='40' clip-path='url(#c)'>" ++ half ++ "<rect x='10' width='20' height='40'/></svg>", &.{
        .{ 15, 20, solid }, .{ 25, 20, none },
    });
}

test "a clip path cuts a translucent group once" {
    const clips = "<clipPath id='c'><rect width='10.5' height='40'/></clipPath><clipPath id='d'><rect width='40' height='20.5'/></clipPath>";
    const two = "<rect width='40' height='40'/><rect width='40' height='40'/>";
    const edge: []const Pixel = &.{ .{ 9, 10, .{ 0, 0, 0, 128 } }, .{ 10, 10, .{ 0, 0, 0, 64 } }, .{ 11, 10, none } };
    inline for (.{
        "<g opacity='.5' clip-path='url(#c)'>" ++ two ++ "</g>",
        // From outside of the group.
        "<g clip-path='url(#c)'><g opacity='.5'>" ++ two ++ "</g></g>",
        "<g clip-path='url(#c)'><g opacity='.5'><g>" ++ two ++ "</g></g></g>",
        // Fill and stroke of one shape.
        "<rect width='40' height='40' stroke='black' stroke-width='60' opacity='.5' clip-path='url(#c)'/>",
    }) |body| try expectPixels(comptime document(clips ++ body), edge);
    // The outer group's clip path is not in the inner layer: a quarter, and half of it.
    try expectPixels(comptime document(clips ++ "<g opacity='.5' clip-path='url(#c)'>" ++ "<g opacity='.5'>" ++ two ++ "</g><rect y='30' width='40' height='9'/></g>"), &.{
        .{ 9, 10, .{ 0, 0, 0, 64 } }, .{ 10, 10, .{ 0, 0, 0, 32 } }, .{ 11, 10, none },
    });
    // Clip paths in the group still cut what they belong to.
    try expectPixels(comptime document(clips ++ "<g opacity='.5' clip-path='url(#c)'><g clip-path='url(#d)'><rect width='40' height='40'/></g><rect width='5' height='40'/></g>"), &.{
        .{ 7, 10, .{ 0, 0, 0, 128 } }, .{ 7, 20, .{ 0, 0, 0, 64 } }, .{ 7, 30, none }, .{ 2, 30, .{ 0, 0, 0, 128 } }, .{ 10, 10, .{ 0, 0, 0, 64 } },
    });
}

test "a box without area is clipped away" {
    const all = "<clipPath id='c' clipPathUnits='objectBoundingBox'><rect x='-9' y='-9' width='99' height='99'/></clipPath>";
    inline for (.{
        "<path d='M0 20H40' stroke='red' stroke-width='10' clip-path='url(#c)'/>",
        "<path d='M20 0V40' stroke='red' stroke-width='10' clip-path='url(#c)'/>",
        "<path d='M20 20h0' stroke='red' stroke-width='10' stroke-linecap='round' clip-path='url(#c)'/>",
    }) |body| try expectPixels(comptime document(all ++ body), &.{.{ 20, 20, none }});
    try expectPixels(comptime document(all ++ "<g clip-path='url(#c)'/><path d='M0 19L40 21' stroke='black' stroke-width='10' clip-path='url(#c)'/>"), &.{.{ 20, 20, solid }});
}

test "a cycle below a clip path in units of the box" {
    const source = comptime document("<clipPath id='c' clipPathUnits='objectBoundingBox'/><g id='a' clip-path='url(#c)'><use href='#a'/></g>");
    try std.testing.expectError(error.UseCycleDetected, root.renderSvg(gpa, source, null, null, .{}));
}

test "allocation failure in layers, dashes and boxes" {
    const source = comptime document("<clipPath id='c' clipPathUnits='objectBoundingBox'><circle cx='.5' cy='.5' r='.5'/></clipPath>" ++
        "<radialGradient id='g' fx='.2'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></radialGradient>" ++
        "<defs><g id='u'><path d='M4 4H36V36' fill='url(#g)' stroke='red' stroke-width='3' stroke-dasharray='0 5 3 4' stroke-linecap='round'/></g></defs>" ++
        "<g opacity='.5' clip-path='url(#c)'><rect x='9' y='9' width='3' height='3'/><use href='#u'/>" ++
        "<g opacity='.5'><path d='M20 20zM5 5L9 9 5 9' stroke='lime' stroke-linecap='square' stroke-linejoin='round'/><rect x='30' width='9' height='9'/></g></g>");
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var image = try root.renderSvg(allocator, source, null, null, .{});
            image.deinit();
        }
    }.run, .{});
}

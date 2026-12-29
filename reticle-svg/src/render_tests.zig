//! Pixels of strokes, fills, gradients, clips and reuse.

const std = @import("std");
const root = @import("root.zig");
const Color = root.svg.Color;

const gpa = std.testing.allocator;

fn draw(source: []const u8) !root.raster.Image {
    return root.renderSvg(gpa, source, null, null, .{});
}

fn expectAlpha(image: root.raster.Image, x: u32, y: u32, alpha: u8) !void {
    errdefer std.debug.print("alpha at ({d}, {d})\n", .{ x, y });
    try std.testing.expectEqual(alpha, image.getPixel(x, y).a);
}

fn expectColor(image: root.raster.Image, x: u32, y: u32, r: u8, g: u8, b: u8) !void {
    errdefer std.debug.print("color at ({d}, {d})\n", .{ x, y });
    const c = image.getPixel(x, y);
    try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(r)), @as(f32, @floatFromInt(c.r)), 2);
    try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(g)), @as(f32, @floatFromInt(c.g)), 2);
    try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(b)), @as(f32, @floatFromInt(c.b)), 2);
}

fn line(comptime cap: []const u8) []const u8 {
    return "<svg width='40' height='20'><line x1='10' y1='10' x2='30' y2='10' stroke='red' stroke-width='8' " ++
        "stroke-linecap='" ++ cap ++ "'/></svg>";
}

test "butt, square and round caps" {
    var butt = try draw(line("butt"));
    defer butt.deinit();
    try expectAlpha(butt, 8, 10, 0);
    try expectAlpha(butt, 10, 10, 255);
    try expectAlpha(butt, 31, 10, 0);

    var square = try draw(line("square"));
    defer square.deinit();
    try expectAlpha(square, 6, 6, 255);
    try expectAlpha(square, 33, 13, 255);
    try expectAlpha(square, 5, 10, 0);
    try expectAlpha(square, 34, 10, 0);

    var round = try draw(line("round"));
    defer round.deinit();
    try expectAlpha(round, 7, 10, 255);
    try expectAlpha(round, 32, 10, 255);
    try expectAlpha(round, 6, 6, 0);
}

test "a round cap leaves no hole in its segment" {
    var image = try draw(line("round"));
    defer image.deinit();
    try expectAlpha(image, 11, 9, 255);
    try expectAlpha(image, 28, 10, 255);
}

fn corner(comptime join: []const u8, comptime d: []const u8) []const u8 {
    return "<svg width='40' height='40'><path d='" ++ d ++ "' fill='none' stroke='red' stroke-width='8' " ++
        "stroke-linejoin='" ++ join ++ "'/></svg>";
}

test "miter, round and bevel joins" {
    inline for (.{ "M10 30V10H30", "M30 10H10V30" }) |d| {
        var miter = try draw(corner("miter", d));
        defer miter.deinit();
        try expectAlpha(miter, 6, 6, 255);
        try expectAlpha(miter, 7, 7, 255);

        var round = try draw(corner("round", d));
        defer round.deinit();
        try expectAlpha(round, 6, 6, 0);
        // The disc is a dodecagon, which covers most of this pixel.
        try std.testing.expect(round.getPixel(7, 7).a > 200);

        var bevel = try draw(corner("bevel", d));
        defer bevel.deinit();
        try expectAlpha(bevel, 6, 6, 0);
        try expectAlpha(bevel, 7, 7, 0);
        try expectAlpha(bevel, 9, 9, 255);
    }
}

test "a round join leaves no hole in its segments" {
    var image = try draw(corner("round", "M10 30V10H30"));
    defer image.deinit();
    try expectAlpha(image, 8, 11, 255);
    try expectAlpha(image, 11, 8, 255);
}

test "a path that returns to its start before closing keeps that join" {
    inline for (.{ "M10 10H30V30H10V10Z", "M10 10H30V30H10Z", "M10 10V30H30V10H10Z" }) |d| {
        var image = try draw(corner("miter", d));
        defer image.deinit();
        try expectAlpha(image, 6, 6, 255);
        try expectAlpha(image, 33, 33, 255);
    }
}

fn apex(comptime limit: []const u8) []const u8 {
    return "<svg width='40' height='40'><path d='M5 40L20 15L35 40' fill='none' stroke='red' stroke-width='8' " ++
        "stroke-miterlimit='" ++ limit ++ "'/></svg>";
}

test "the miter limit turns a sharp join into a bevel" {
    var miter = try draw(apex("4"));
    defer miter.deinit();
    try expectAlpha(miter, 19, 9, 255);

    var bevel = try draw(apex("1.5"));
    defer bevel.deinit();
    try expectAlpha(bevel, 19, 9, 0);
    try expectAlpha(bevel, 19, 16, 255);
}

fn dashed(comptime extra: []const u8) []const u8 {
    return "<svg width='60' height='10'><line y1='5' x2='60' y2='5' stroke='red' stroke-width='4' " ++ extra ++ "/></svg>";
}

fn expectDashes(comptime extra: []const u8, on: []const u32, off: []const u32) !void {
    var image = try draw(dashed(extra));
    defer image.deinit();
    for (on) |x| try expectAlpha(image, x, 5, 255);
    for (off) |x| try expectAlpha(image, x, 5, 0);
}

test "dash arrays and offsets" {
    try expectDashes("stroke-dasharray='10'", &.{ 5, 25, 45 }, &.{ 15, 35, 55 });
    // An odd number of lengths repeats twice, swapping dashes and gaps.
    try expectDashes("stroke-dasharray='10 5 5'", &.{ 5, 17, 33, 45 }, &.{ 12, 25, 37 });
    try expectDashes("stroke-dasharray='10' stroke-dashoffset='10'", &.{ 15, 35 }, &.{ 5, 25 });
    try expectDashes("stroke-dasharray='10' stroke-dashoffset='-5'", &.{ 7, 27 }, &.{ 2, 17 });
    try expectDashes("stroke-dasharray='0 0'", &.{ 5, 25, 45 }, &.{});
    try expectDashes("stroke-dasharray='none'", &.{ 5, 25, 45 }, &.{});
}

test "dashes of unbounded length end" {
    for ([_][]const u8{
        "stroke-dasharray='3e38 3e38' stroke-dashoffset='-1'",
        "stroke-dasharray='3e38 3e38 3e38' stroke-dashoffset='-3e38'",
        "stroke-dasharray='3e38 3e38' stroke-dashoffset='3e38'",
        "stroke-dasharray='1 3e38' stroke-dashoffset='1e38'",
    }) |extra| {
        const source = try std.fmt.allocPrint(gpa, "<svg width='20' height='20'><line x2='19' y2='19' stroke='red' {s}/></svg>", .{extra});
        defer gpa.free(source);
        var image = try draw(source);
        image.deinit();
    }
}

test "fill closes every subpath" {
    var image = try draw(
        \\<svg width='40' height='20'>
        \\  <path d='M0 0L20 0L20 20' fill='red'/><polyline points='20,0 40,0 40,20'/>
        \\</svg>
    );
    defer image.deinit();
    try expectAlpha(image, 15, 5, 255);
    try expectAlpha(image, 35, 5, 255);
    try expectAlpha(image, 5, 15, 0);
}

fn squares(comptime attrs: []const u8, comptime inner: []const u8) []const u8 {
    return "<svg width='40' height='40'><path " ++ attrs ++ " d='M4 4H36V36H4Z " ++ inner ++ "'/></svg>";
}

test "nonzero and evenodd fill rules" {
    const same = "M12 12H28V28H12Z";
    const opposite = "M12 12V28H28V12Z";
    inline for (.{
        .{ "", same, 255 },
        .{ "", opposite, 0 },
        .{ "fill-rule='nonzero'", same, 255 },
        .{ "fill-rule='evenodd'", same, 0 },
        .{ "style='fill-rule: evenodd'", opposite, 0 },
    }) |case| {
        var image = try draw(squares(case[0], case[1]));
        defer image.deinit();
        try expectAlpha(image, 8, 20, 255);
        try expectAlpha(image, 20, 20, case[2]);
    }
}

fn graded(comptime gradient: []const u8) []const u8 {
    return "<svg width='40' height='40'>" ++ gradient ++ "<rect width='40' height='40' fill='url(#g)'/></svg>";
}

const red_to_blue = "<stop stop-color='red'/><stop offset='1' stop-color='blue'/>";

fn expectRed(image: root.raster.Image, x: u32, y: u32, share: f32) !void {
    const r = svgByte((1.0 - share) * 255.0);
    try expectColor(image, x, y, r, 0, 255 - r);
}

fn svgByte(value: f32) u8 {
    return root.svg.toByte(value);
}

test "linear gradient across the bounding box" {
    var image = try draw(graded("<linearGradient id='g'>" ++ red_to_blue ++ "</linearGradient>"));
    defer image.deinit();
    try expectRed(image, 0, 20, 0.5 / 40.0);
    try expectRed(image, 20, 5, 20.5 / 40.0);
    try expectRed(image, 39, 35, 39.5 / 40.0);
}

test "gradient transforms act on gradient space" {
    var turned = try draw(graded("<linearGradient id='g' gradientTransform='matrix(0 1 -1 0 1 0)'>" ++ red_to_blue ++ "</linearGradient>"));
    defer turned.deinit();
    try expectRed(turned, 30, 0, 0.5 / 40.0);
    try expectRed(turned, 5, 39, 39.5 / 40.0);

    var moved = try draw(graded("<linearGradient id='g' gradientUnits='userSpaceOnUse' x2='20' gradientTransform='translate(20 0)'>" ++ red_to_blue ++ "</linearGradient>"));
    defer moved.deinit();
    try expectRed(moved, 10, 20, 0.0);
    try expectRed(moved, 30, 20, 10.5 / 20.0);
}

test "gradient spread methods in user space" {
    // Where pixels 12 and 17, centred on 1.25 and 1.75 vectors, land.
    const cases = .{ .{ "pad", 1.0, 1.0 }, .{ "repeat", 0.25, 0.75 }, .{ "reflect", 0.75, 0.25 } };
    inline for (cases) |case| {
        var image = try draw(graded("<linearGradient id='g' gradientUnits='userSpaceOnUse' x2='10' spreadMethod='" ++
            case[0] ++ "'>" ++ red_to_blue ++ "</linearGradient>"));
        defer image.deinit();
        try expectRed(image, 12, 20, case[1]);
        try expectRed(image, 17, 20, case[2]);
    }
}

test "radial gradient" {
    var image = try draw(graded("<radialGradient id='g'>" ++ red_to_blue ++ "</radialGradient>"));
    defer image.deinit();
    try expectColor(image, 20, 20, 246, 0, 9);
    try expectColor(image, 0, 0, 0, 0, 255);

    var user = try draw(graded("<radialGradient id='g' gradientUnits='userSpaceOnUse' cx='10' cy='10' r='20'>" ++ red_to_blue ++ "</radialGradient>"));
    defer user.deinit();
    try expectRed(user, 19, 9, @sqrt(9.5 * 9.5 + 0.5 * 0.5) / 20.0);
}

test "gradient stops, inheritance and absence" {
    // A stop in `style` and a stop opacity; coordinates from the referring gradient.
    // The second stop is raised to the first, which leaves the whole range to that.
    var image = try draw(graded("<linearGradient id='base'><stop offset='100%' style='stop-color: blue; stop-opacity: 0.5'/>" ++
        "<stop offset='0' stop-color='red'/></linearGradient><linearGradient id='g' href='#base' x1='0' x2='0' y2='1'/>"));
    defer image.deinit();
    for ([_]u32{ 0, 39 }) |y| {
        try expectColor(image, 20, y, 0, 0, 255);
        try expectAlpha(image, 20, y, 128);
    }

    var no_stops = try draw(graded("<linearGradient id='g'/>"));
    defer no_stops.deinit();
    try expectAlpha(no_stops, 20, 20, 0);

    var missing = try draw(graded(""));
    defer missing.deinit();
    try expectAlpha(missing, 20, 20, 0);
}

test "stop offsets never fall" {
    // The blue stop moves from 0.2 to 0.6, where the color changes at once.
    var image = try draw(graded("<linearGradient id='g'><stop stop-color='red'/><stop offset='.6' stop-color='lime'/>" ++
        "<stop offset='.2' stop-color='blue'/><stop offset='1' stop-color='black'/></linearGradient>"));
    defer image.deinit();
    try expectColor(image, 12, 20, 122, 133, 0);
    try expectColor(image, 23, 20, 5, 250, 0);
    try expectColor(image, 24, 20, 0, 0, 247);
    try expectColor(image, 32, 20, 0, 0, 120);
}

fn gradedView(comptime gradient: []const u8) []const u8 {
    return "<svg width='80' height='40' viewBox='0 0 40 20'>" ++ gradient ++ "<rect width='40' height='20' fill='url(#g)'/></svg>";
}

test "gradient percentages in user space refer to the viewport" {
    const user = "gradientUnits='userSpaceOnUse'";
    inline for (.{
        "<linearGradient id='g' " ++ user ++ " x2='100%'>" ++ red_to_blue ++ "</linearGradient>",
        // The default end is 100% too.
        "<linearGradient id='g' " ++ user ++ ">" ++ red_to_blue ++ "</linearGradient>",
        // The units of the referring gradient decide about inherited lengths.
        "<linearGradient id='b' x2='100%'>" ++ red_to_blue ++ "</linearGradient><linearGradient id='g' href='#b' " ++ user ++ "/>",
        "<linearGradient id='b' " ++ user ++ " x2='40'>" ++ red_to_blue ++ "</linearGradient><linearGradient id='g' href='#b'/>",
    }) |gradient| {
        var image = try draw(gradedView(gradient));
        defer image.deinit();
        try expectRed(image, 0, 20, 0.5 / 80.0);
        try expectRed(image, 40, 5, 40.5 / 80.0);
        try expectRed(image, 79, 35, 79.5 / 80.0);
    }

    var down = try draw(gradedView("<linearGradient id='g' " ++ user ++ " x2='0' y2='100%'>" ++ red_to_blue ++ "</linearGradient>"));
    defer down.deinit();
    try expectRed(down, 5, 10, 10.5 / 40.0);

    // Half of the diagonal of 40 by 20 over root two.
    const r = 15.811388;
    const share = @sqrt(10.25 * 10.25 + 0.25 * 0.25) / r;
    inline for (.{ .{ "cx='0' cy='0' r='50%'", 20, 0 }, .{ "", 60, 20 } }) |case| {
        var image = try draw(gradedView("<radialGradient id='g' " ++ user ++ " " ++ case[0] ++ ">" ++ red_to_blue ++ "</radialGradient>"));
        defer image.deinit();
        try expectRed(image, case[1], case[2], share);
    }
}

fn focal(comptime fx: []const u8) []const u8 {
    return graded("<radialGradient id='b' fx='" ++ fx ++ "' fy='20'>" ++ red_to_blue ++
        "</radialGradient><radialGradient id='g' href='#b' gradientUnits='userSpaceOnUse' cx='20' cy='20' r='20'/>");
}

test "a radial gradient starts at its focal point" {
    var image = try draw(focal("10"));
    defer image.deinit();
    // 30 units to the right edge of the circle, and 10 to the left one.
    try expectRed(image, 24, 20, 14.5 / 30.0);
    try expectRed(image, 4, 20, 5.5 / 10.0);
    try expectRed(image, 10, 20, 0.02);
    try expectRed(image, 0, 0, 1.0);

    // From the edge or outside of it, it starts there.
    inline for (.{ "60", "1e30", "40" }) |fx| {
        var outside = try draw(focal(fx));
        defer outside.deinit();
        try expectRed(outside, 20, 20, 19.5 / 40.0);
        try expectRed(outside, 5, 20, 34.5 / 40.0);
        try expectRed(outside, 39, 0, 1.0);
        for (0..40) |y| for (0..40) |x| try expectAlpha(outside, @intCast(x), @intCast(y), 255);
    }
}

test "a focal point close to the edge stays where it is" {
    const at = struct {
        fn at(comptime fx: []const u8) []const u8 {
            return "<svg width='1000' height='1001'><radialGradient id='g' gradientUnits='userSpaceOnUse' cx='500' cy='500.5' r='500' fx='" ++
                fx ++ "' fy='500.5'>" ++ red_to_blue ++ "</radialGradient><rect width='1000' height='1001' fill='url(#g)'/></svg>";
        }
    }.at;
    // Half a unit within the circle, in the middle of a pixel.
    var inside = try draw(at("999.5"));
    defer inside.deinit();
    try expectRed(inside, 999, 500, 0.0);
    try expectRed(inside, 998, 500, 1.0 / 999.5);
    try expectRed(inside, 499, 500, 500.0 / 999.5);
    try expectRed(inside, 0, 500, 999.0 / 999.5);

    // On the circle and far outside, the gradient starts at 1000.
    inline for (.{ "1000", "1e6", "3e38" }) |fx| {
        var edge = try draw(at(fx));
        defer edge.deinit();
        try expectRed(edge, 999, 500, 0.5 / 1000.0);
        try expectRed(edge, 499, 500, 500.5 / 1000.0);
        try expectRed(edge, 999, 0, 1.0);
        for (0..1001) |y| try expectAlpha(edge, 999, @intCast(y), 255);
    }
}

test "a gradient without extent has the color of its last stop" {
    inline for (.{ "pad", "repeat", "reflect" }) |spread| {
        inline for (.{
            "<linearGradient id='g' x1='.5' x2='.5' spreadMethod='" ++ spread ++ "'>" ++ red_to_blue ++ "</linearGradient>",
            "<radialGradient id='g' r='0' spreadMethod='" ++ spread ++ "'>" ++ red_to_blue ++ "</radialGradient>",
            "<radialGradient id='g' r='0' fx='.1' spreadMethod='" ++ spread ++ "'>" ++ red_to_blue ++ "</radialGradient>",
        }) |gradient| {
            var image = try draw(graded(gradient));
            defer image.deinit();
            for ([_]u32{ 0, 20, 39 }) |x| try expectColor(image, x, 20, 0, 0, 255);
        }
    }
}

test "gradients sharing a base keep their own attributes and stops" {
    var image = try draw("<svg width='30' height='10'><linearGradient id='base' x2='0' y2='1'>" ++ red_to_blue ++
        "</linearGradient><linearGradient id='a' href='#base'/><linearGradient id='b' href='#base' x2='1' y2='0'/>" ++
        "<linearGradient id='c' href='#base'><stop stop-color='lime'/></linearGradient>" ++
        "<rect width='10' height='10' fill='url(#a)'/><rect x='10' width='10' height='10' fill='url(#b)'/>" ++
        "<rect x='20' width='10' height='10' fill='url(#c)'/></svg>");
    defer image.deinit();
    try expectRed(image, 0, 9, 9.5 / 10.0);
    try expectRed(image, 10, 9, 0.5 / 10.0);
    try expectColor(image, 25, 5, 0, 255, 0);
}

test "a gradient paints a stroke" {
    var image = try draw("<svg width='40' height='10'><linearGradient id='g'>" ++ red_to_blue ++
        "</linearGradient><path d='M0 4L40 6' fill='none' stroke='url(#g)' stroke-width='4'/></svg>");
    defer image.deinit();
    try std.testing.expect(image.getPixel(2, 4).r > 220);
    try std.testing.expect(image.getPixel(37, 5).b > 220);
}

fn clipped(comptime body: []const u8) []const u8 {
    return "<svg width='40' height='40'><clipPath id='left'><rect width='10' height='40'/></clipPath>" ++
        "<clipPath id='right'><rect x='20' width='20' height='40'/></clipPath>" ++
        "<clipPath id='top'><rect width='40' height='10'/></clipPath>" ++ body ++ "</svg>";
}

test "a group clip path lives in the group's user space" {
    var image = try draw(clipped("<g clip-path='url(#left)'><g transform='translate(16 0)'><rect width='20' height='40'/></g></g>"));
    defer image.deinit();
    try expectAlpha(image, 18, 20, 0);
    try expectAlpha(image, 5, 20, 0);

    var own = try draw(clipped("<g transform='translate(16 0)' clip-path='url(#left)'><rect x='-16' width='40' height='40'/></g>"));
    defer own.deinit();
    try expectAlpha(own, 20, 20, 255);
    try expectAlpha(own, 5, 20, 0);
    try expectAlpha(own, 28, 20, 0);
}

test "nested clip paths intersect" {
    var none = try draw(clipped("<g clip-path='url(#left)'><rect width='40' height='40' clip-path='url(#right)'/></g>"));
    defer none.deinit();
    try expectAlpha(none, 5, 20, 0);
    try expectAlpha(none, 30, 20, 0);

    var both = try draw(clipped("<g clip-path='url(#left)'><rect width='40' height='40' clip-path='url(#top)'/></g>"));
    defer both.deinit();
    try expectAlpha(both, 5, 5, 255);
    try expectAlpha(both, 15, 5, 0);
    try expectAlpha(both, 5, 15, 0);
}

test "clip paths on use and on the root, transformed, none and missing" {
    var used = try draw(clipped("<defs><rect id='r' x='-20' width='60' height='40'/></defs><use href='#r' x='20' clip-path='url(#left)'/>"));
    defer used.deinit();
    try expectAlpha(used, 25, 20, 255);
    try expectAlpha(used, 5, 20, 0);
    try expectAlpha(used, 35, 20, 0);

    var rooted = try draw("<svg width='20' height='20' clip-path='url(#c)'><clipPath id='c' transform='translate(10 0)'>" ++
        "<rect width='10' height='20'/></clipPath><rect width='20' height='20'/></svg>");
    defer rooted.deinit();
    try expectAlpha(rooted, 5, 10, 0);
    try expectAlpha(rooted, 15, 10, 255);

    var inherited = try draw(clipped("<g clip-path='url(#left)'><rect width='40' height='40' clip-path='none'/></g>"));
    defer inherited.deinit();
    try expectAlpha(inherited, 15, 20, 0);

    var missing = try draw(clipped("<rect width='40' height='40' clip-path='url(#absent)'/>"));
    defer missing.deinit();
    try expectAlpha(missing, 15, 20, 255);
}

test "percentages refer to the viewport" {
    var image = try draw("<svg width='80' height='40' viewBox='0 0 40 20'><rect width='100%' height='100%' fill='blue'/>" ++
        "<circle cx='50%' cy='50%' r='10%' fill='red'/></svg>");
    defer image.deinit();
    try expectColor(image, 0, 0, 0, 0, 255);
    try expectColor(image, 79, 39, 0, 0, 255);
    try expectColor(image, 40, 20, 255, 0, 0);
    try expectColor(image, 52, 20, 0, 0, 255);
}

test "a percentage size on the root leaves the viewBox size" {
    var image = try draw("<svg width='100%' height='100%' viewBox='0 0 24 12'><rect width='24' height='12'/></svg>");
    defer image.deinit();
    try std.testing.expectEqual(@as(u32, 24), image.width);
    try std.testing.expectEqual(@as(u32, 12), image.height);
}

test "currentColor does not depend on attribute order" {
    var image = try draw("<svg width='30' height='10'><rect width='10' height='10' fill='currentColor' color='red'/>" ++
        "<rect x='10' width='10' height='10' style='fill: currentColor; color: lime'/>" ++
        "<g color='blue'><rect x='20' width='10' height='10' fill='currentColor'/></g></svg>");
    defer image.deinit();
    try expectColor(image, 5, 5, 255, 0, 0);
    try expectColor(image, 15, 5, 0, 255, 0);
    try expectColor(image, 25, 5, 0, 0, 255);
}

test "color names, functions and percent alpha in a picture" {
    var image = try draw("<svg width='50' height='10' color='crimson'><rect width='10' height='10' fill='lightblue'/>" ++
        "<rect x='10' width='10' height='10' fill='rgb(255 0 0 / 50%)'/><rect x='20' width='10' height='10' fill='hsl(120, 100%, 25%)'/>" ++
        "<g color='currentColor'><rect x='30' width='10' height='10' fill='currentcolor'/></g>" ++
        "<rect x='40' width='10' height='10' fill='rgba(0, 0, 255, 50%)'/></svg>");
    defer image.deinit();
    try expectColor(image, 5, 5, 173, 216, 230);
    try expectColor(image, 15, 5, 255, 0, 0);
    try expectAlpha(image, 15, 5, 128);
    try expectColor(image, 25, 5, 0, 128, 0);
    try expectColor(image, 35, 5, 220, 20, 60);
    try expectColor(image, 45, 5, 0, 0, 255);
    try expectAlpha(image, 45, 5, 128);
}

test "a large document fits into a small picture" {
    const source = "<svg viewBox='0 0 4096 4096'><rect width='2048' height='4096' fill='red'/></svg>";
    var image = try root.renderSvg(gpa, source, 24, 24, .{});
    defer image.deinit();
    try expectColor(image, 11, 12, 255, 0, 0);
    try expectAlpha(image, 11, 12, 255);
    try expectAlpha(image, 12, 12, 0);
    try std.testing.expectError(error.DimensionLimitExceeded, draw(source));
    // One size from outside does not excuse the other.
    try std.testing.expectError(error.DimensionLimitExceeded, root.renderSvg(gpa, source, 24, null, .{}));

    var huge = try root.renderSvg(gpa, "<svg width='3e38' height='3e38'><rect width='100%' height='100%'/></svg>", 24, 24, .{});
    huge.deinit();
}

fn enormous(comptime body: []const u8) !root.raster.Image {
    return root.renderSvg(gpa, "<svg width='1e20' height='1e20'>" ++ body ++ "</svg>", 40, 40, .{});
}

test "lengths whose squares only fit into double precision" {
    // The diagonal is the width: a circle with a radius of ten pixels.
    var circle = try enormous("<circle cx='50%' cy='50%' r='25%' fill='red'/>");
    defer circle.deinit();
    try expectAlpha(circle, 11, 20, 255);
    try expectAlpha(circle, 28, 20, 255);
    try expectAlpha(circle, 8, 20, 0);
    try expectAlpha(circle, 11, 11, 0);

    const user = "gradientUnits='userSpaceOnUse'";
    const all = "<rect width='100%' height='100%' fill='url(#g)'/>";
    var radial = try enormous("<radialGradient id='g' " ++ user ++ " cx='0' cy='0' r='50%'>" ++ red_to_blue ++ "</radialGradient>" ++ all);
    defer radial.deinit();
    try expectRed(radial, 0, 0, @sqrt(0.5) / 20.0);
    try expectRed(radial, 10, 0, @sqrt(10.5 * 10.5 + 0.25) / 20.0);
    try expectRed(radial, 30, 30, 1.0);

    var linear = try enormous("<linearGradient id='g' " ++ user ++ ">" ++ red_to_blue ++ "</linearGradient>" ++ all);
    defer linear.deinit();
    try expectRed(linear, 0, 20, 0.5 / 40.0);
    try expectRed(linear, 30, 5, 30.5 / 40.0);

    // Four pixels wide, with dashes and gaps of ten.
    const across = "<path d='M0 5e19H1e20' stroke='red' stroke-width='1e19' ";
    var solid = try enormous(across ++ "/>");
    defer solid.deinit();
    try expectAlpha(solid, 15, 19, 255);
    try expectAlpha(solid, 15, 16, 0);
    var dashes = try enormous(across ++ "stroke-dasharray='25%'/>");
    defer dashes.deinit();
    try expectAlpha(dashes, 5, 19, 255);
    try expectAlpha(dashes, 15, 19, 0);
    try expectAlpha(dashes, 25, 19, 255);
    var corner_of = try enormous("<path d='M1e19 1e20V1e19H1e20' fill='none' stroke='red' stroke-width='1e19'/>");
    defer corner_of.deinit();
    try expectAlpha(corner_of, 2, 2, 255);
    try expectAlpha(corner_of, 1, 1, 0);

    // Corners with a radius of twenty pixels make a circle.
    var round = try enormous("<rect width='1e20' height='1e20' rx='5e19'/>");
    defer round.deinit();
    try expectAlpha(round, 20, 1, 255);
    try expectAlpha(round, 38, 20, 255);
    try expectAlpha(round, 3, 3, 0);
    try expectAlpha(round, 36, 36, 0);
}

test "gradients longer than single precision holds" {
    const stops = "<stop stop-color='red'/><stop offset='1' stop-color='blue'/>";
    const rect = "<rect width='3e38' height='3e38' fill='url(#g)'/></svg>";
    const cases = .{
        // 6e38 long, and 3e38 of it before the picture.
        .{ "<linearGradient id='g' gradientUnits='userSpaceOnUse' x1='-100%' x2='100%'>" ++ stops ++ "</linearGradient>", 0.5 + 0.5 / 48.0, 0.5 + 23.5 / 48.0 },
        // The far corner is 4.15 radii away.
        .{ "<radialGradient id='g' gradientUnits='userSpaceOnUse' cx='0' cy='0' r='1e38' spreadMethod='repeat'>" ++ stops ++ "</radialGradient>", @sqrt(2.0) * 3.0 * 0.5 / 24.0, @sqrt(2.0) * 3.0 * 23.5 / 24.0 - 4.0 },
    };
    inline for (cases) |c| {
        var image = try root.renderSvg(gpa, "<svg width='3e38' height='3e38'>" ++ c[0] ++ rect, 24, 24, .{});
        defer image.deinit();
        inline for (.{ 0, 23 }, .{ c[1], c[2] }) |at, t| {
            const pixel = image.getPixel(at, at);
            errdefer std.debug.print("{d}: {any}\n", .{ at, pixel });
            try std.testing.expectApproxEqAbs(@as(f32, 255.0 * (1.0 - t)), @as(f32, @floatFromInt(pixel.r)), 1.5);
            try std.testing.expectApproxEqAbs(@as(f32, 255.0 * t), @as(f32, @floatFromInt(pixel.b)), 1.5);
            try std.testing.expectEqual(255, pixel.a);
        }
    }
}

test "opacity multiplies down the tree" {
    var image = try draw("<svg width='10' height='10'><g opacity='0.5'><rect width='10' height='10' opacity='0.5'/></g></svg>");
    defer image.deinit();
    try expectAlpha(image, 5, 5, 64);
}

test "nested group transforms apply to shapes" {
    var image = try draw("<svg width='40' height='10'><g transform='translate(10 0)'><g transform='scale(2)'>" ++
        "<rect width='2' height='5'/></g></g></svg>");
    defer image.deinit();
    try expectAlpha(image, 9, 5, 0);
    try expectAlpha(image, 10, 5, 255);
    try expectAlpha(image, 13, 9, 255);
    try expectAlpha(image, 14, 5, 0);
}

test "preserveAspectRatio places the viewBox" {
    const cases = .{
        .{ "xMidYMid meet", 9, 0, 10, 255 },
        .{ "xMinYMin meet", 0, 255, 25, 0 },
        .{ "xMaxYMax meet", 15, 0, 25, 255 },
        .{ "none", 0, 255, 39, 255 },
        .{ "xMidYMid slice", 0, 255, 39, 255 },
    };
    inline for (cases) |case| {
        var image = try draw("<svg width='40' height='20' viewBox='0 0 10 10' preserveAspectRatio='" ++
            case[0] ++ "'><rect width='10' height='10'/></svg>");
        defer image.deinit();
        try expectAlpha(image, case[1], 10, case[2]);
        try expectAlpha(image, case[3], 10, case[4]);
    }
}

test "use with xlink, cycles and depth" {
    var image = try draw("<svg width='20' height='20'><defs><rect id='r' width='5' height='5'/></defs><use xlink:href='#r' x='10' y='10'/></svg>");
    defer image.deinit();
    try expectAlpha(image, 12, 12, 255);
    try expectAlpha(image, 2, 2, 0);

    try std.testing.expectError(error.UseCycleDetected, draw("<svg width='9' height='9'><g id='a'><use href='#a'/></g></svg>"));

    const chain = "<svg width='9' height='9'><defs><rect id='a' width='5' height='5'/><use id='b' href='#a'/>" ++
        "<use id='c' href='#b'/></defs><use href='#c'/></svg>";
    try std.testing.expectError(error.UseDepthExceeded, root.renderSvg(gpa, chain, null, null, .{ .max_use_depth = 2 }));
    var deep_enough = try root.renderSvg(gpa, chain, null, null, .{ .max_use_depth = 3 });
    deep_enough.deinit();
}

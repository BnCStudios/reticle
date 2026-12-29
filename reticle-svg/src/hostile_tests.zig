//! Limits, broken input and allocation failure. Everything here ends in a
//! picture or an error, without a panic or a leak.

const std = @import("std");
const builtin = @import("builtin");
const root = @import("root.zig");
const path = root.path;

const gpa = std.testing.allocator;

/// Uses every feature of the module.
const representative =
    \\<?xml version="1.0"?>
    \\<!DOCTYPE svg>
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" width="48" height="48" preserveAspectRatio="xMidYMid meet">
    \\ <!-- gradients, clips and shapes -->
    \\ <![CDATA[ unused ]]>
    \\ <title>a &amp; b &#x41; &lt;</title>
    \\ <defs>
    \\  <linearGradient id="a" x1="0%" y1="0" x2="100%" spreadMethod="reflect"><stop offset="0" stop-color="#f00"/><stop offset="1" style="stop-color: rgb(0,0,255); stop-opacity: .5"/></linearGradient>
    \\  <radialGradient id="b" href="#a" gradientUnits="userSpaceOnUse" cx="24" cy="24" r="12" gradientTransform="rotate(30 24 24)"/>
    \\  <clipPath id="c" transform="translate(1,1)"><circle cx="24" cy="24" r="20"/></clipPath>
    \\  <clipPath id="d"><rect width="40" height="40" transform="skewX(5)"/></clipPath>
    \\  <rect id="e" width="8" height="8" rx="2"/>
    \\ </defs>
    \\ <g clip-path="url(#c)" transform="matrix(1 0 0 1 0 0)" opacity="0.9" color="teal">
    \\  <rect x="2" y="2" width="44" height="44" fill="url(#a)" clip-path="url(#d)"/>
    \\  <ellipse cx="24" cy="24" rx="12" ry="9" fill="url(#b)" stroke="currentColor" stroke-width="2"/>
    \\  <use href="#e" x="4" y="4" fill="gold"/><use xlink:href="#e" transform="scale(2) rotate(10) skewY(3)" x="10" y="10"/>
    \\  <path fill-rule="evenodd" style="fill:#0a08;stroke:navy" stroke-linejoin="round" stroke-linecap="round" d="M4 40l4-4h4v4H8V44C9 45 11 45 12 44S15 43 16 44Q18 46 20 44T24 44A3 3 0 0130 44a3,3,30,1,0,6,0zm0-2L8 30"/>
    \\  <polyline points="2,24 10,20 18,28 26,20" fill="none" stroke="black" stroke-width="3" stroke-dasharray="4 2 1" stroke-dashoffset="-3"/>
    \\  <polygon points="30,30 44,32 36,44" stroke="red" stroke-width="4" stroke-miterlimit="2" stroke-linecap="square"/>
    \\  <line x1="0" y1="47" x2="100%" y2="47" stroke="lime" stroke-width="2"/>
    \\ </g>
    \\</svg>
;

/// Small enough to keep a fuzz case quick, whatever it says.
const fuzz_limits: root.svg.Limits = .{
    .max_width = 64,
    .max_height = 64,
    .max_pixels = 64 * 64,
    .max_raster_work = 1 << 22,
    .max_total_points = 4096,
};

/// Finds leaks as `std.testing.allocator` does, without a stack trace for each
/// of the millions of allocations of a fuzz loop.
const LeakCheck = std.heap.DebugAllocator(.{ .stack_trace_frames = 0 });

/// A picture or an error. Running out of memory would be a bug of its own here.
fn attempt(allocator: std.mem.Allocator, source: []const u8) !void {
    var image = root.renderSvg(allocator, source, 24, 24, fuzz_limits) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return,
    };
    image.deinit();
}

test "the representative document renders" {
    var image = try root.renderSvg(gpa, representative, null, null, .{});
    defer image.deinit();
    try std.testing.expect(image.getPixel(10, 30).a > 0);
}

test "truncation at every byte" {
    const closed = std.mem.lastIndexOf(u8, representative, "</svg>").? + "</svg>".len;
    for (0..representative.len + 1) |len| {
        errdefer std.debug.print("length {d}\n", .{len});
        const cut = try gpa.dupe(u8, representative[0..len]);
        defer gpa.free(cut);
        if (len < closed) {
            if (root.renderSvg(gpa, cut, 24, 24, fuzz_limits)) |image| {
                var unexpected = image;
                unexpected.deinit();
                return error.TestUnexpectedResult;
            } else |err| try std.testing.expect(err == error.MalformedXml or err == error.MissingSvgRoot);
        } else try attempt(gpa, cut);
    }
}

test "every byte changed" {
    var leaks: LeakCheck = .{ .backing_allocator = gpa };
    defer std.testing.expect(leaks.deinit() == .ok) catch @panic("leak");
    const text = try gpa.dupe(u8, representative);
    defer gpa.free(text);
    for (text, 0..) |original, at| {
        for ([_]u8{ original ^ 0x01, original ^ 0x80, '<', '"', '&', '9' }, 0..) |byte, i| {
            // Debug is slow, so it takes two of the six for each byte, in turn.
            if (builtin.mode == .debug and i % 3 != at % 3) continue;
            errdefer std.debug.print("byte {d} as {d}\n", .{ at, byte });
            text[at] = byte;
            try attempt(leaks.allocator(), text);
        }
        text[at] = original;
    }
}

test "random damage" {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const text = try gpa.dupe(u8, representative);
    defer gpa.free(text);
    for (0..1500) |round| {
        errdefer std.debug.print("round {d}\n", .{round});
        @memcpy(text, representative);
        for (0..random.intRangeAtMost(usize, 2, 12)) |_| {
            const at = random.uintLessThan(usize, text.len);
            const from = random.uintLessThan(usize, text.len);
            const len = @min(random.intRangeAtMost(usize, 1, 16), text.len - @max(at, from));
            if (random.boolean()) {
                text[at] = random.int(u8);
            } else {
                std.mem.copyForwards(u8, text[at..][0..len], representative[from..][0..len]);
            }
        }
        try attempt(gpa, text);
    }
}

test "random path data, transforms and dashes" {
    var prng: std.Random.DefaultPrng = .init(0xbeef);
    const random = prng.random();
    const alphabet = "MmLlHhVvCcSsQqTtAaZz0123456789012345678901234567890123456789   ,,..--+eE";
    var data: [160]u8 = undefined;
    var dashes: [24]u8 = undefined;
    for (0..3000) |round| {
        for (&data) |*c| c.* = alphabet[random.uintLessThan(usize, alphabet.len)];
        data[0] = 'M';
        for (&dashes) |*c| c.* = "0123456789 .-e"[random.uintLessThan(usize, 14)];
        const source = try std.fmt.allocPrint(gpa, "<svg width='32' height='32'><path d='{s}' stroke='red' stroke-width='3' " ++
            "stroke-linecap='round' stroke-dasharray='{s}' stroke-dashoffset='{s}' transform='rotate({s}) scale({s})'/></svg>", .{
            data, dashes, dashes[5..12], dashes[0..4], dashes[12..18],
        });
        defer gpa.free(source);
        errdefer std.debug.print("round {d}: {s}\n", .{ round, source });
        try attempt(gpa, source);
    }
}

test "numbers that are words or too large" {
    const documents = [_][]const u8{
        "<svg width='#' height='#'><rect width='5' height='5'/></svg>",
        "<svg width='20' height='20' viewBox='0 0 # #'><rect width='5' height='5'/></svg>",
        "<svg width='20' height='20' viewBox='# # 20 20'><rect width='5' height='5' stroke='red'/></svg>",
        "<svg width='20' height='20'><polygon points='0,0 #,5 5,# 9,9' stroke='red' stroke-width='#' stroke-linejoin='round'/></svg>",
        "<svg width='20' height='20'><g transform='translate(#,#) rotate(# # #)'><path d='M0 0A# # # 1 1 # # h# v-# t# # s# # # #z' stroke='red' stroke-linecap='round'/></g></svg>",
        "<svg width='20' height='20'><radialGradient id='g' cx='#' cy='#' r='#' gradientUnits='userSpaceOnUse' gradientTransform='scale(#)'><stop offset='#' stop-color='rgba(#,#,#,#)'/><stop offset='#%'/></radialGradient><rect width='#%' height='9' fill='url(#g)'/></svg>",
        "<svg width='20' height='20'><clipPath id='c' transform='skewY(#)'><ellipse rx='#' ry='#'/></clipPath><rect width='9' height='9' clip-path='url(#c)' opacity='#' stroke='red' stroke-width='#%' stroke-dasharray='# #' stroke-dashoffset='-#'/></svg>",
    };
    const numbers = [_][]const u8{ "nan", "NaN", "inf", "-inf", "infinity", "1e999", "-1e999", "3.4028235e38", "4e9", "-0", "0x10", "" };
    for (documents) |document| for (numbers) |number| {
        const marked = try std.mem.replaceOwned(u8, gpa, document, "url(#", "url(\x01");
        defer gpa.free(marked);
        const text = try std.mem.replaceOwned(u8, gpa, marked, "#", number);
        defer gpa.free(text);
        std.mem.replaceScalar(u8, text, 1, '#');
        errdefer std.debug.print("{s}\n", .{text});
        try attempt(gpa, text);
    };
}

fn repeated(comptime text: []const u8, comptime times: usize) *const [text.len * times]u8 {
    return comptime blk: {
        @setEvalBranchQuota(times * 4 + 1000);
        var out: [text.len * times]u8 = undefined;
        for (0..times) |i| @memcpy(out[i * text.len ..][0..text.len], text);
        const final = out;
        break :blk &final;
    };
}

fn expectError(expected: anyerror, source: []const u8, limits: root.svg.Limits) !void {
    try std.testing.expectError(expected, root.renderSvg(gpa, source, null, null, limits));
}

test "document limits" {
    const plain = "<svg width='8' height='8'><g><rect width='8' height='8'/></g></svg>";
    try expectError(error.InputTooLarge, plain, .{ .max_input_bytes = 10 });
    try expectError(error.NodeLimitExceeded, plain, .{ .max_nodes = 2 });
    try expectError(error.DepthLimitExceeded, plain, .{ .max_depth = 2 });
    try expectError(error.AttrLimitExceeded, plain, .{ .max_attrs_per_node = 1 });
    try expectError(error.CommandLimitExceeded, "<svg width='8' height='8'><path d='M0 0 1 1'/></svg>", .{ .max_path_commands = 1 });
    try expectError(error.PointLimitExceeded, "<svg width='8' height='8'><path d='M0 0 8 0 8 8'/></svg>", .{ .max_total_points = 2 });
    try expectError(error.PointLimitExceeded, "<svg width='8' height='8'><polygon points='0 0 8 0 8 8'/></svg>", .{ .max_total_points = 2 });
    try expectError(error.PointLimitExceeded, "<svg width='8' height='8'><clipPath id='c'><path d='M0 0 8 0 8 8'/></clipPath>" ++
        "<line x2='8' clip-path='url(#c)'/></svg>", .{ .max_total_points = 2 });
}

test "nesting beyond the depth limit" {
    const source = "<svg>" ++ repeated("<g>", 5000) ++ repeated("</g>", 5000) ++ "</svg>";
    try expectError(error.DepthLimitExceeded, source, .{});
}

test "oversized output" {
    for ([_][]const u8{
        "<svg width='2049' height='8'/>",
        "<svg width='8' height='1e9'/>",
        "<svg width='1e999' height='8'/>",
        "<svg width='-1' height='8'/>",
        "<svg width='0' height='8'/>",
        "<svg viewBox='0 0 100001 8' width='8' height='8'/>",
        "<svg viewBox='0 0 1e999 8' width='8' height='8'/>",
        "<svg viewBox='0 0 0 8' width='8' height='8'/>",
        "<svg viewBox='0 0 -8 8' width='8' height='8'/>",
        "<svg viewBox='0 0 4096 4096'/>",
    }) |source| {
        errdefer std.debug.print("{s}\n", .{source});
        try expectError(error.DimensionLimitExceeded, source, .{});
    }
    try expectError(error.InvalidViewBox, "<svg viewBox='0 0 8'/>", .{});

    var doc = try root.svg.parseDocument(gpa, "<svg width='8' height='8'/>", .{});
    defer doc.deinit();
    try std.testing.expectError(error.DimensionLimitExceeded, root.raster.render(gpa, &doc, 0, 8, .{}));
    try std.testing.expectError(error.DimensionLimitExceeded, root.raster.render(gpa, &doc, 2049, 8, .{}));
    try std.testing.expectError(error.DimensionLimitExceeded, root.raster.render(gpa, &doc, 9, 8, .{ .max_pixels = 71 }));
    // Sizes whose byte count does not fit are refused before any allocation.
    const huge = std.math.maxInt(u32);
    try std.testing.expectError(error.DimensionLimitExceeded, root.raster.render(std.testing.failing_allocator, &doc, huge, huge, .{
        .max_width = huge,
        .max_height = huge,
        .max_pixels = std.math.maxInt(usize),
    }));
}

test "reuse cannot multiply work without bound" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    try text.appendSlice(gpa, "<svg width='8' height='8'><defs><rect id='l0' width='8' height='8'/>");
    for (1..8) |level| {
        try text.print(gpa, "<g id='l{d}'>", .{level});
        for (0..8) |_| try text.print(gpa, "<use href='#l{d}'/>", .{level - 1});
        try text.appendSlice(gpa, "</g>");
    }
    try text.appendSlice(gpa, "</defs><use href='#l7'/></svg>");
    try expectError(error.RenderOpLimitExceeded, text.items, .{});
}

test "clip path children count as work" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    try text.appendSlice(gpa, "<svg width='8' height='8'><clipPath id='c'>" ++ repeated("<rect width='1' height='1'/>", 100) ++ "</clipPath>");
    for (0..50) |_| try text.appendSlice(gpa, "<rect width='8' height='8' clip-path='url(#c)'/>");
    try text.appendSlice(gpa, "</svg>");
    try expectError(error.RenderOpLimitExceeded, text.items, .{});
}

test "the raster work budget" {
    const covering = "<svg width='64' height='64'>" ++ repeated("<rect width='64' height='64'/>", 20) ++ "</svg>";
    // Four bytes of attributes, two upright edges, then 64 rows of the width and
    // four samples of each edge.
    const each = 8 * 4 + 2 + 64 * (64 + 4 * 2);
    try expectError(error.RenderWorkLimitExceeded, covering, .{ .max_raster_work = 20 * each - 1 });
    var fits = try root.renderSvg(gpa, covering, null, null, .{ .max_raster_work = 20 * each });
    fits.deinit();
    // Edges count even when the shape is outside the picture.
    const outside = "<svg width='8' height='8'>" ++ repeated("<rect x='99' y='99' width='4' height='4'/>", 3) ++ "</svg>";
    try expectError(error.RenderWorkLimitExceeded, outside, .{ .max_raster_work = 5 });
    // So does every clip mask.
    const masked = "<svg width='64' height='64'><clipPath id='c'/><rect width='1' height='1' clip-path='url(#c)'/></svg>";
    try expectError(error.RenderWorkLimitExceeded, masked, .{ .max_raster_work = 64 * 64 - 1 });
}

test "attribute text read again through use counts as work" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    // A long path that lies outside the picture, drawn over and over.
    try text.appendSlice(gpa, "<svg width='8' height='8'><defs><path id='p' d='M99 99" ++ repeated(" 99 99", 1000) ++ "'/></defs>");
    for (0..100) |_| try text.appendSlice(gpa, "<use href='#p'/>");
    try text.appendSlice(gpa, "</svg>");
    try expectError(error.RenderWorkLimitExceeded, text.items, .{ .max_raster_work = 1 << 20 });
    var fits = try root.renderSvg(gpa, text.items, null, null, .{});
    fits.deinit();
}

test "dashes over all subpaths are bounded" {
    const source = "<svg width='8' height='8'><path d='" ++ repeated("M0 0H1000", 8) ++
        "' stroke='red' stroke-dasharray='1'/></svg>";
    try expectError(error.PointLimitExceeded, source, .{ .max_total_points = 64 });
}

test "every allocation may fail" {
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var image = try root.renderSvg(allocator, representative, 16, 16, .{});
            image.deinit();
        }
    }.run, .{});
}

test "allocation failure in path data and shapes" {
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn run(allocator: std.mem.Allocator) !void {
            const data = try path.parsePathData(allocator, "M0 0L9 0 9 9ZL4 4M1 1C2 2 3 3 4 4A2 2 0 0 1 8 8", .{});
            path.freeSubpaths(allocator, data);
            const rect = try path.buildRect(allocator, 0, 0, 9, 9, 2, 2, .{});
            path.freeSubpaths(allocator, rect);
        }
    }.run, .{});
}

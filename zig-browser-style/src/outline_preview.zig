//! Visible test-only TrueType proof. The glyph ink below is native Zig-decoded
//! outline geometry, never SVG <text> or a delegate font renderer.
const std = @import("std");
const metrics = @import("sfnt_metrics.zig");
const decoder = @import("sfnt_outline.zig");

const pad: f64 = 24;

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 4) return error.ExpectedTrustedFontSizeAndAsciiText;
    const px = try std.fmt.parseInt(u16, args[2], 10);
    const text = args[3];
    if (px < 12 or px > 128 or text.len == 0 or text.len > 48) return error.PreviewBounds;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], a, .limited(4 * 1024 * 1024));
    const font = try metrics.Font.parse(bytes);
    const outlines = try decoder.OutlineFont.parse(bytes);
    if (font.ascent <= 0 or font.descent > 0) return error.UnsupportedMetrics;

    const scale = @as(f64, @floatFromInt(px)) / @as(f64, @floatFromInt(font.units_per_em));
    const q = scale / 2;
    const baseline = pad + @as(f64, @floatFromInt(font.ascent)) * scale;
    const height: u32 = @intFromFloat(@ceil(baseline - @as(f64, @floatFromInt(font.descent)) * scale + pad));
    var pen: f64 = pad;
    var scratch: [decoder.max_points + 2 * decoder.max_contours]decoder.Segment = undefined;
    var paths: std.Io.Writer.Allocating = .init(a);
    for (text) |ch| {
        if (ch < 0x20 or ch > 0x7e) return error.AsciiOnly;
        const glyph = font.glyphForCodepoint(ch) orelse return error.UnmappedCharacter;
        const advance = font.advanceForGlyph(glyph) orelse return error.UnmappedCharacter;
        const segments = try outlines.glyphSegments(glyph, &scratch);
        if (segments.len != 0) {
            try paths.writer.print("<path data-glyph=\"{d}\" d=\"", .{glyph});
            for (segments) |segment| {
                switch (segment) {
                    .move => |p| {
                        try paths.writer.writeAll("M");
                        try point(&paths.writer, p, pen, baseline, q);
                    },
                    .line => |p| {
                        try paths.writer.writeAll("L");
                        try point(&paths.writer, p, pen, baseline, q);
                    },
                    .quad => |quadratic| {
                        try paths.writer.writeAll("Q");
                        try point(&paths.writer, quadratic.control, pen, baseline, q);
                        try point(&paths.writer, quadratic.end, pen, baseline, q);
                    },
                    .close => try paths.writer.writeAll("Z"),
                }
            }
            try paths.writer.writeAll("\"/>\n");
        }
        pen += @as(f64, @floatFromInt(advance)) * scale;
    }
    const width: u32 = @intFromFloat(@ceil(pen + pad));
    var out_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out_buffer);
    const writer = &stdout.interface;
    try writer.print(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}\" height=\"{d}\" viewBox=\"0 0 {d} {d}\" data-baseline=\"{d:.6}\" data-origin=\"24\">\n" ++
            "<rect width=\"100%\" height=\"100%\" fill=\"#fff\"/><g fill=\"#19354d\">\n",
        .{ width, height, width, height, baseline },
    );
    try writer.writeAll(paths.written());
    try writer.writeAll("</g></svg>\n");
    try writer.flush();
}

fn point(w: *std.Io.Writer, p: decoder.Point, pen: f64, baseline: f64, q: f64) !void {
    try w.print("{d:.6} {d:.6} ", .{
        pen + @as(f64, @floatFromInt(p.x)) * q,
        baseline - @as(f64, @floatFromInt(p.y)) * q,
    });
}

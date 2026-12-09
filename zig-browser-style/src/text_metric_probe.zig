//! Local test tool: run the real CSS cascade and trusted SFNT metrics through
//! the single-face strut calculator. This tool is not an engine font loader.
const std = @import("std");
const cascade = @import("cascade.zig");
const strut = @import("inline_strut.zig");
const sfnt = @import("sfnt_metrics.zig");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 3) return error.ExpectedTrustedFontFileAndAsciiSample;
    const font_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], a, .limited(4 * 1024 * 1024));
    const font = try sfnt.Font.parse(font_bytes);
    if (font.ascent < 0 or font.descent > 0) return error.UnsupportedFaceMetrics;
    var read_buffer: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &read_buffer);
    const css = try stdin.interface.allocRemaining(a, .limited(8192));
    const sheet = try a.create(cascade.Program);
    try cascade.parseInto(css, .inline_only, sheet);
    const e_root: cascade.Element = .{ .tag = "html", .root = true };
    const e_parent: cascade.Element = .{ .tag = "div", .id = "parent" };
    const e_child: cascade.Element = .{ .tag = "div", .id = "child" };
    const root = try sheet.computeResolved(e_root, &.{}, null, .{}, a);
    const parent = try sheet.computeResolved(e_parent, &.{e_root}, null, root, a);
    const child = try sheet.computeResolved(e_child, &.{ e_parent, e_root }, null, parent, a);
    const face: strut.Face = .{
        .units_per_em = font.units_per_em,
        .ascent = @intCast(font.ascent),
        .descent = @intCast(-@as(i32, font.descent)),
        .line_gap = font.line_gap,
    };
    const obs_parent = try observe(parent, font, face, args[2]);
    const obs_child = try observe(child, font, face, args[2]);
    var write_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &write_buffer);
    try std.json.Stringify.value(.{ .parent = obs_parent, .child = obs_child, .face = face }, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}

const Observation = struct {
    font_px: f64,
    line_px: ?f64,
    bounds: strut.Bounds,
    unshaped_advance: f64,
};

fn observe(css: cascade.Computed, font: sfnt.Font, face: strut.Face, sample: []const u8) !Observation {
    if (sample.len == 0 or sample.len > 128) return error.SampleLimit;
    const line_height: cascade.LineHeight.Computed = css.style.line_height orelse .normal;
    const used = try line_height.used(css.font_px);
    const scale = css.font_px / @as(f64, @floatFromInt(font.units_per_em));
    var units: u32 = 0;
    for (sample) |c| {
        if (c < 0x20 or c > 0x7e) return error.AsciiSampleRequired;
        units += font.advanceForCodepoint(c) orelse return error.UnmappedCharacter;
    }
    return .{
        .font_px = css.font_px,
        .line_px = switch (used) {
            .px => |v| v,
            .font_metrics => null,
        },
        .bounds = try strut.contribution(face, css.font_px, line_height, true),
        .unshaped_advance = @as(f64, @floatFromInt(units)) * scale,
    };
}

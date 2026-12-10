//! Consume the same typed TrueType contours as the trusted SVG writer.
//! No text remeasure, alternate face, or conversion through source strings.
//! This is the native engine's unhinted coverage, not a claim of FreeType
//! or Chromium bitmap equivalence.
const std = @import("std");
const intake = @import("intake");
const typed = @import("trusted_text");
const coverage = intake.SvgPathCoverage;
const path = intake.SvgSymbols;
pub const limit = path.max_path_segments;
const Position = struct {
    x_64: u32,
    x_sub64: u16 = 0,
    y_64: i64,
    px: f64,
    units_per_em: u16,
};

fn x(p: typed.Point) f64 { return @floatFromInt(p.x); }
fn y(p: typed.Point) f64 { return -@as(f64,@floatFromInt(p.y)); }

pub fn transform(segments: []const typed.Segment, dest: []path.PathSegment) ![]const path.PathSegment {
    if (segments.len == 0 or segments.len > limit or dest.len < segments.len or segments[0] != .move)
        return error.UnprovedNativeGlyph;
    for (segments,dest[0..segments.len]) |s,*d| d.* = switch (s) {
        .move => |p| .{.command=.move,.arguments=.{x(p),y(p),0,0,0,0,0}},
        .line => |p| .{.command=.line,.arguments=.{x(p),y(p),0,0,0,0,0}},
        .quad => |q| .{.command=.quadratic,.arguments=.{x(q.control),y(q.control),x(q.end),y(q.end),0,0,0}},
        .close => .{.command=.close,.arguments=@splat(0)},
    };
    return dest[0..segments.len];
}

pub fn sample(segments: []const typed.Segment, position: Position, sx: i32, sy: i32, width: u32, height: u32, storage: []path.PathSegment, mask: []u16) !void {
    if (position.units_per_em == 0 or position.px < 1 or position.px > 128 or position.x_sub64 > 1023 or
        @abs(position.y_64)>4096*64 or position.x_64>4096*64)
        return error.UnprovedNativeGlyph;
    try coverage.rasterize(try transform(segments,storage), .{
        .x = @as(f64,@floatFromInt(position.x_64))/64+@as(f64,@floatFromInt(position.x_sub64))/65536,
        .y = @as(f64,@floatFromInt(position.y_64))/64,
        .scale = position.px/(@as(f64,@floatFromInt(position.units_per_em))*2),
        .sx=sx,.sy=sy,.width=width,.height=height,
    },.nonzero,mask);
}

test "true design-unit outlines and fractional pen go through typed winding coverage" {
    const design: []const typed.Segment = &.{
        .{.move=.{.x=0,.y=0}}, .{.line=.{.x=200,.y=0}},
        .{.line=.{.x=200,.y=200}}, .{.line=.{.x=0,.y=200}}, .close,
    };
    var output: [15]u16 = undefined;
    var commands: [10]path.PathSegment = undefined;
    try sample(design,.{.x_64=32,.y_64=128,.px=2,.units_per_em=100},0,0,5,3,&commands,&output);
    try std.testing.expectEqualSlices(u16,&.{32768,65535,32768,0,0,32768,65535,32768,0,0,0,0,0,0,0},&output);
    try std.testing.expectError(error.UnprovedNativeGlyph,sample(design[1..],.{.x_64=32,.y_64=128,.px=2,.units_per_em=100},0,0,5,3,&commands,&output));
}

//! Source material for a deferred three-stop gradient. No paint authority.
//! Own numeric data; never retain the var() expansion scratch.
const std = @import("std");
const font = @import("font_length.zig");
const fault = error.UnsupportedRamp;
const ws = " \n\r\t\x0c";
pub const Ramp = struct {
    middle_alpha: f64,
    // The three unpositioned stops' computed progress.
    pub const positions: [3]f64 = .{ 0, 0.5, 1 };
};

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn part(input: *[]const u8) ![]const u8 {
    const s = input.*;
    var nested = false;
    for (s, 0..) |c, i| switch (c) {
        '(' => {
            if (nested) return fault;
            nested = true;
        },
        ')' => {
            if (!nested) return fault;
            nested = false;
        },
        ',' => if (!nested) {
            input.* = s[i + 1 ..];
            return trim(s[0..i]);
        },
        '\\', '/', '\'', '"', 0 => return fault,
        else => {},
    };
    if (nested) return fault;
    input.* = "";
    return trim(s);
}

pub fn parse(source: []const u8) !Ramp {
    const raw = trim(source);
    const prefix = "linear-gradient(";
    if (raw.len <= prefix.len + 1 or raw.len > 384 or !std.ascii.startsWithIgnoreCase(raw, prefix) or raw[raw.len - 1] != ')')
        return fault;
    var input = raw[prefix.len .. raw.len - 1];
    if (!std.ascii.eqlIgnoreCase(try part(&input), "to right") or
        !std.ascii.eqlIgnoreCase(try part(&input), "transparent")) return fault;
    const center = try part(&input);
    if (center.len <= 7 or !std.ascii.startsWithIgnoreCase(center, "hsla(") or center[center.len - 1] != ')')
        return fault;
    var channels = std.mem.splitScalar(u8, center[5 .. center.len - 1], ',');
    const hue = font.number(trim(channels.next() orelse return fault)) orelse return fault;
    const saturation = trim(channels.next() orelse return fault);
    const lightness = trim(channels.next() orelse return fault);
    const alpha = font.number(trim(channels.next() orelse return fault)) orelse return fault;
    if (hue != 0 or !std.mem.eql(u8, saturation, "0%") or !std.mem.eql(u8, lightness, "100%") or
        channels.next() != null or !std.math.isFinite(alpha) or alpha <= 0 or alpha >= 1)
        return fault;
    // The final term must not have a top-level comma, including a trailing one.
    if (!std.ascii.eqlIgnoreCase(trim(input), "transparent")) return fault;
    return .{ .middle_alpha = alpha };
}

test "retains exactly the authored ramp and no guessed stop positions" {
    const actual = "linear-gradient(to right, transparent ,hsla(0,0%,100%,.1) ,transparent )";
    const ramp = try parse(actual);
    try std.testing.expectEqual(@as(f64, 0.1), ramp.middle_alpha);
    for ([_][]const u8{
        "linear-gradient(to left,transparent,hsla(0,0%,100%,.1),transparent)",
        "linear-gradient(to right,transparent,hsla(0,0%,100%,.1) 25%,transparent)",
        "linear-gradient(to right,transparent,hsla(0,0%,100%,.1),transparent,)",
        "linear-gradient(to right,transparent,hsla(0,0%,100%,1),transparent)",
    }) |s| try std.testing.expectError(fault, parse(s));
}

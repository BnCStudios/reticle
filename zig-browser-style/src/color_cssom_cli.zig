const std = @import("std");
const C = @import("color_cssom.zig");

pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}
fn run(init: std.process.Init) !void {
    var prompt_buf: [512]u8 = undefined;
    var source = std.Io.File.stdin().reader(init.io, &prompt_buf);
    const input = try source.interface.allocRemaining(init.arena.allocator(), .limited(2048));
    var fields = std.mem.splitScalar(u8, input, 0);
    const mode = fields.next() orelse return error.BadInput;
    const raw = fields.next() orelse return error.BadInput;
    const a = if (std.mem.eql(u8, mode, "specified")) C.specified(raw) else result: {
        if (!std.mem.eql(u8, mode, "computed")) return error.BadInput;
        const current = fields.next() orelse return error.BadInput;
        const font = fields.next() orelse return error.BadInput;
        const scheme = fields.next() orelse return error.BadInput;
        const wide = fields.next() orelse "";
        var vars: [12]@import("variables.zig").Property = undefined;
        var used: usize = 0;
        while (fields.next()) |key| {
            if (used == vars.len or !std.mem.startsWith(u8, key, "--")) return error.BadInput;
            vars[used] = .{ .name = key, .value = fields.next() orelse return error.BadInput };
            used += 1;
        }
        break :result C.computed(raw, .{
            .current = if (current.len > 0) current else null,
            .font_px = if (font.len > 0) try std.fmt.parseFloat(f64, font) else null,
            .container_width_px = if (wide.len > 0) try std.fmt.parseFloat(f64, wide) else null,
            .variables = vars[0..used],
            .scheme = std.meta.stringToEnum(@import("color_scheme.zig").Scheme, scheme),
        });
    };
    if (fields.next() != null) return error.BadInput;
    var stdout_buf: [512]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &stdout_buf);
    switch (a) {
        .valid => |value| {
            if (std.mem.eql(u8, mode, "specified")) {
                const second = C.specified(value.slice());
                if (second != .valid or !std.mem.eql(u8, second.valid.slice(), value.slice())) return error.NonIdempotent;
            }
            try std.json.Stringify.value(.{ .status = "valid", .serialized = value.slice() }, .{}, &out.interface);
        },
        .invalid => try out.interface.writeAll("{\"status\":\"invalid\",\"serialized\":\"\"}"),
        .unsupported => try out.interface.writeAll("{\"status\":\"unsupported\",\"serialized\":\"\"}"),
    }
    try out.interface.writeByte('\n');
    try out.interface.flush();
}

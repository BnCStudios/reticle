const std = @import("std");
const page = @import("page");

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buf: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buf);
        stderr.interface.print("zig-js-page: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const snapshot = args.len == 2 and std.mem.eql(u8, args[1], "snapshot");
    const activate = args.len == 4 and std.mem.eql(u8, args[1], "activate");
    const keyboard = args.len == 4 and std.mem.eql(u8, args[1], "keyboard");
    const pointer = args.len == 5 and std.mem.eql(u8, args[1], "pointer");
    const sequence = args.len >= 4 and args.len <= 66 and args.len % 2 == 0 and std.mem.eql(u8, args[1], "sequence");
    if (!snapshot and !activate and !keyboard and !pointer and !sequence) return error.ExpectedCommand;
    const a = init.gpa;
    var buffer: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &buffer);
    const input = try stdin.interface.allocRemaining(a, .limited(page.max_input + 1));
    defer a.free(input);
    var browser = try page.Page.init(a, input);
    defer browser.deinit();
    if (keyboard) {
        try browser.activateKeyboard(try std.fmt.parseInt(u32, args[2], 10), args[3]);
    } else if (pointer) {
        try browser.activatePointer(
            try std.fmt.parseInt(u32, args[2], 10),
            try std.fmt.parseInt(u32, args[3], 10),
            try std.fmt.parseInt(u32, args[4], 10),
        );
    } else if (!snapshot) {
        var i: usize = 2;
        while (i < args.len) : (i += 2) try browser.activate(try std.fmt.parseInt(u32, args[i], 10), args[i + 1]);
    }
    var result: std.Io.Writer.Allocating = .init(a);
    defer result.deinit();
    try browser.snapshot(&result.writer);
    try result.writer.writeByte('\n');
    var out_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out_buffer);
    try stdout.interface.writeAll(result.written());
    try stdout.interface.flush();
}

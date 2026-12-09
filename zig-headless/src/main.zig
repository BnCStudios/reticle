const std = @import("std");
const dom = @import("dom");
const response = @import("response");
const preview = @import("preview");

const CliError = error{InvalidCommand};

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        if (err == error.InvalidCommand) {
            stderr.interface.writeAll("usage: zig-headless <inspect|inspect-http|preview-svg> PATH\n") catch {};
        } else {
            stderr.interface.print("zig-headless: {s}\n", .{@errorName(err)}) catch {};
        }
        stderr.interface.flush() catch {};
        return if (err == error.InvalidCommand) 2 else 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) return error.InvalidCommand;
    const inspect_http = std.mem.eql(u8, "inspect-http", args[1]);
    const preview_svg = std.mem.eql(u8, "preview-svg", args[1]);
    if (!inspect_http and !preview_svg and !std.mem.eql(u8, "inspect", args[1])) return error.InvalidCommand;
    const limits: dom.Limits = .{};
    const byte_cap = limits.bytes + (if (inspect_http) @as(usize, 16 * 1024) else 0);
    const bytes = try readRegularFile(init, args[2], byte_cap);
    defer init.gpa.free(bytes);
    const document_bytes = if (inspect_http) try response.body(bytes) else bytes;
    const doc = try dom.parse(init.gpa, document_bytes, limits);
    defer doc.deinit(init.gpa);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    if (preview_svg) {
        try preview.write(init.gpa, doc, &stdout.interface);
    } else {
        try std.json.Stringify.value(.{ .schema = @as(u8, 1), .nodes = doc.nodes }, .{}, &stdout.interface);
        try stdout.interface.writeByte('\n');
    }
    try stdout.interface.flush();
}

// Host boundary: inspect paths explicitly provided by the CLI caller, never
// paths or URLs found in parsed content.
fn readRegularFile(init: std.process.Init, path: []const u8, cap: usize) ![]u8 {
    const dir = std.Io.Dir.cwd();
    const meta = try dir.statFile(init.io, path, .{});
    if (meta.kind != .file) return error.NotRegularFile;
    if (meta.size > cap) return error.InputTooLarge;
    const file = try dir.openFile(init.io, path, .{ .allow_directory = false });
    defer file.close(init.io);
    const opened = try file.stat(init.io);
    if (opened.kind != .file) return error.NotRegularFile;
    if (opened.size > cap) return error.InputTooLarge;
    var buffered = file.reader(init.io, &.{});
    return buffered.interface.allocRemaining(init.gpa, .limited(cap + 1));
}

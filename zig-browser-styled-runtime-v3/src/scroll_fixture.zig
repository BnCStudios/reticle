const std = @import("std");
const paint = @import("painter");

const Command = struct {
    command: enum { current, wheel },
    revision: ?u64 = null,
    delta_y: ?i32 = null,
    x: ?u32 = null,
    y: ?u32 = null,
};
const Point = struct { x: u32, y: u32 };
const State = struct {
    revision: u64 = 1,
    offset_y: u32 = 0,
    max_y: u32,
    pointer: ?Point = null,
};
const Options = @TypeOf(paint.default_options);

fn writeView(writer: *std.Io.Writer, state: State, frame: []const u8) !void {
    try writer.writeAll("{\"state\":");
    try std.json.Stringify.value(state, .{}, writer);
    try writer.writeAll(",\"frame\":");
    try writer.writeAll(frame);
    try writer.writeAll("}\n");
    try writer.flush();
}

fn execute(allocator: std.mem.Allocator, line: []const u8, source: []const u8, options: Options, state: *State, frame: *std.Io.Writer.Allocating) !void {
    const parsed = std.json.parseFromSlice(Command, allocator, line, .{}) catch return error.InvalidScrollCommand;
    defer parsed.deinit();
    const cmd = parsed.value;
    if (cmd.command == .current) {
        if (cmd.revision != null or cmd.delta_y != null or cmd.x != null or cmd.y != null)
            return error.InvalidScrollCommand;
        return;
    }
    if (cmd.revision == null) return error.InvalidScrollCommand;
    if (cmd.revision.? != state.revision) return error.StaleRevision;
    const x = cmd.x orelse return error.InvalidScrollCommand;
    const y = cmd.y orelse return error.InvalidScrollCommand;
    if (x >= options.width or y >= options.height) return error.InvalidScrollPointer;
    const delta = cmd.delta_y orelse return error.InvalidScrollCommand;
    const target: u32 = @intCast(std.math.clamp(@as(i64, state.offset_y) + delta, 0, @as(i64, state.max_y)));
    const pointer: Point = .{ .x = x, .y = y };
    if (target == state.offset_y and std.meta.eql(state.pointer, @as(?Point, pointer))) return;
    const revision = try std.math.add(u64, state.revision, 1);
    if (target != state.offset_y) {
        var next: std.Io.Writer.Allocating = .init(allocator);
        defer next.deinit();
        var target_options = options;
        target_options.scroll_y = target;
        const max_y = try paint.scrollFixtureFrame(allocator, source, target_options, &next.writer);
        if (max_y != state.max_y) return error.UnstableScrollGeometry;
        std.mem.swap(std.Io.Writer.Allocating, frame, &next);
    }
    state.* = .{ .revision = revision, .offset_y = target, .max_y = state.max_y, .pointer = pointer };
}

pub fn run(init: std.process.Init, args: []const [:0]const u8) !void {
    // Only an explicit local file (not a URL), then bounded NDJSON on stdin.
    if (args.len != 3) return error.InvalidViewportArgument;
    const options: Options = .{
        .width = std.fmt.parseInt(u32, args[1], 10) catch return error.InvalidViewportArgument,
        .height = std.fmt.parseInt(u32, args[2], 10) catch return error.InvalidViewportArgument,
        .outer = 0,
        .padding = 0,
        .gap = 0,
    };
    if (options.width == 0 or options.height == 0 or options.width > 2048 or options.height > 2048)
        return error.InvalidViewportArgument;
    const source = try std.Io.Dir.cwd().readFileAlloc(init.io, args[0], init.gpa, .limited(16 * 1024));
    defer init.gpa.free(source);
    var frame: std.Io.Writer.Allocating = .init(init.gpa);
    defer frame.deinit();
    const max_y = try paint.scrollFixtureFrame(init.gpa, source, options, &frame.writer);
    var state: State = .{ .max_y = max_y };
    var out_buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out_buffer);
    try writeView(&stdout.interface, state, frame.written());
    var line_buffer: [1024]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &line_buffer);
    while (try stdin.interface.takeDelimiter('\n')) |line| {
        execute(init.gpa, line, source, options, &state, &frame) catch |err| {
            try std.json.Stringify.value(.{ .@"error" = @errorName(err), .state = state }, .{}, &stdout.interface);
            try stdout.interface.writeByte('\n');
            try stdout.interface.flush();
            continue;
        };
        try writeView(&stdout.interface, state, frame.written());
    }
}

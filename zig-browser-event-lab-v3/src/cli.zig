const std = @import("std");
const core = @import("event.zig");

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var errbuf: [128]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &errbuf);
        stderr.interface.print("zig-event-lab: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if ((args.len != 5 and args.len != 7) or !std.mem.eql(u8, args[1], "activate")) return error.ExpectedActivation;
    const req: core.Activation = .{
        .revision = try std.fmt.parseInt(u32, args[2], 10),
        .target = try std.fmt.parseInt(u32, args[3], 10),
        .input = std.meta.stringToEnum(core.Input, args[4]) orelse return error.InvalidInput,
    };
    var budget: u8 = core.audit_steps.len;
    if (args.len == 7) {
        if (!std.mem.eql(u8, args[5], "--work-limit")) return error.ExpectedActivation;
        budget = try std.fmt.parseInt(u8, args[6], 10);
        if (budget > core.audit_steps.len) return error.InvalidWorkLimit;
    }
    var budget_buf: [8]u8 = undefined;
    const budget_arg = try std.fmt.bufPrint(&budget_buf, "{d}", .{budget});
    var frame: core.Frame = .{};
    try frame.validate(req);

    // Only compile-time source enters Node's script slot. Invocation never
    // uses a shell, source from stdin/argv or caller-supplied environment.
    var env = std.process.Environ.Map.init(init.gpa);
    defer env.deinit();
    const child = try std.process.run(init.gpa, init.io, .{
        .argv = &.{ "node", "--input-type=module", "--eval", @embedFile("listener.js"), "--", "1", "7", @tagName(req.input), budget_arg },
        .environ_map = &env,
        .stdout_limit = .limited(core.max_reply),
        .stderr_limit = .limited(core.max_reply),
        .timeout = .{ .duration = .{ .raw = std.Io.Duration.fromSeconds(3), .clock = .awake } },
    });
    defer init.gpa.free(child.stdout);
    defer init.gpa.free(child.stderr);
    if (!child.term.success() or child.stderr.len > 0) return error.ScriptHostFailed;
    const reply = try core.parseReply(init.gpa, child.stdout);
    defer reply.deinit();
    try frame.commit(req, reply.value, budget);

    var svg_buffer: [512]u8 = undefined;
    const svg = try frame.svg(&svg_buffer);
    var output_buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(.{
        .schema = "zig-event-lab/1",
        .revision = frame.revision,
        .visual = .{ .svg = svg, .revision = frame.revision, .id = frame.target },
        .agent = .{ .revision = frame.revision, .id = frame.target, .label = frame.label(), .selected = frame.selected },
        .trace = reply.value.steps,
    }, .{}, &out.interface);
    try out.interface.writeByte('\n');
    try out.interface.flush();
}

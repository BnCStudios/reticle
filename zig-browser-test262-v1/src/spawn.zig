//! Runs one engine process for one file and variant.

const std = @import("std");
const test262 = @import("test262");

const wire = test262.wire;
const Observation = test262.judge.Observation;

const max_stdout = 256 * 1024;
const max_stderr = 256 * 1024;

pub const Options = struct {
    exe: []const u8,
    /// Reused request file, private to the calling worker.
    request_path: []const u8,
    deadline_ms: u32,
};

pub fn observe(arena: std.mem.Allocator, io: std.Io, options: Options, request: wire.Request) !Observation {
    const text = try std.json.Stringify.valueAlloc(arena, request, .{});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = options.request_path, .data = text });

    const result = std.process.run(arena, io, .{
        .argv = &.{ options.exe, options.request_path },
        .stdout_limit = .limited(max_stdout),
        .stderr_limit = .limited(max_stderr),
        .timeout = (std.Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(options.deadline_ms), .clock = .awake } }).toDeadline(io),
    }) catch |err| switch (err) {
        error.Timeout => return .{ .timeout = try std.fmt.allocPrint(arena, "no result within {d} ms", .{options.deadline_ms}) },
        error.StreamTooLong => return .{ .crash = "the engine process wrote too much output" },
        else => |e| return e,
    };
    switch (result.term) {
        .exited => |code| if (code != 0) return .{ .crash = try describe(arena, "exit code {d}", .{code}, result.stderr) },
        .signal => |signal| return .{ .crash = try describe(arena, "signal {t}", .{signal}, result.stderr) },
        else => return .{ .crash = "the engine process stopped" },
    }
    const response = std.json.parseFromSliceLeaky(wire.Response, arena, result.stdout, .{ .allocate = .alloc_always }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .crash = "the engine process wrote no valid response" },
    };
    return .{ .response = response };
}

/// Keeps the panic or error message and drops thread numbers and addresses,
/// which differ between runs.
fn describe(arena: std.mem.Allocator, comptime how: []const u8, args: anytype, stderr: []const u8) ![]const u8 {
    var cause: []const u8 = "";
    var lines = std.mem.splitScalar(u8, stderr, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "error: ")) cause = line["error: ".len..];
        if (std.mem.startsWith(u8, line, "Segmentation fault")) cause = "segmentation fault";
        if (std.mem.indexOf(u8, line, "panic: ")) |at| cause = line[at + "panic: ".len ..];
        if (cause.len > 0) break;
    }
    const text = try std.fmt.allocPrint(arena, how ++ "{s}{s}", args ++ .{ if (cause.len > 0) ": " else "", cause });
    return wire.clip(arena, text);
}

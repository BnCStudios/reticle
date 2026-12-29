//! Runs one process of our engine for one test.

const std = @import("std");
const web_tests = @import("web_tests");

const Test = web_tests.plan.Test;
const results = web_tests.results;
const Record = results.Record;

const max_output = 128 << 20;

pub const Options = struct {
    exe: []const u8,
    checkout: []const u8,
    /// Reused request file, private to the calling worker.
    request_path: []const u8,
    /// The process has a limit of its own on computing time; this one is for
    /// a process that waits for something.
    deadline_ms: u32,
};

/// For the process itself, before it starts to compute.
/// Linux sends SIGXCPU, which says why the process ended, only below the hard
/// limit. At the hard limit it sends SIGKILL.
pub fn limitComputing(seconds: std.posix.rlim_t) !void {
    try std.posix.setrlimit(.CPU, .{ .cur = seconds, .max = seconds + 5 });
}

pub fn run(arena: std.mem.Allocator, io: std.Io, options: Options, t: Test) !Record {
    const text = try std.json.Stringify.valueAlloc(arena, .{ .checkout = options.checkout, .it = t }, .{});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = options.request_path, .data = text });
    const result = std.process.run(arena, io, .{
        .argv = &.{ options.exe, options.request_path },
        .stdout_limit = .limited(max_output),
        .stderr_limit = .limited(4 << 20),
        .timeout = (std.Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(options.deadline_ms), .clock = .awake } }).toDeadline(io),
    }) catch |err| switch (err) {
        error.Timeout => return ended(t, .timeout, results.never_ended),
        error.StreamTooLong => return ended(t, .fail, results.no_result ++ "it wrote too much"),
        else => |e| return e,
    };
    switch (result.term) {
        .exited => |code| if (code != 0) return ended(t, .fail, try describe(arena, results.no_result ++ "exit code {d}", .{code}, result.stderr)),
        .signal => |signal| return switch (signal) {
            .XCPU => ended(t, .timeout, results.computed_too_long),
            // No fault of a program ends it this way: someone else did, or the
            // machine had no memory left.
            .KILL, .TERM, .INT, .HUP => ended(t, .fail, try describe(arena, results.no_result ++ "ended from outside by signal {t}", .{signal}, "")),
            else => ended(t, .crash, try describe(arena, "signal {t}", .{signal}, result.stderr)),
        },
        else => return ended(t, .fail, results.no_result ++ "it stopped"),
    }
    return std.json.parseFromSliceLeaky(Record, arena, result.stdout, .{ .allocate = .alloc_always }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => ended(t, .fail, results.no_result ++ "it wrote something else"),
    };
}

fn ended(t: Test, outcome: results.Outcome, reason: []const u8) Record {
    return .{ .url = t.url, .kind = t.kind, .outcome = outcome, .reason = reason };
}

/// Keeps the panic or error message and the first place in our sources, and
/// drops thread numbers and addresses, which differ between runs.
pub fn describe(arena: std.mem.Allocator, comptime how: []const u8, args: anytype, stderr: []const u8) ![]const u8 {
    var cause: []const u8 = "";
    var place: []const u8 = "";
    var lines = std.mem.splitScalar(u8, stderr, '\n');
    while (lines.next()) |line| {
        if (cause.len == 0) {
            if (std.mem.cutPrefix(u8, line, "error: ")) |rest| cause = rest;
            if (std.mem.startsWith(u8, line, "Segmentation fault")) cause = "segmentation fault";
            if (std.mem.indexOf(u8, line, "panic: ")) |at| cause = line[at + "panic: ".len ..];
        } else {
            const path = line[0 .. std.mem.indexOf(u8, line, ": 0x") orelse line.len];
            // The last one, because the checkout can be in a directory with such a name too.
            const at = std.mem.lastIndexOf(u8, path, "reticle-") orelse continue;
            place = path[at..];
            break;
        }
    }
    const text = try std.fmt.allocPrint(arena, how ++ "{s}{s}{s}{s}", args ++ .{ if (cause.len > 0) ": " else "", cause, if (place.len > 0) " at " else "", place });
    return results.clip(arena, text);
}

//! Starts a browser with its message pipes on descriptors 3 and 4.

const std = @import("std");
const paired = @import("paired");

/// An executable kept open from hashing to launch, so that what is started is
/// the file that was hashed, whatever its path names by then.
pub const Executable = struct {
    file: std.Io.File,
    sha256: [64]u8,
    /// Names the open file. A program started through it still finds the files
    /// beside its real path.
    path: []const u8,

    pub fn open(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Executable {
        const file = try std.Io.Dir.cwd().openFile(io, path, .{});
        errdefer file.close(io);
        return .{
            .file = file,
            .sha256 = try hashFile(io, file),
            .path = try std.fmt.allocPrint(arena, "/proc/{d}/fd/{d}", .{ std.posix.system.getpid(), file.handle }),
        };
    }

    pub fn close(self: Executable, io: std.Io) void {
        self.file.close(io);
    }
};

pub fn hashFile(io: std.Io, file: std.Io.File) ![64]u8 {
    var hasher: std.crypto.hash.sha2.Sha256 = .init(.{});
    var buf: [64 << 10]u8 = undefined;
    while (true) {
        const n = file.readStreaming(io, &.{&buf}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |e| return e,
        };
        hasher.update(buf[0..n]);
    }
    return std.fmt.bytesToHex(hasher.finalResult(), .lower);
}

pub const Process = struct {
    io: std.Io,
    child: std.process.Child,
    reply_timeout: std.Io.Duration = .fromSeconds(30),
    /// When the reply to the latest request is due. Only sending moves it, so
    /// a browser that keeps emitting events cannot extend the wait.
    deadline: std.Io.Clock.Timestamp,

    /// `stderr` receives everything the browser prints.
    pub fn start(arena: std.mem.Allocator, io: std.Io, exe: []const u8, flags: []const []const u8, stderr: std.Io.File) !*Process {
        return startUnder(arena, io, &.{}, exe, flags, stderr);
    }

    /// `prefix` is a command that runs the command after it in its own place.
    pub fn startUnder(arena: std.mem.Allocator, io: std.Io, prefix: []const []const u8, exe: []const u8, flags: []const []const u8, stderr: std.Io.File) !*Process {
        const argv = try std.mem.concat(arena, []const u8, &.{ prefix, &.{ "/bin/sh", "-c", paired.chrome.pipe_script, exe }, flags });
        const self = try arena.create(Process);
        self.* = .{ .io = io, .deadline = .now(io, .awake), .child = try std.process.spawn(io, .{
            .argv = argv,
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .{ .file = stderr },
        }) };
        return self;
    }

    /// Ends the request stream and waits briefly for the browser to finish.
    /// The kill covers a browser that does not exit by itself.
    pub fn stop(self: *Process) void {
        if (self.child.stdin) |f| f.close(self.io);
        self.child.stdin = null;
        const deadline = self.after(.fromSeconds(5));
        var buf: [4096]u8 = undefined;
        while (true) {
            const n = self.read(&buf, deadline) catch break;
            if (n == 0) break;
        }
        self.kill();
    }

    pub fn kill(self: *Process) void {
        self.child.kill(self.io);
    }

    pub fn link(self: *Process) paired.session.Link {
        return .{ .ctx = self, .sendFn = send, .recvFn = recv };
    }

    fn send(ctx: *anyopaque, bytes: []const u8) anyerror!void {
        const self: *Process = @ptrCast(@alignCast(ctx));
        const stdin = self.child.stdin orelse return error.PeerClosed;
        self.deadline = self.after(self.reply_timeout);
        try stdin.writeStreamingAll(self.io, bytes);
    }

    fn recv(ctx: *anyopaque, buf: []u8) anyerror!usize {
        const self: *Process = @ptrCast(@alignCast(ctx));
        return self.read(buf, self.deadline);
    }

    fn after(self: *Process, duration: std.Io.Duration) std.Io.Clock.Timestamp {
        return .fromNow(self.io, .{ .raw = duration, .clock = .awake });
    }

    fn read(self: *Process, buf: []u8, deadline: std.Io.Clock.Timestamp) !usize {
        // Waiting data would otherwise be returned even after the deadline.
        if (deadline.raw.untilNow(self.io, deadline.clock).toNanoseconds() >= 0) return error.Timeout;
        const result = try self.io.operateTimeout(
            .{ .file_read_streaming = .{ .file = self.child.stdout.?, .data = &.{buf} } },
            .{ .deadline = deadline },
        );
        return result.file_read_streaming catch |err| switch (err) {
            error.EndOfStream => 0,
            else => |e| e,
        };
    }
};

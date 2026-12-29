//! A release on a server of this machine, for the tests.

const std = @import("std");
const builtin = @import("builtin");
const site = @import("site");
const paths = @import("paths");

const io = std.testing.io;

pub const version = "9.8.7";
pub const target = @tagName(builtin.cpu.arch) ++ "-" ++ @tagName(builtin.os.tag);
pub const archive_name = "reticle-" ++ version ++ "-" ++ target ++ ".tar.gz";
pub const file_name = if (builtin.os.tag == .windows) "reticle.exe" else "reticle";

/// What is wrong with it.
pub const Defect = enum { none, wrong_sum, no_program, empty };

/// It must not move, as its server has pointers into it.
pub const Release = struct {
    arena: std.heap.ArenaAllocator,
    server: site.Server,
    routes: [2]site.Route,
    url: []const u8,
    sums: []const u8,

    pub fn start(self: *Release, defect: Defect) !void {
        self.arena = .init(std.testing.allocator);
        errdefer self.arena.deinit();
        const arena = self.arena.allocator();
        const archive = try archiveOf(arena, if (defect == .no_program) "other" else file_name);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(archive, &digest, .{});
        if (defect == .wrong_sum) digest[31] ^= 1;
        const other: [64]u8 = @splat('0');
        self.sums = try std.fmt.allocPrint(arena, "{s}  reticle-{s}-riscv64-linux.tar.gz\n{x}  {s}\n{s}  install.sh\n", .{ other, version, digest, archive_name, other });
        self.routes = .{
            .{ "/SHA256SUMS", .{ .body = self.sums } },
            .{ "/" ++ archive_name, .{ .headers = "Content-Type: application/gzip\r\n", .body = archive } },
        };
        try self.server.start(std.testing.allocator, io, if (defect == .empty) &.{} else &self.routes);
        errdefer self.server.stop();
        self.url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{self.server.port});
    }

    pub fn stop(self: *Release) void {
        self.server.stop();
        self.arena.deinit();
    }
};

fn archiveOf(arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    const program = try std.Io.Dir.cwd().readFileAlloc(io, paths.program, arena, .unlimited);
    var tar: std.Io.Writer.Allocating = .init(arena);
    var files: std.tar.Writer = .{ .underlying_writer = &tar.writer };
    try files.writeFileBytes("LICENSE", "Do what you like.", .{ .mode = 0o644 });
    try files.writeFileBytes(name, program, .{ .mode = 0o755 });
    try files.finishPedantically();
    var out: std.Io.Writer.Allocating = .init(arena);
    const buffer = try arena.alloc(u8, std.compress.flate.max_window_len);
    var gzip: std.compress.flate.Compress.Raw = try .init(&out.writer, buffer, .gzip);
    try gzip.writer.writeAll(tar.written());
    try gzip.finish();
    return out.written();
}

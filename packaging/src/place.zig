//! An empty folder to install into, and what a program did there.

const std = @import("std");
const release = @import("release.zig");

const io = std.testing.io;
const testing = std.testing;

pub const Place = struct {
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    path: []const u8,
    environment: std.process.Environ.Map,

    pub fn init(self: *Place) !void {
        self.arena = .init(testing.allocator);
        errdefer self.arena.deinit();
        self.tmp = testing.tmpDir(.{ .iterate = true });
        errdefer self.tmp.cleanup();
        self.path = try self.tmp.dir.realPathFileAlloc(io, ".", self.arena.allocator());
        self.environment = try testing.environ.createMap(self.arena.allocator());
    }

    pub fn deinit(self: *Place) void {
        self.tmp.cleanup();
        self.arena.deinit();
    }

    pub fn join(self: *Place, name: []const u8) ![]const u8 {
        return std.fs.path.join(self.arena.allocator(), &.{ self.path, name });
    }

    pub fn run(self: *Place, argv: []const []const u8) !std.process.RunResult {
        return std.process.run(self.arena.allocator(), io, .{ .argv = argv, .environ_map = &self.environment });
    }

    /// Runs an installer that must end with `code`, and returns everything it said, without line ends, as
    /// PowerShell breaks its errors where it likes.
    pub fn expect(self: *Place, argv: []const []const u8, code: u8, says: []const u8) !void {
        const result = try self.run(argv);
        errdefer std.debug.print("{s}\n{s}\n", .{ result.stdout, result.stderr });
        try testing.expectEqual(std.process.Child.Term{ .exited = code }, result.term);
        const text = try std.mem.concat(self.arena.allocator(), u8, &.{ result.stdout, result.stderr });
        var len: usize = 0;
        for (text) |byte| if (!std.ascii.isWhitespace(byte)) {
            text[len] = byte;
            len += 1;
        };
        const wanted = try std.mem.replaceOwned(u8, self.arena.allocator(), says, " ", "");
        if (std.mem.find(u8, text[0..len], wanted) == null) return error.SaidSomethingElse;
    }

    /// The folder `name` has these files and nothing else, not even hidden ones.
    pub fn expectFiles(self: *Place, name: []const u8, wanted: []const []const u8) !void {
        var dir = try self.tmp.dir.openDir(io, name, .{ .iterate = true });
        defer dir.close(io);
        var count: usize = 0;
        var entries = dir.iterate();
        while (try entries.next(io)) |entry| : (count += 1) {
            for (wanted) |file| {
                if (std.mem.eql(u8, file, entry.name)) break;
            } else {
                std.debug.print("left over: {s}\n", .{entry.name});
                return error.UnexpectedFile;
            }
        }
        try testing.expectEqual(wanted.len, count);
    }

    /// The program in the folder `name` is the one of the release.
    pub fn expectInstalled(self: *Place, name: []const u8) !void {
        try self.expectFiles(name, &.{release.file_name});
        const program = try std.fs.path.join(self.arena.allocator(), &.{ self.path, name, release.file_name });
        const result = try self.run(&.{ program, "version" });
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
        try testing.expectEqualStrings("[version]", result.stdout);
    }

    /// The folder `name` still has the program that `putOld` put there.
    pub fn expectOld(self: *Place, name: []const u8) !void {
        try self.expectFiles(name, &.{release.file_name});
        const path = try std.fs.path.join(self.arena.allocator(), &.{ name, release.file_name });
        try testing.expectEqualStrings("old", try self.tmp.dir.readFileAlloc(io, path, self.arena.allocator(), .unlimited));
    }

    pub fn putOld(self: *Place, name: []const u8) !void {
        try self.tmp.dir.createDirPath(io, name);
        try self.tmp.dir.writeFile(io, .{ .sub_path = try std.fs.path.join(self.arena.allocator(), &.{ name, release.file_name }), .data = "old" });
    }
};

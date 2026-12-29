//! The fonts installed on this machine, for programs that run on a desktop.

const std = @import("std");
const builtin = @import("builtin");
const ttf = @import("ttf.zig");
const describe = @import("describe.zig");
const library = @import("library.zig");

const max_files = 4096;
const max_depth = 6;
const max_table = 256 * 1024;

const folders: []const []const u8 = switch (builtin.os.tag) {
    .windows => &.{"C:\\Windows\\Fonts"},
    .macos => &.{ "/System/Library/Fonts", "/Library/Fonts" },
    .linux => &.{ "/usr/share/fonts", "/usr/local/share/fonts" },
    else => &.{},
};

/// What Chrome uses for the generic families on each system.
const families: library.Families = switch (builtin.os.tag) {
    .windows => .{
        .serif = &.{"Times New Roman"},
        .standard = &.{"Times New Roman"},
        .sans_serif = &.{"Arial"},
        .monospace = &.{ "Consolas", "Courier New" },
        .cursive = &.{"Comic Sans MS"},
        .fantasy = &.{"Impact"},
        .system_ui = &.{ "Segoe UI", "Tahoma" },
        .fallback = &.{ "Segoe UI", "Segoe UI Symbol", "Microsoft YaHei", "Yu Gothic", "Malgun Gothic", "Nirmala UI" },
    },
    .macos => .{
        .serif = &.{ "Times", "Times New Roman" },
        .standard = &.{"Times"},
        .stand_ins = &.{ .{ "Arial", &.{"Helvetica"} }, .{ "Helvetica", &.{"Arial"} }, .{ "Times New Roman", &.{"Times"} }, .{ "Times", &.{"Times New Roman"} }, .{ "Courier New", &.{"Courier"} }, .{ "Courier", &.{"Courier New"} } },
        .sans_serif = &.{ "Helvetica", "Arial" },
        .monospace = &.{ "Menlo", "Courier", "Courier New" },
        .cursive = &.{ "Apple Chancery", "Comic Sans MS" },
        .fantasy = &.{ "Papyrus", "Impact" },
        .system_ui = &.{ "Helvetica Neue", "Helvetica", "Arial" },
        .fallback = &.{ "Helvetica", "Arial Unicode MS", "PingFang SC", "Apple Symbols" },
        .apple_names = true,
    },
    else => .{
        .serif = &.{ "Times New Roman", "Noto Serif", "DejaVu Serif", "Thorndale AMT", "Luxi Serif", "Nimbus Roman No9 L", "Nimbus Roman", "Times", "FreeSerif" },
        .sans_serif = &([_][]const u8{"Arial"} ++ sans),
        .monospace = &.{ "Courier New", "DejaVu Sans Mono", "Noto Mono", "Noto Sans Mono", "Inconsolata", "Andale Mono", "Cumberland AMT", "Luxi Mono", "Nimbus Mono L", "Nimbus Mono", "Nimbus Mono PS", "Courier", "FreeMono" },
        .cursive = &([_][]const u8{"Times New Roman"} ++ sans),
        .fantasy = &([_][]const u8{ "Impact", "Times New Roman" } ++ sans),
        .system_ui = &sans,
        .fallback = &sans,
        .standard = &.{"Times New Roman"},
        .stand_ins = &.{
            .{ "Arial", &.{ "Arimo", "Liberation Sans", "Helvetica" } },
            .{ "Arimo", &.{ "Arial", "Liberation Sans" } },
            .{ "Liberation Sans", &.{ "Arial", "Arimo" } },
            .{ "Helvetica", &.{ "Arial", "Arimo", "Liberation Sans" } },
            .{ "Times New Roman", &.{ "Tinos", "Liberation Serif", "Times" } },
            .{ "Tinos", &.{ "Times New Roman", "Liberation Serif" } },
            .{ "Liberation Serif", &.{ "Times New Roman", "Tinos" } },
            .{ "Times", &.{ "Times New Roman", "Tinos", "Liberation Serif" } },
            .{ "Courier New", &.{ "Cousine", "Liberation Mono", "Courier" } },
            .{ "Cousine", &.{ "Courier New", "Liberation Mono" } },
            .{ "Liberation Mono", &.{ "Courier New", "Cousine" } },
            .{ "Courier", &.{ "Courier New", "Cousine", "Liberation Mono" } },
            .{ "Calibri", &.{"Carlito"} },
            .{ "Carlito", &.{"Calibri"} },
            .{ "Cambria", &.{"Caladea"} },
            .{ "Caladea", &.{"Cambria"} },
            .{ "Math", &.{"Latin Modern Math"} },
            .{ "Sans", &sans },
        },
        .whole_pixels = true,
    },
};

/// The order in which fontconfig prefers them.
const sans = [_][]const u8{ "Noto Sans", "DejaVu Sans", "Verdana", "Arial", "Albany AMT", "Luxi Sans", "Nimbus Sans L", "Nimbus Sans", "Helvetica", "Lucida Sans Unicode", "Tahoma", "FreeSans" };

/// Every installed font. Their files are only read when text needs them.
pub const InstalledFonts = struct {
    io: std.Io,
    library: library.Library,

    pub fn create(allocator: std.mem.Allocator, io: std.Io) error{OutOfMemory}!*InstalledFonts {
        const self = try allocator.create(InstalledFonts);
        self.* = .{ .io = io, .library = .init(allocator, .{
            .families = families,
            .loader = .{ .ctx = self, .load = load },
        }) };
        errdefer self.destroy();
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        var paths: std.ArrayList([]const u8) = .empty;
        for (folders) |folder| try self.collect(arena.allocator(), folder, 0, &paths);
        // The order of a folder's entries is not fixed.
        std.mem.sort([]const u8, paths.items, {}, lessThan);
        for (paths.items) |path| try self.add(arena.allocator(), path);
        return self;
    }

    pub fn destroy(self: *InstalledFonts) void {
        const allocator = self.library.allocator;
        self.library.deinit();
        allocator.destroy(self);
    }

    fn lessThan(_: void, a: []const u8, b: []const u8) bool {
        return std.mem.lessThan(u8, a, b);
    }

    /// Folders and files that cannot be read are left out.
    fn collect(self: *InstalledFonts, arena: std.mem.Allocator, folder: []const u8, depth: u32, paths: *std.ArrayList([]const u8)) error{OutOfMemory}!void {
        const dir = std.Io.Dir.cwd().openDir(self.io, folder, .{ .iterate = true }) catch return;
        defer dir.close(self.io);
        var entries = dir.iterate();
        while (entries.next(self.io) catch null) |entry| {
            if (paths.items.len >= max_files) return;
            const path = try std.fs.path.join(arena, &.{ folder, entry.name });
            switch (entry.kind) {
                .directory => if (depth < max_depth) try self.collect(arena, path, depth + 1, paths),
                .file, .sym_link => {
                    const extension = std.fs.path.extension(entry.name);
                    if (std.ascii.eqlIgnoreCase(extension, ".ttf") or std.ascii.eqlIgnoreCase(extension, ".ttc")) try paths.append(arena, path);
                },
                else => {},
            }
        }
    }

    fn add(self: *InstalledFonts, arena: std.mem.Allocator, path: []const u8) error{OutOfMemory}!void {
        const file = std.Io.Dir.cwd().openFile(self.io, path, .{}) catch return;
        defer file.close(self.io);
        var header: [12 + 4 * ttf.max_members]u8 = undefined;
        const start = header[0 .. file.readPositionalAll(self.io, &header, 0) catch return];
        const collection = std.mem.startsWith(u8, start, "ttcf");
        for (0..ttf.memberCount(start)) |i| {
            const offset = if (collection) ttf.readU32(start, 12 + i * 4) catch return else 0;
            const tables = self.descriptionTables(arena, file, offset) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                error.Unreadable => continue,
            };
            try self.library.addPath(path, @intCast(i), describe.describe(tables));
        }
    }

    fn descriptionTables(self: *InstalledFonts, arena: std.mem.Allocator, file: std.Io.File, offset: u64) error{ OutOfMemory, Unreadable }!describe.Tables {
        var directory: [12 + 16 * @as(usize, ttf.max_tables)]u8 = undefined;
        const read = directory[0 .. file.readPositionalAll(self.io, &directory, offset) catch return error.Unreadable];
        const version = ttf.readU32(read, 0) catch return error.Unreadable;
        // Only TrueType outlines can be drawn.
        if (version != 0x00010000 and version != 0x74727565) return error.Unreadable;
        var tables: describe.Tables = .{};
        for (0..ttf.readU16(read, 4) catch 0) |i| {
            const record = 12 + i * 16;
            if (record + 16 > read.len) break;
            const slot = if (std.mem.eql(u8, read[record..][0..4], "OS/2"))
                &tables.os2
            else if (std.mem.eql(u8, read[record..][0..4], "head"))
                &tables.head
            else if (std.mem.eql(u8, read[record..][0..4], "name"))
                &tables.name
            else
                continue;
            const length = ttf.readU32(read, record + 12) catch continue;
            if (length > max_table) continue;
            const bytes = try arena.alloc(u8, length);
            const got = file.readPositionalAll(self.io, bytes, ttf.readU32(read, record + 8) catch continue) catch continue;
            slot.* = bytes[0..got];
        }
        return tables;
    }

    fn load(ctx: *anyopaque, allocator: std.mem.Allocator, path: []const u8) error{ OutOfMemory, Unreadable }![]u8 {
        const self: *InstalledFonts = @ptrCast(@alignCast(ctx));
        return std.Io.Dir.cwd().readFileAlloc(self.io, path, allocator, .limited(ttf.max_font_bytes)) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.Unreadable,
        };
    }
};

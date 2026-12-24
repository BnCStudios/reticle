//! Reads one zig-browser-test262/2 report: a header line, then one sorted
//! line per file and variant. The lines are read one at a time, so memory
//! stays near the size of the file.

const std = @import("std");
const board = @import("board.zig");
const input = @import("input.zig");
const paired = @import("paired.zig");
const wpt = @import("wpt.zig");

const Context = input.Context;
const Error = input.Error;
const Shown = input.Shown;

pub const format_name = "zig-browser-test262/2";

/// A full sweep is about 26 MB.
pub const max_bytes = 64 << 20;

const chrome_version = paired.chrome_product["HeadlessChrome/".len..];

const Variant = enum { default, module, raw, strict };

const Verdict = struct {
    outcome: board.Outcome,
    /// Empty only for a pass.
    reason: []const u8,
};

pub const Line = struct {
    path: []const u8,
    variant: Variant,
    zig: Verdict,
    chrome: Verdict,

    fn sameResults(a: Line, b: Line) bool {
        inline for (.{ "zig", "chrome" }) |target| {
            const x = @field(a, target);
            const y = @field(b, target);
            if (x.outcome != y.outcome or !std.mem.eql(u8, x.reason, y.reason)) return false;
        }
        return true;
    }
};

pub const Header = struct {
    format: []const u8,
    test262_commit: []const u8,
    slice: board.Test262Slice,
    filter: []const u8,
    engine_commit: []const u8,
    engine_modified: bool,
    zig_tree: []const u8,
    engine_build_mode: []const u8,
    chrome: []const u8,
    chrome_sha256: []const u8,
    deadline_ms: u64,
    results: u64,
    results_sha256: []const u8,
    synthetic: bool = false,
    elapsed_ms: std.json.Value = .null,
    jobs: std.json.Value = .null,
};

pub const Report = struct {
    source: board.Test262Source,
    lines: []const u8,
};

/// What a whole slice contains at the pinned commit. Nothing else in a report
/// shows that a slice was cut short or that it is not the slice it is called.
pub fn sliceSize(slice: board.Test262Slice) struct { files: usize, results: usize } {
    return switch (slice) {
        .bigint => .{ .files = 1507, .results = 2993 },
        .all => .{ .files = 47729, .results = 92194 },
    };
}

pub fn read(ctx: *Context, bytes: []const u8) Error!Report {
    if (bytes.len > max_bytes) return ctx.refuse("larger than {d} bytes", .{max_bytes});
    const header_end = std.mem.indexOfScalar(u8, bytes, '\n') orelse return ctx.refuse("has no header line", .{});
    const object = try ctx.parse(bytes[0..header_end], 1 << 16);
    if (!object.contains("test262_commit")) return ctx.refuse("the first line is not the header of a Test262 report", .{});
    // Before formats had a name, the lines also held a second engine.
    const format = object.get("format") orelse return ctx.refuse("is in an older format, which has no name; only {s} is read, so measure again with this source", .{format_name});
    try ctx.requireFormat(format, format_name);
    const header = try ctx.typed(Header, .{ .object = object }, "header", .ignore_unknown);
    try ctx.requireMeasured(header.synthetic);
    try checkHeader(ctx, header);

    const lines = bytes[header_end + 1 ..];
    const hash = try input.sha256(ctx.arena, lines);
    if (!std.mem.eql(u8, header.results_sha256, hash)) {
        return ctx.refuse("results_sha256 is \"{f}\" but the lines give {s}", .{ Shown{ .text = header.results_sha256 }, hash });
    }

    var scratch: std.heap.ArenaAllocator = .init(ctx.arena);
    defer scratch.deinit();
    var targets: board.Test262Targets = .initFill(.{});
    var previous: struct {
        buffer: [input.max_name]u8 = undefined,
        path: []const u8 = "",
        variant: Variant = .default,
        passed: std.enums.EnumArray(board.Target, bool) = .initFill(false),
    } = .{};
    var files: usize = 0;
    var results: usize = 0;
    var reader: Lines = .{ .rest = lines };
    while (try reader.next(ctx, &scratch)) |line| {
        results += 1;
        try ctx.requireName("path", line.path);
        if (!inSlice(header.slice, line.path) or !std.mem.startsWith(u8, line.path, header.filter)) {
            return ctx.refuse("{s} does not belong to the slice the header names", .{line.path});
        }
        const same_file = std.mem.eql(u8, line.path, previous.path);
        if (same_file) {
            if (line.variant == previous.variant) return ctx.refuse("duplicate line for {s} ({t})", .{ line.path, line.variant });
            if (previous.variant != .default or line.variant != .strict) {
                return ctx.refuse("{s} cannot have the variants {t} and {t}", .{ line.path, previous.variant, line.variant });
            }
        } else {
            if (!std.mem.lessThan(u8, previous.path, line.path)) return ctx.refuse("{s} is out of order", .{line.path});
            finishFile(&targets, previous.passed);
            files += 1;
            previous.passed = .initFill(true);
            previous.path = previous.buffer[0..line.path.len];
            @memcpy(previous.buffer[0..line.path.len], line.path);
        }
        previous.variant = line.variant;
        inline for (comptime std.enums.values(board.Target)) |target| {
            const verdict: Verdict = @field(line, @tagName(target));
            if ((verdict.outcome == .pass) != (verdict.reason.len == 0)) {
                return ctx.refuse("{s} ({t}) on {t}: a reason must be given exactly when it is not a pass", .{ line.path, line.variant, target });
            }
            targets.getPtr(target).results.getPtr(verdict.outcome).* += 1;
            // One variant that does not pass makes the whole file not pass.
            if (verdict.outcome != .pass) previous.passed.set(target, false);
        }
    }
    finishFile(&targets, previous.passed);
    if (results == 0) return ctx.refuse("has no results", .{});
    if (header.results != results) return ctx.refuse("the header says {d} results, but there are {d}", .{ header.results, results });
    const whole = sliceSize(header.slice);
    if (header.filter.len == 0 and (files != whole.files or results != whole.results)) {
        return ctx.refuse("the slice \"{t}\" is {d} files and {d} results, but this has {d} and {d}", .{ header.slice, whole.files, whole.results, files, results });
    }

    var unread: std.ArrayList([]const u8) = .empty;
    try ctx.addUnread(&unread, "", .{ .object = object }, Header);
    return .{
        .lines = lines,
        .source = .{
            .file_sha256 = try input.sha256(ctx.arena, bytes),
            .results_sha256 = hash,
            .test262_commit = header.test262_commit,
            .slice = header.slice,
            .filter = header.filter,
            .files = files,
            .results = results,
            .engine_commit = header.engine_commit,
            .engine_modified = header.engine_modified,
            .zig_tree = header.zig_tree,
            .engine_build_mode = header.engine_build_mode,
            .chrome_product = paired.chrome_product,
            .chrome_sha256 = header.chrome_sha256,
            .deadline_ms = header.deadline_ms,
            .targets = targets,
            .unread_members = input.sorted(unread.items),
        },
    };
}

fn checkHeader(ctx: *Context, header: Header) Error!void {
    if (!std.mem.eql(u8, header.test262_commit, wpt.test262_pin)) {
        return ctx.refuse("Test262 is at \"{f}\", not the pinned {s}", .{ Shown{ .text = header.test262_commit }, wpt.test262_pin });
    }
    if (!std.mem.eql(u8, header.chrome, chrome_version)) {
        return ctx.refuse("Chrome is \"{f}\", not the pinned {s}", .{ Shown{ .text = header.chrome }, chrome_version });
    }
    if (!std.mem.eql(u8, header.chrome_sha256, paired.chrome_sha256)) {
        return ctx.refuse("the Chrome executable hash is \"{f}\", not the pinned one", .{Shown{ .text = header.chrome_sha256 }});
    }
    inline for (.{ "engine_commit", "zig_tree" }) |name| {
        if (!input.isLowerHex(@field(header, name), 40)) {
            return ctx.refuse(name ++ " is not a Git object: \"{f}\"", .{Shown{ .text = @field(header, name) }});
        }
    }
    try ctx.requireName("build mode", header.engine_build_mode);
    if (header.filter.len > 0) try ctx.requireName("filter", header.filter);
}

fn finishFile(targets: *board.Test262Targets, passed: std.enums.EnumArray(board.Target, bool)) void {
    for (std.enums.values(board.Target)) |target| targets.getPtr(target).files_passed += @intFromBool(passed.get(target));
}

fn inSlice(slice: board.Test262Slice, path: []const u8) bool {
    if (!std.mem.endsWith(u8, path, ".js")) return false;
    return switch (slice) {
        // Chosen by path or by the BigInt feature, which the report does not hold.
        .bigint => std.mem.startsWith(u8, path, "test/"),
        .all => std.mem.startsWith(u8, path, "test/language/") or std.mem.startsWith(u8, path, "test/built-ins/"),
    };
}

const Lines = struct {
    rest: []const u8,
    number: usize = 1,

    /// The result is valid until the next call.
    fn next(self: *Lines, ctx: *Context, scratch: *std.heap.ArenaAllocator) Error!?Line {
        if (self.rest.len == 0) return null;
        self.number += 1;
        const end = std.mem.indexOfScalar(u8, self.rest, '\n') orelse return ctx.refuse("line {d} is cut off", .{self.number});
        defer self.rest = self.rest[end + 1 ..];
        _ = scratch.reset(.retain_capacity);
        return std.json.parseFromSliceLeaky(Line, scratch.allocator(), self.rest[0..end], .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return ctx.refuse("line {d} does not have the expected form: {t}", .{ self.number, err }),
        };
    }
};

/// Whether `b` is another run of what `a` ran. Refuses two such runs that
/// disagree, naming the lines. Runs of other sources or slices stand side by
/// side and are never merged.
pub fn repeats(ctx: *Context, a: Report, b: Report) Error!bool {
    const x = a.source;
    const y = b.source;
    if (std.mem.eql(u8, x.file_sha256, y.file_sha256)) return ctx.refuse("the same report was given twice", .{});
    // Trees do not identify modified sources.
    if (x.engine_modified or y.engine_modified) return false;
    if (x.slice != y.slice or x.deadline_ms != y.deadline_ms) return false;
    inline for (.{ "filter", "zig_tree", "engine_build_mode" }) |name| {
        if (!std.mem.eql(u8, @field(x, name), @field(y, name))) return false;
    }
    if (std.mem.eql(u8, x.results_sha256, y.results_sha256)) return true;

    var scratch_a: std.heap.ArenaAllocator = .init(ctx.arena);
    defer scratch_a.deinit();
    var scratch_b: std.heap.ArenaAllocator = .init(ctx.arena);
    defer scratch_b.deinit();
    var lines_a: Lines = .{ .rest = a.lines };
    var lines_b: Lines = .{ .rest = b.lines };
    var names: std.Io.Writer.Allocating = .init(ctx.arena);
    var disagree: usize = 0;
    while (try lines_a.next(ctx, &scratch_a)) |p| {
        const q = try lines_b.next(ctx, &scratch_b) orelse return otherFiles(ctx);
        if (!std.mem.eql(u8, p.path, q.path) or p.variant != q.variant) return otherFiles(ctx);
        if (p.sameResults(q)) continue;
        disagree += 1;
        if (disagree > 20) continue;
        names.writer.print("{s}{s} ({t})", .{ if (disagree > 1) ", " else "", q.path, q.variant }) catch return error.OutOfMemory;
    }
    if (try lines_b.next(ctx, &scratch_b) != null) return otherFiles(ctx);
    // The hashes cover bytes, so the same results written differently get here.
    if (disagree == 0) return true;
    if (disagree > 20) names.writer.print(" and {d} more", .{disagree - 20}) catch return error.OutOfMemory;
    return ctx.refuse("disagrees with an earlier run of the same slice and engine source on: {s}", .{names.written()});
}

fn otherFiles(ctx: *Context) Error {
    return ctx.refuse("covers other files than an earlier run of the same slice", .{});
}

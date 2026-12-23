//! CLI for `zig build verify-refs`: recomputes the Git blob ID of every `related_upstream`
//! reference from local WPT and Test262 checkouts, and fails on any missing file, mismatch, or
//! checkout that is not known to be at the pinned revision.

const std = @import("std");
const wpt = @import("wpt_v2");

const max_file_bytes = 64 * 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var arg_it = try init.minimal.args.iterateAllocator(allocator);
    defer arg_it.deinit();
    _ = arg_it.next(); // skip argv[0]
    const wpt_source = arg_it.next() orelse return error.MissingWptSource;
    const test262_source = arg_it.next() orelse return error.MissingTest262Source;

    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &out_buf);
    const out = &stdout.interface;

    var bad: u32 = 0;
    for (wpt.refs.UpstreamRepo.all) |repo| {
        const source = switch (repo) {
            .wpt => wpt_source,
            .test262 => test262_source,
        };
        var dir = try std.Io.Dir.cwd().openDir(io, source, .{});
        defer dir.close(io);

        if (!try checkRevision(allocator, io, dir, repo, out)) bad += 1;

        var verified: u32 = 0;
        for (wpt.all_suite_slices) |slice| {
            for (slice) |tc| {
                const ref = tc.related_upstream orelse continue;
                if (ref.repo != repo) continue;
                if (!ref.isWellFormed()) {
                    bad += 1;
                    try out.print("MALFORMED {s}: {s} {s}\n", .{ tc.id, ref.path, ref.blob });
                    continue;
                }
                const contents = dir.readFileAlloc(io, ref.path, allocator, .limited(max_file_bytes)) catch |err| {
                    bad += 1;
                    try out.print("UNREADABLE {s}: {s}/{s} ({s})\n", .{ tc.id, repo.key(), ref.path, @errorName(err) });
                    continue;
                };
                defer allocator.free(contents);
                const actual = wpt.refs.gitBlobId(contents);
                if (!std.mem.eql(u8, &actual, ref.blob)) {
                    bad += 1;
                    try out.print("MISMATCH {s}: {s}/{s} recorded {s}, computed {s}\n", .{ tc.id, repo.key(), ref.path, ref.blob, &actual });
                    continue;
                }
                verified += 1;
            }
        }
        try out.print("{s}: {d} references match blobs recorded at {s}\n", .{ repo.label(), verified, repo.pin() });
    }
    try out.flush();

    if (bad > 0) return error.InvalidUpstreamReference;
}

/// Fails unless the checkout is known to be at the pinned revision.
pub fn checkRevision(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    repo: wpt.refs.UpstreamRepo,
    out: *std.Io.Writer,
) !bool {
    const revision = readRevision(allocator, io, dir) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            try out.print("UNKNOWN_REVISION {s}: cannot read the checkout's commit ({s})\n", .{ repo.label(), @errorName(err) });
            return false;
        },
    };
    if (std.mem.eql(u8, &revision, repo.pin())) return true;
    try out.print("WRONG_REVISION {s}: checkout is at {s}, pin is {s}\n", .{ repo.label(), &revision, repo.pin() });
    return false;
}

/// Commit that `.git/HEAD` names, directly or through one branch (loose ref, then packed-refs).
/// Linked worktrees and exported trees have no `.git/HEAD` here and are refused.
pub fn readRevision(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) ![40]u8 {
    const head_raw = try dir.readFileAlloc(io, ".git/HEAD", allocator, .limited(4096));
    defer allocator.free(head_raw);
    const head = std.mem.trim(u8, head_raw, " \r\n");

    const prefix = "ref: ";
    if (!std.mem.startsWith(u8, head, prefix)) return parseCommitId(head);

    const name = head[prefix.len..];
    if (!std.mem.startsWith(u8, name, "refs/") or std.mem.indexOf(u8, name, "..") != null) return error.InvalidHeadRef;
    const loose_path = try std.fmt.allocPrint(allocator, ".git/{s}", .{name});
    defer allocator.free(loose_path);
    if (dir.readFileAlloc(io, loose_path, allocator, .limited(4096))) |loose| {
        defer allocator.free(loose);
        return parseCommitId(std.mem.trim(u8, loose, " \r\n"));
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }

    const packed_refs = try dir.readFileAlloc(io, ".git/packed-refs", allocator, .limited(max_file_bytes));
    defer allocator.free(packed_refs);
    var lines = std.mem.splitScalar(u8, packed_refs, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, "\r");
        const space = std.mem.indexOfScalar(u8, line, ' ') orelse continue;
        if (std.mem.eql(u8, line[space + 1 ..], name)) return parseCommitId(line[0..space]);
    }
    return error.UnresolvedHeadRef;
}

fn parseCommitId(text: []const u8) error{InvalidCommitId}![40]u8 {
    if (text.len != 40) return error.InvalidCommitId;
    for (text) |c| switch (c) {
        '0'...'9', 'a'...'f' => {},
        else => return error.InvalidCommitId,
    };
    return text[0..40].*;
}

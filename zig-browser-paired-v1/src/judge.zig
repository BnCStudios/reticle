//! Evidence from each browser and the rules that turn a pair into a status.

const std = @import("std");
const png = @import("png.zig");

/// The last four are only observed on interaction pages, after the input.
pub const Slice = enum { dom, style, box, pixels, events, focus, form, url };

pub const static_slices = [_]Slice{ .dom, .style, .box, .pixels };

pub const Status = enum {
    equal,
    different,
    /// Equal, but at least one side shows the same when it is sent no input, so
    /// the row says nothing about input.
    input_independent,
    unsupported,
    @"error",

    /// Only slices where both browsers produced complete evidence about what
    /// the page is there to show are paired.
    pub fn isPaired(self: Status) bool {
        return self == .equal or self == .different;
    }
};

/// Chromium lays out in 1/64 px units, so only differences
/// strictly below one unit are ignored.
pub const box_tolerance_px: f64 = 1.0 / 64.0;

pub const StyleRow = struct {
    id: []const u8,
    property: []const u8,
    /// Empty when the browser does not report the property.
    value: []const u8,
};

pub const quad_names = [4][]const u8{ "margin", "border", "padding", "content" };

pub const BoxRow = struct {
    id: []const u8,
    /// Four corner points per quad, in `quad_names` order.
    quads: [4][8]f64,
};

pub const Evidence = union(enum) {
    dom: []const u8,
    style: []const StyleRow,
    box: []const BoxRow,
    pixels: png.Image,
    /// One line per event, in the order the page saw them.
    events: []const u8,
    focus: []const u8,
    /// One line per form control.
    form: []const u8,
    url: []const u8,
    unsupported: []const u8,
    failed: []const u8,

    /// Hash of what the browser actually returned; null when it returned nothing.
    pub fn sha256(self: Evidence) ?[64]u8 {
        var buf: [256]u8 = undefined;
        var hashing: std.Io.Writer.Hashing(std.crypto.hash.sha2.Sha256) = .init(&buf);
        const w = &hashing.writer;
        self.writeCanonical(w) catch return null;
        w.flush() catch return null;
        return std.fmt.bytesToHex(hashing.hasher.finalResult(), .lower);
    }

    fn writeCanonical(self: Evidence, w: *std.Io.Writer) !void {
        switch (self) {
            .dom, .events, .focus, .form, .url => |text| try w.writeAll(text),
            .style => |rows| for (rows) |row| {
                try w.print("{s}\t{s}\t{s}\n", .{ row.id, row.property, row.value });
            },
            .box => |rows| for (rows) |row| {
                try w.print("{s}", .{row.id});
                for (row.quads) |quad| for (quad) |v| try w.print("\t{d}", .{v});
                try w.writeByte('\n');
            },
            .pixels => |image| {
                try w.print("{d}x{d}\n", .{ image.width, image.height });
                try w.writeAll(image.rgba);
            },
            .unsupported, .failed => return error.NoEvidence,
        }
    }
};

pub const Verdict = struct {
    status: Status,
    detail: []const u8 = "",
};

/// Names of the two sides, used in details.
pub const Names = [2][]const u8;

pub fn judge(arena: std.mem.Allocator, chrome: Evidence, zig: Evidence) !Verdict {
    return judgeNamed(arena, .{ "chrome", "zig" }, chrome, zig);
}

pub fn judgeNamed(arena: std.mem.Allocator, names: Names, a: Evidence, b: Evidence) !Verdict {
    if (a == .failed or b == .failed) return oneSided(arena, .@"error", names, a, b);
    if (a == .unsupported or b == .unsupported) return oneSided(arena, .unsupported, names, a, b);
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) {
        return .{ .status = .@"error", .detail = "the two sides returned different kinds of evidence" };
    }
    return switch (a) {
        .dom => |text| judgeLines(arena, names, "node", text, b.dom),
        .form => |text| judgeLines(arena, names, "control", text, b.form),
        .events => |text| judgeEvents(arena, names, text, b.events),
        .focus => |text| judgeText(arena, names, text, b.focus),
        .url => |text| judgeText(arena, names, text, b.url),
        .style => |rows| judgeStyle(arena, names, rows, b.style),
        .box => |rows| judgeBox(arena, names, rows, b.box),
        .pixels => |image| judgePixels(arena, names, image, b.pixels),
        .unsupported, .failed => unreachable,
    };
}

/// Takes an interaction row out of the equal ones unless the input changed what
/// both sides show. `idle` is the same slice of the same page without input. A
/// difference stays a difference.
pub fn requireInput(arena: std.mem.Allocator, names: Names, verdict: Verdict, seen: [2]Evidence, idle: [2]Evidence) !Verdict {
    if (verdict.status != .equal) return verdict;
    if (idle[0] == .failed or idle[1] == .failed or idle[0] == .unsupported or idle[1] == .unsupported) {
        const why = try oneSided(arena, .@"error", names, idle[0], idle[1]);
        return .{ .status = .@"error", .detail = try std.fmt.allocPrint(arena, "without input: {s}", .{why.detail}) };
    }
    var unchanged: [2]bool = undefined;
    for (&unchanged, seen, idle) |*same, with, without| same.* = std.mem.eql(u8, &with.sha256().?, &without.sha256().?);
    if (!unchanged[0] and !unchanged[1]) return verdict;
    return .{ .status = .input_independent, .detail = if (unchanged[0] and unchanged[1])
        "both sides show the same without input"
    else
        try std.fmt.allocPrint(arena, "{s} shows the same without input", .{names[@intFromBool(unchanged[1])]}) };
}

fn oneSided(arena: std.mem.Allocator, status: Status, names: Names, a: Evidence, b: Evidence) !Verdict {
    var out: std.Io.Writer.Allocating = .init(arena);
    for (names, [_]Evidence{ a, b }) |name, side| {
        const label, const reason = switch (side) {
            .failed => |r| .{ "failed", r },
            .unsupported => |r| .{ "unsupported", r },
            else => continue,
        };
        if (out.written().len > 0) try out.writer.writeAll("; ");
        try out.writer.print("{s} {s}: {s}", .{ name, label, reason });
    }
    return .{ .status = status, .detail = out.written() };
}

fn judgeText(arena: std.mem.Allocator, names: Names, a: []const u8, b: []const u8) !Verdict {
    if (std.mem.eql(u8, a, b)) return .{ .status = .equal };
    return .{ .status = .different, .detail = try std.fmt.allocPrint(arena, "{s} [{s}] {s} [{s}]", .{ names[0], a, names[1], b }) };
}

fn judgeLines(arena: std.mem.Allocator, names: Names, unit: []const u8, a: []const u8, b: []const u8) !Verdict {
    if (std.mem.eql(u8, a, b)) return .{ .status = .equal };
    var a_lines = std.mem.splitScalar(u8, a, '\n');
    var b_lines = std.mem.splitScalar(u8, b, '\n');
    var line: usize = 1;
    while (true) : (line += 1) {
        const x = a_lines.next();
        const y = b_lines.next();
        if (x != null and y != null and std.mem.eql(u8, x.?, y.?)) continue;
        return .{ .status = .different, .detail = try std.fmt.allocPrint(
            arena,
            "{s} {d}: {s} [{s}] {s} [{s}]",
            .{ unit, line, names[0], std.mem.trim(u8, x orelse "", " "), names[1], std.mem.trim(u8, y orelse "", " ") },
        ) };
    }
}

/// Lists the events that keep the two logs from being the same sequence, each
/// with its position in its own log. An event that moved appears on both sides.
fn judgeEvents(arena: std.mem.Allocator, names: Names, a: []const u8, b: []const u8) !Verdict {
    if (std.mem.eql(u8, a, b)) return .{ .status = .equal };
    const lines = [2][]const []const u8{ try splitLines(arena, a), try splitLines(arena, b) };
    const width = lines[1].len + 1;
    // common[i * width + j] is the longest common subsequence of a[i..] and b[j..].
    const common = try arena.alloc(u32, (lines[0].len + 1) * width);
    @memset(common, 0);
    var i = lines[0].len;
    while (i > 0) {
        i -= 1;
        var j = lines[1].len;
        while (j > 0) {
            j -= 1;
            common[i * width + j] = if (std.mem.eql(u8, lines[0][i], lines[1][j]))
                common[(i + 1) * width + j + 1] + 1
            else
                @max(common[(i + 1) * width + j], common[i * width + j + 1]);
        }
    }
    var only: [2]std.Io.Writer.Allocating = .{ .init(arena), .init(arena) };
    var at = [2]usize{ 0, 0 };
    while (at[0] < lines[0].len or at[1] < lines[1].len) {
        const both = at[0] < lines[0].len and at[1] < lines[1].len;
        if (both and std.mem.eql(u8, lines[0][at[0]], lines[1][at[1]])) {
            at[0] += 1;
            at[1] += 1;
            continue;
        }
        const side: usize = if (at[1] == lines[1].len) 0 else if (at[0] == lines[0].len) 1 else @intFromBool(common[(at[0] + 1) * width + at[1]] < common[at[0] * width + at[1] + 1]);
        const w = &only[side].writer;
        if (only[side].written().len > 0) try w.writeAll(", ");
        try w.print("{d} [{s}]", .{ at[side] + 1, lines[side][at[side]] });
        at[side] += 1;
    }
    var out: std.Io.Writer.Allocating = .init(arena);
    for (names, &only) |name, *text| {
        if (text.written().len == 0) continue;
        if (out.written().len > 0) try out.writer.writeAll("; ");
        try out.writer.print("only {s}: {s}", .{ name, text.written() });
    }
    return .{ .status = .different, .detail = out.written() };
}

fn splitLines(arena: std.mem.Allocator, text: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |line| try out.append(arena, line);
    return out.items;
}

fn judgeStyle(arena: std.mem.Allocator, names: Names, chrome: []const StyleRow, zig: []const StyleRow) !Verdict {
    if (chrome.len == 0 or chrome.len != zig.len) {
        return .{ .status = .@"error", .detail = "style row counts do not match" };
    }
    var different: std.Io.Writer.Allocating = .init(arena);
    var missing: std.Io.Writer.Allocating = .init(arena);
    for (chrome, zig) |c, z| {
        if (!std.mem.eql(u8, c.id, z.id) or !std.mem.eql(u8, c.property, z.property)) {
            return .{ .status = .@"error", .detail = "style rows do not line up" };
        }
        // CSSOM never yields an empty value for a longhand it implements.
        if (c.value.len == 0 or z.value.len == 0) {
            const side = if (z.value.len > 0) names[0] else if (c.value.len > 0) names[1] else "both";
            if (missing.written().len > 0) try missing.writer.writeAll("; ");
            try missing.writer.print("#{s} {s}: no value from {s}", .{ c.id, c.property, side });
        } else if (!std.mem.eql(u8, c.value, z.value)) {
            if (different.written().len > 0) try different.writer.writeAll("; ");
            try different.writer.print("#{s} {s}: {s} [{s}] {s} [{s}]", .{ c.id, c.property, names[0], c.value, names[1], z.value });
        }
    }
    // A value only one browser reports is one-sided, so the slice cannot be
    // paired even when other values prove a difference.
    if (missing.written().len > 0) {
        if (different.written().len > 0) try missing.writer.print("; {s}", .{different.written()});
        return .{ .status = .unsupported, .detail = missing.written() };
    }
    if (different.written().len > 0) return .{ .status = .different, .detail = different.written() };
    return .{ .status = .equal };
}

fn judgeBox(arena: std.mem.Allocator, names: Names, chrome: []const BoxRow, zig: []const BoxRow) !Verdict {
    if (chrome.len == 0 or chrome.len != zig.len) {
        return .{ .status = .@"error", .detail = "box row counts do not match" };
    }
    var out: std.Io.Writer.Allocating = .init(arena);
    for (chrome, zig) |c, z| {
        if (!std.mem.eql(u8, c.id, z.id)) return .{ .status = .@"error", .detail = "box rows do not line up" };
        for (quad_names, c.quads, z.quads) |name, cq, zq| {
            const same = for (cq, zq) |a, b| {
                // Written so that NaN counts as a difference.
                if (!(@abs(a - b) < box_tolerance_px)) break false;
            } else true;
            if (same) continue;
            if (out.written().len > 0) try out.writer.writeAll("; ");
            try out.writer.print("#{s} {s}: {s} ", .{ c.id, name, names[0] });
            try writeRect(&out.writer, cq);
            try out.writer.print(" {s} ", .{names[1]});
            try writeRect(&out.writer, zq);
        }
    }
    if (out.written().len == 0) return .{ .status = .equal };
    return .{ .status = .different, .detail = out.written() };
}

fn writeRect(w: *std.Io.Writer, quad: [8]f64) !void {
    try w.print("[{d} {d} {d}x{d}]", .{ quad[0], quad[1], quad[4] - quad[0], quad[5] - quad[1] });
}

fn judgePixels(arena: std.mem.Allocator, names: Names, chrome: png.Image, zig: png.Image) !Verdict {
    if (chrome.width != zig.width or chrome.height != zig.height) {
        return .{ .status = .different, .detail = try std.fmt.allocPrint(
            arena,
            "{s} {d}x{d} {s} {d}x{d}",
            .{ names[0], chrome.width, chrome.height, names[1], zig.width, zig.height },
        ) };
    }
    const total = @as(usize, chrome.width) * chrome.height;
    var count: usize = 0;
    var max_delta: u8 = 0;
    var first: usize = 0;
    for (0..total) |i| {
        const c = chrome.rgba[i * 4 ..][0..4];
        const z = zig.rgba[i * 4 ..][0..4];
        if (std.mem.eql(u8, c, z)) continue;
        if (count == 0) first = i;
        count += 1;
        for (c, z) |a, b| max_delta = @max(max_delta, @max(a, b) - @min(a, b));
    }
    if (count == 0) return .{ .status = .equal };
    return .{ .status = .different, .detail = try std.fmt.allocPrint(
        arena,
        "{d} of {d} pixels, max channel delta {d}, first at ({d},{d}): {s} {any} {s} {any}",
        .{ count, total, max_delta, first % chrome.width, first / chrome.width, names[0], chrome.rgba[first * 4 ..][0..4].*, names[1], zig.rgba[first * 4 ..][0..4].* },
    ) };
}

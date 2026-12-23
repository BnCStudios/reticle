//! Evidence from each browser and the rules that turn a pair into a status.

const std = @import("std");
const png = @import("png.zig");

pub const Slice = enum { dom, style, box, pixels };

pub const Status = enum {
    equal,
    different,
    unsupported,
    @"error",

    /// Only slices where both browsers produced complete evidence are paired.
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
            .dom => |text| try w.writeAll(text),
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

pub fn judge(arena: std.mem.Allocator, chrome: Evidence, zig: Evidence) !Verdict {
    if (chrome == .failed or zig == .failed) return oneSided(arena, .@"error", chrome, zig);
    if (chrome == .unsupported or zig == .unsupported) return oneSided(arena, .unsupported, chrome, zig);
    if (std.meta.activeTag(chrome) != std.meta.activeTag(zig)) {
        return .{ .status = .@"error", .detail = "browsers returned different kinds of evidence" };
    }
    return switch (chrome) {
        .dom => |text| judgeDom(arena, text, zig.dom),
        .style => |rows| judgeStyle(arena, rows, zig.style),
        .box => |rows| judgeBox(arena, rows, zig.box),
        .pixels => |image| judgePixels(arena, image, zig.pixels),
        .unsupported, .failed => unreachable,
    };
}

fn oneSided(arena: std.mem.Allocator, status: Status, chrome: Evidence, zig: Evidence) !Verdict {
    var out: std.Io.Writer.Allocating = .init(arena);
    for ([_][]const u8{ "chrome", "zig" }, [_]Evidence{ chrome, zig }) |name, side| {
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

fn judgeDom(arena: std.mem.Allocator, chrome: []const u8, zig: []const u8) !Verdict {
    if (std.mem.eql(u8, chrome, zig)) return .{ .status = .equal };
    var chrome_lines = std.mem.splitScalar(u8, chrome, '\n');
    var zig_lines = std.mem.splitScalar(u8, zig, '\n');
    var line: usize = 1;
    while (true) : (line += 1) {
        const c = chrome_lines.next();
        const z = zig_lines.next();
        if (c != null and z != null and std.mem.eql(u8, c.?, z.?)) continue;
        return .{ .status = .different, .detail = try std.fmt.allocPrint(
            arena,
            "node {d}: chrome [{s}] zig [{s}]",
            .{ line, std.mem.trim(u8, c orelse "", " "), std.mem.trim(u8, z orelse "", " ") },
        ) };
    }
}

fn judgeStyle(arena: std.mem.Allocator, chrome: []const StyleRow, zig: []const StyleRow) !Verdict {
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
            const side = if (z.value.len > 0) "chrome" else if (c.value.len > 0) "zig" else "both";
            if (missing.written().len > 0) try missing.writer.writeAll("; ");
            try missing.writer.print("#{s} {s}: no value from {s}", .{ c.id, c.property, side });
        } else if (!std.mem.eql(u8, c.value, z.value)) {
            if (different.written().len > 0) try different.writer.writeAll("; ");
            try different.writer.print("#{s} {s}: chrome [{s}] zig [{s}]", .{ c.id, c.property, c.value, z.value });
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

fn judgeBox(arena: std.mem.Allocator, chrome: []const BoxRow, zig: []const BoxRow) !Verdict {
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
            try out.writer.print("#{s} {s}: chrome ", .{ c.id, name });
            try writeRect(&out.writer, cq);
            try out.writer.writeAll(" zig ");
            try writeRect(&out.writer, zq);
        }
    }
    if (out.written().len == 0) return .{ .status = .equal };
    return .{ .status = .different, .detail = out.written() };
}

fn writeRect(w: *std.Io.Writer, quad: [8]f64) !void {
    try w.print("[{d} {d} {d}x{d}]", .{ quad[0], quad[1], quad[4] - quad[0], quad[5] - quad[1] });
}

fn judgePixels(arena: std.mem.Allocator, chrome: png.Image, zig: png.Image) !Verdict {
    if (chrome.width != zig.width or chrome.height != zig.height) {
        return .{ .status = .different, .detail = try std.fmt.allocPrint(
            arena,
            "chrome {d}x{d} zig {d}x{d}",
            .{ chrome.width, chrome.height, zig.width, zig.height },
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
        "{d} of {d} pixels, max channel delta {d}, first at ({d},{d}): chrome {any} zig {any}",
        .{ count, total, max_delta, first % chrome.width, first / chrome.width, chrome.rgba[first * 4 ..][0..4].*, zig.rgba[first * 4 ..][0..4].* },
    ) };
}

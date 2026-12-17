const std = @import("std");

pub const head_commit: []const u8 = "582a5e533b4e27cfad934133a500227df4d2aa7a";

pub const EvidenceClass = enum {
    offline_fixture,
    real_browser_evidence,
    standards_compliance,
};

pub const Engine = enum {
    zig,
    chromium,
};

pub const Platform = enum {
    linux_headless,
    windows_burin,
};

pub const RowStatus = enum {
    verified,
    failed,
    untested,
};

pub const Blocker = enum {
    empty_matrix,
    head_commit_mismatch,
    row_failed,
    zig_untested,
    chromium_untested,
    windows_burin_untested,
    host_mismatch,
    evidence_class_not_real_browser,
};

pub const BlockerSet = std.EnumSet(Blocker);

pub const MatrixRow = struct {
    slice: []const u8,
    surface: []const u8,
    engine: Engine,
    platform: Platform,
    evidence_class: EvidenceClass,
    status: RowStatus,
    head_commit: []const u8,
    host_id: ?[]const u8 = null,
    reason: ?[]const u8 = null,
};

pub const ClassCounts = struct {
    verified: u16 = 0,
    failed: u16 = 0,
    untested: u16 = 0,

    pub fn total(self: ClassCounts) u16 {
        return self.verified + self.failed + self.untested;
    }

    pub fn record(self: *ClassCounts, status: RowStatus) void {
        switch (status) {
            .verified => self.verified += 1,
            .failed => self.failed += 1,
            .untested => self.untested += 1,
        }
    }
};

pub const EvidenceBreakdown = struct {
    offline_fixture: ClassCounts = .{},
    real_browser_evidence: ClassCounts = .{},
    standards_compliance: ClassCounts = .{},

    pub fn bucket(self: *EvidenceBreakdown, class: EvidenceClass) *ClassCounts {
        return switch (class) {
            .offline_fixture => &self.offline_fixture,
            .real_browser_evidence => &self.real_browser_evidence,
            .standards_compliance => &self.standards_compliance,
        };
    }
};

pub const Evaluation = struct {
    head_commit: []const u8,
    total_rows: u16,
    paired_real_browser_slices: u16,
    breakdown: EvidenceBreakdown,
    chromium_parity_eligible: bool,
    blockers: BlockerSet,
};

pub const exact_head_matrix = [_]MatrixRow{
    .{
        .slice = "zig-browser-e2e-v1",
        .surface = "sluice-burin-sinebar-loopback",
        .engine = .zig,
        .platform = .linux_headless,
        .evidence_class = .real_browser_evidence,
        .status = .verified,
        .head_commit = head_commit,
        .host_id = "linux-x86_64-sandbox",
    },
    .{
        .slice = "zig-browser-e2e-v1",
        .surface = "chromium-loopback-paired",
        .engine = .chromium,
        .platform = .linux_headless,
        .evidence_class = .real_browser_evidence,
        .status = .untested,
        .head_commit = head_commit,
        .reason = "chromium_binary_unavailable_on_host",
    },
    .{
        .slice = "zig-browser-e2e-v1",
        .surface = "windows-burin-present",
        .engine = .zig,
        .platform = .windows_burin,
        .evidence_class = .real_browser_evidence,
        .status = .untested,
        .head_commit = head_commit,
        .reason = "windows_burin_host_unavailable",
    },
    .{
        .slice = "zig-browser-styled-flow",
        .surface = "cascade-layout-hit-test",
        .engine = .zig,
        .platform = .linux_headless,
        .evidence_class = .offline_fixture,
        .status = .verified,
        .head_commit = head_commit,
        .host_id = "linux-x86_64-sandbox",
    },
    .{
        .slice = "zig-browser-styled-flow",
        .surface = "chromium-layout-reference",
        .engine = .chromium,
        .platform = .linux_headless,
        .evidence_class = .standards_compliance,
        .status = .untested,
        .head_commit = head_commit,
        .reason = "chromium_binary_unavailable_on_host",
    },
    .{
        .slice = "zig-browser-styled-flow",
        .surface = "windows-burin-styled-flow",
        .engine = .zig,
        .platform = .windows_burin,
        .evidence_class = .real_browser_evidence,
        .status = .untested,
        .head_commit = head_commit,
        .reason = "windows_burin_host_unavailable",
    },
    .{
        .slice = "zig-browser-session-v3",
        .surface = "offline-replay-cli",
        .engine = .zig,
        .platform = .linux_headless,
        .evidence_class = .offline_fixture,
        .status = .verified,
        .head_commit = head_commit,
        .host_id = "linux-x86_64-sandbox",
    },
    .{
        .slice = "zig-browser-session-v3",
        .surface = "live-sluice-loopback",
        .engine = .zig,
        .platform = .linux_headless,
        .evidence_class = .real_browser_evidence,
        .status = .verified,
        .head_commit = head_commit,
        .host_id = "linux-x86_64-sandbox",
    },
    .{
        .slice = "zig-browser-session-v3",
        .surface = "chromium-session-loopback",
        .engine = .chromium,
        .platform = .linux_headless,
        .evidence_class = .real_browser_evidence,
        .status = .untested,
        .head_commit = head_commit,
        .reason = "chromium_binary_unavailable_on_host",
    },
    .{
        .slice = "zig-browser-session-v3",
        .surface = "windows-burin-session",
        .engine = .zig,
        .platform = .windows_burin,
        .evidence_class = .real_browser_evidence,
        .status = .untested,
        .head_commit = head_commit,
        .reason = "windows_burin_host_unavailable",
    },
    .{
        .slice = "zig-browser-test-profile-v8",
        .surface = "wpt-html-fragments-oracle",
        .engine = .chromium,
        .platform = .linux_headless,
        .evidence_class = .standards_compliance,
        .status = .untested,
        .head_commit = head_commit,
        .reason = "pinned_wpt_and_chromium_unavailable_on_host",
    },
};

pub fn evaluate(expected_head: []const u8, rows: []const MatrixRow) Evaluation {
    std.debug.assert(expected_head.len > 0);
    std.debug.assert(rows.len <= std.math.maxInt(u16));

    var breakdown: EvidenceBreakdown = .{};
    var blockers: BlockerSet = .empty;

    if (rows.len == 0) {
        blockers.insert(.empty_matrix);
        blockers.insert(.evidence_class_not_real_browser);
        return .{
            .head_commit = expected_head,
            .total_rows = 0,
            .paired_real_browser_slices = 0,
            .breakdown = breakdown,
            .chromium_parity_eligible = false,
            .blockers = blockers,
        };
    }

    for (rows) |row| {
        std.debug.assert(row.slice.len > 0);
        std.debug.assert(row.surface.len > 0);
        breakdown.bucket(row.evidence_class).record(row.status);

        if (!std.mem.eql(u8, row.head_commit, expected_head)) {
            blockers.insert(.head_commit_mismatch);
        }
        if (row.status == .failed) {
            blockers.insert(.row_failed);
        }
        if (row.status == .untested) {
            if (row.engine == .chromium) {
                blockers.insert(.chromium_untested);
            }
            if (row.platform == .windows_burin) {
                blockers.insert(.windows_burin_untested);
            }
            if (row.engine == .zig and row.platform != .windows_burin) {
                blockers.insert(.zig_untested);
            }
        }
    }

    var paired_real_browser_slices: u16 = 0;
    for (rows) |zig_row| {
        if (zig_row.engine != .zig) continue;
        if (zig_row.evidence_class != .real_browser_evidence) continue;
        if (zig_row.status != .verified) continue;

        const zig_host = zig_row.host_id orelse {
            blockers.insert(.host_mismatch);
            continue;
        };

        var matched_chromium_verified = false;
        var matched_same_host = false;
        for (rows) |chr_row| {
            if (chr_row.engine != .chromium) continue;
            if (chr_row.evidence_class != .real_browser_evidence) continue;
            if (chr_row.platform != zig_row.platform) continue;
            if (!std.mem.eql(u8, chr_row.slice, zig_row.slice)) continue;
            if (chr_row.status != .verified) continue;

            matched_chromium_verified = true;
            if (chr_row.host_id) |chr_host| {
                if (std.mem.eql(u8, zig_host, chr_host)) {
                    matched_same_host = true;
                    break;
                }
            }
        }

        if (!matched_chromium_verified) {
            blockers.insert(.chromium_untested);
        } else if (!matched_same_host) {
            blockers.insert(.host_mismatch);
        } else {
            paired_real_browser_slices += 1;
        }
    }

    if (paired_real_browser_slices == 0) {
        blockers.insert(.evidence_class_not_real_browser);
    }

    return .{
        .head_commit = expected_head,
        .total_rows = @intCast(rows.len),
        .paired_real_browser_slices = paired_real_browser_slices,
        .breakdown = breakdown,
        .chromium_parity_eligible = blockers.count() == 0,
        .blockers = blockers,
    };
}

fn writeJsonString(writer: anytype, value: []const u8) !void {
    try writer.writeByte('"');
    for (value) |byte| {
        switch (byte) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => {
                if (byte < 0x20) {
                    try writer.print("\\u{x:0>4}", .{byte});
                } else {
                    try writer.writeByte(byte);
                }
            },
        }
    }
    try writer.writeByte('"');
}

fn writeClassCounts(writer: anytype, counts: ClassCounts) !void {
    try writer.print(
        "{{\"verified\":{d},\"failed\":{d},\"untested\":{d},\"total\":{d}}}",
        .{ counts.verified, counts.failed, counts.untested, counts.total() },
    );
}

pub fn writeJsonReport(writer: anytype, expected_head: []const u8, rows: []const MatrixRow) !void {
    const eval = evaluate(expected_head, rows);

    try writer.writeAll("{\"schema\":2,\"head_commit\":");
    try writeJsonString(writer, eval.head_commit);
    try writer.writeAll(",\"evidence_classes_strictly_separated\":true");
    try writer.print(",\"total_rows\":{d}", .{eval.total_rows});
    try writer.print(",\"paired_real_browser_slices\":{d}", .{eval.paired_real_browser_slices});
    try writer.print(",\"chromium_parity_eligible\":{}", .{eval.chromium_parity_eligible});

    try writer.writeAll(",\"comparison_blockers\":[");
    var first_blocker = true;
    for (std.enums.values(Blocker)) |blocker| {
        if (eval.blockers.contains(blocker)) {
            if (!first_blocker) try writer.writeByte(',');
            first_blocker = false;
            try writeJsonString(writer, @tagName(blocker));
        }
    }
    try writer.writeAll("],\"evidence_breakdown\":{\"offline_fixture\":");
    try writeClassCounts(writer, eval.breakdown.offline_fixture);
    try writer.writeAll(",\"real_browser_evidence\":");
    try writeClassCounts(writer, eval.breakdown.real_browser_evidence);
    try writer.writeAll(",\"standards_compliance\":");
    try writeClassCounts(writer, eval.breakdown.standards_compliance);

    try writer.writeAll("},\"rows\":[");
    for (rows, 0..) |row, idx| {
        if (idx != 0) try writer.writeByte(',');
        try writer.writeAll("{\"slice\":");
        try writeJsonString(writer, row.slice);
        try writer.writeAll(",\"surface\":");
        try writeJsonString(writer, row.surface);
        try writer.writeAll(",\"engine\":");
        try writeJsonString(writer, @tagName(row.engine));
        try writer.writeAll(",\"platform\":");
        try writeJsonString(writer, @tagName(row.platform));
        try writer.writeAll(",\"evidence_class\":");
        try writeJsonString(writer, @tagName(row.evidence_class));
        try writer.writeAll(",\"status\":");
        try writeJsonString(writer, @tagName(row.status));
        try writer.writeAll(",\"head_commit\":");
        try writeJsonString(writer, row.head_commit);
        try writer.writeAll(",\"host_id\":");
        if (row.host_id) |host| {
            try writeJsonString(writer, host);
        } else {
            try writer.writeAll("null");
        }
        try writer.writeAll(",\"reason\":");
        if (row.reason) |reason| {
            try writeJsonString(writer, reason);
        } else {
            try writer.writeAll("null");
        }
        try writer.writeByte('}');
    }
    try writer.writeAll("]}\n");
}

test "exact head matrix separates evidence classes and blocks parity while chromium and windows are untested" {
    const eval = evaluate(head_commit, &exact_head_matrix);
    try std.testing.expectEqual(@as(u16, 11), eval.total_rows);
    try std.testing.expectEqual(@as(u16, 0), eval.paired_real_browser_slices);
    try std.testing.expect(!eval.chromium_parity_eligible);

    try std.testing.expectEqual(@as(u16, 2), eval.breakdown.offline_fixture.verified);
    try std.testing.expectEqual(@as(u16, 0), eval.breakdown.offline_fixture.untested);

    try std.testing.expectEqual(@as(u16, 2), eval.breakdown.real_browser_evidence.verified);
    try std.testing.expectEqual(@as(u16, 5), eval.breakdown.real_browser_evidence.untested);

    try std.testing.expectEqual(@as(u16, 0), eval.breakdown.standards_compliance.verified);
    try std.testing.expectEqual(@as(u16, 2), eval.breakdown.standards_compliance.untested);

    try std.testing.expect(eval.blockers.contains(.chromium_untested));
    try std.testing.expect(eval.blockers.contains(.windows_burin_untested));
    try std.testing.expect(eval.blockers.contains(.evidence_class_not_real_browser));
    try std.testing.expect(!eval.blockers.contains(.head_commit_mismatch));
}

test "same-machine paired zig and chromium real browser evidence earns parity" {
    const rows = [_]MatrixRow{
        .{
            .slice = "zig-browser-e2e-v1",
            .surface = "loopback-paired",
            .engine = .zig,
            .platform = .linux_headless,
            .evidence_class = .real_browser_evidence,
            .status = .verified,
            .head_commit = head_commit,
            .host_id = "bench-host-01",
        },
        .{
            .slice = "zig-browser-e2e-v1",
            .surface = "loopback-paired",
            .engine = .chromium,
            .platform = .linux_headless,
            .evidence_class = .real_browser_evidence,
            .status = .verified,
            .head_commit = head_commit,
            .host_id = "bench-host-01",
        },
    };
    const eval = evaluate(head_commit, &rows);
    try std.testing.expect(eval.chromium_parity_eligible);
    try std.testing.expectEqual(@as(u16, 1), eval.paired_real_browser_slices);
    try std.testing.expectEqual(@as(usize, 0), eval.blockers.count());
}

test "cross-machine zig and chromium runs never earn parity" {
    const rows = [_]MatrixRow{
        .{
            .slice = "zig-browser-session-v3",
            .surface = "live-sluice-loopback",
            .engine = .zig,
            .platform = .linux_headless,
            .evidence_class = .real_browser_evidence,
            .status = .verified,
            .head_commit = head_commit,
            .host_id = "host-a",
        },
        .{
            .slice = "zig-browser-session-v3",
            .surface = "chromium-session-loopback",
            .engine = .chromium,
            .platform = .linux_headless,
            .evidence_class = .real_browser_evidence,
            .status = .verified,
            .head_commit = head_commit,
            .host_id = "host-b",
        },
    };
    const eval = evaluate(head_commit, &rows);
    try std.testing.expect(!eval.chromium_parity_eligible);
    try std.testing.expect(eval.blockers.contains(.host_mismatch));
}

test "offline fixtures and standards compliance never pool into real browser parity" {
    const rows = [_]MatrixRow{
        .{
            .slice = "zig-browser-styled-flow",
            .surface = "cascade-layout-hit-test",
            .engine = .zig,
            .platform = .linux_headless,
            .evidence_class = .offline_fixture,
            .status = .verified,
            .head_commit = head_commit,
            .host_id = "host-a",
        },
        .{
            .slice = "zig-browser-styled-flow",
            .surface = "chromium-layout-reference",
            .engine = .chromium,
            .platform = .linux_headless,
            .evidence_class = .standards_compliance,
            .status = .verified,
            .head_commit = head_commit,
            .host_id = "host-a",
        },
    };
    const eval = evaluate(head_commit, &rows);
    try std.testing.expect(!eval.chromium_parity_eligible);
    try std.testing.expectEqual(@as(u16, 0), eval.paired_real_browser_slices);
    try std.testing.expectEqual(@as(u16, 1), eval.breakdown.offline_fixture.verified);
    try std.testing.expectEqual(@as(u16, 0), eval.breakdown.real_browser_evidence.total());
    try std.testing.expectEqual(@as(u16, 1), eval.breakdown.standards_compliance.verified);
    try std.testing.expect(eval.blockers.contains(.evidence_class_not_real_browser));
}

test "head commit mismatch blocks parity" {
    const rows = [_]MatrixRow{
        .{
            .slice = "zig-browser-e2e-v1",
            .surface = "loopback-paired",
            .engine = .zig,
            .platform = .linux_headless,
            .evidence_class = .real_browser_evidence,
            .status = .verified,
            .head_commit = "0000000000000000000000000000000000000000",
            .host_id = "host-a",
        },
        .{
            .slice = "zig-browser-e2e-v1",
            .surface = "loopback-paired",
            .engine = .chromium,
            .platform = .linux_headless,
            .evidence_class = .real_browser_evidence,
            .status = .verified,
            .head_commit = head_commit,
            .host_id = "host-a",
        },
    };
    const eval = evaluate(head_commit, &rows);
    try std.testing.expect(!eval.chromium_parity_eligible);
    try std.testing.expect(eval.blockers.contains(.head_commit_mismatch));
}

test "json report serializes cleanly with zero leaks" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();

    try writeJsonReport(&out.writer, head_commit, &exact_head_matrix);
    const bytes = out.written();

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, bytes, .{});
    defer parsed.deinit();

    const root = parsed.value.object;
    try std.testing.expectEqualStrings(head_commit, root.get("head_commit").?.string);
    try std.testing.expect(root.get("evidence_classes_strictly_separated").?.bool);
    try std.testing.expect(!root.get("chromium_parity_eligible").?.bool);
    try std.testing.expectEqual(@as(usize, exact_head_matrix.len), root.get("rows").?.array.items.len);
}

//! The scoreboard itself: rows, counts per class, and the two outputs.

const std = @import("std");

pub const format_name = "zig-browser-scoreboard-v3";

/// What a row compared. Rows of different classes are never added together.
pub const Class = enum {
    authored_case,
    same_machine_chrome,
    upstream_file,
    same_engine_human_agent,

    pub fn title(self: Class) []const u8 {
        return switch (self) {
            .authored_case => "Authored case (Zig only)",
            .same_machine_chrome => "Same-machine Chrome comparison",
            .upstream_file => "Upstream standard file",
            .same_engine_human_agent => "Same-engine human/agent comparison",
        };
    }

    /// Shown when no input has rows of this class.
    pub fn whyNotMeasured(self: Class) []const u8 {
        return switch (self) {
            .authored_case => "no zig-browser-wpt-v2 scorecard was given",
            .same_machine_chrome => "no zig-browser-paired-v1 report was given",
            .upstream_file => "this program has no reader for such a report yet",
            .same_engine_human_agent => "this program has no reader for such a report yet",
        };
    }

    /// Every status a row of this class can have. All are printed, also at zero.
    pub fn statuses(self: Class) []const Status {
        return switch (self) {
            .authored_case, .upstream_file => &.{ .pass, .fail, .xfail, .xpass, .unsupported, .@"error" },
            .same_machine_chrome, .same_engine_human_agent => &.{ .equal, .different, .unsupported, .@"error" },
        };
    }
};

pub const Status = enum { equal, different, pass, fail, xfail, xpass, unsupported, @"error" };

pub const Row = struct {
    class: Class,
    /// Slice or subsystem.
    group: []const u8,
    /// Page or case ID.
    name: []const u8,
    status: Status,
    detail: []const u8 = "",
    chrome_evidence_sha256: ?[]const u8 = null,
    zig_evidence_sha256: ?[]const u8 = null,
    /// Input files that contain this row, all with the same result.
    reports: usize = 1,

    pub fn lessThan(_: void, a: Row, b: Row) bool {
        if (a.class != b.class) return @backingInt(a.class) < @backingInt(b.class);
        return switch (std.mem.order(u8, a.group, b.group)) {
            .lt => true,
            .gt => false,
            .eq => std.mem.lessThan(u8, a.name, b.name),
        };
    }
};

pub const PairedSource = struct {
    file_sha256: []const u8,
    correctness_sha256: []const u8,
    rows: usize,
    host: []const u8,
    os: []const u8,
    arch: []const u8,
    cpu: []const u8,
    viewport: [2]u32,
    chrome_product: []const u8,
    chrome_sha256: []const u8,
    zig_product: []const u8,
    zig_sha256: []const u8,
    zig_optimize: ?[]const u8,
    unread_members: []const []const u8,

    pub fn lessThan(_: void, a: PairedSource, b: PairedSource) bool {
        return std.mem.lessThan(u8, a.file_sha256, b.file_sha256);
    }
};

pub const WptSource = struct {
    file_sha256: []const u8,
    schema_version: u32,
    scorecard_digest: []const u8,
    cases: usize,
    gate_passed: ?bool,
    unread_members: []const []const u8,
};

pub const Counts = std.enums.EnumArray(Status, usize);

pub const Board = struct {
    commit: []const u8,
    paired: []const PairedSource,
    wpt: ?WptSource,
    /// Sorted by `Row.lessThan`, without duplicates.
    rows: []const Row,

    pub fn of(self: Board, class: Class) []const Row {
        var start: usize = 0;
        while (start < self.rows.len and self.rows[start].class != class) start += 1;
        var end = start;
        while (end < self.rows.len and self.rows[end].class == class) end += 1;
        return self.rows[start..end];
    }

    /// `scoreboard_sha256` is the SHA-256 of the whole document with its own
    /// 64 digits set to zero.
    pub fn json(self: Board, arena: std.mem.Allocator) error{OutOfMemory}![]u8 {
        var out: std.Io.Writer.Allocating = .init(arena);
        self.writeJson(&out.writer) catch return error.OutOfMemory;
        const text = out.written();
        const digits = text[std.mem.indexOf(u8, text, &no_hash).?..][0..64];
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
        digits.* = std.fmt.bytesToHex(digest, .lower);
        return text;
    }

    const no_hash: [64]u8 = @splat('0');

    fn writeJson(self: Board, w: *std.Io.Writer) !void {
        var s: std.json.Stringify = .{ .writer = w, .options = .{ .whitespace = .indent_2 } };
        try s.beginObject();
        try member(&s, "format", format_name);
        try member(&s, "scoreboard_sha256", &no_hash);
        try member(&s, "source_commit", self.commit);
        try member(&s, "source_commit_origin", "given by the caller; the inputs do not record a commit");
        try s.objectField("sources");
        try s.beginObject();
        try member(&s, "paired", self.paired);
        try member(&s, "wpt_v2", self.wpt);
        try s.endObject();

        try s.objectField("classes");
        try s.beginObject();
        for (std.enums.values(Class)) |class| {
            const rows = self.of(class);
            try s.objectField(@tagName(class));
            try s.beginObject();
            try member(&s, "compared", class.title());
            try member(&s, "measured", rows.len > 0);
            if (rows.len > 0) {
                try s.objectField("counts");
                try writeCounts(&s, class, rows);
                try s.objectField("groups");
                try s.beginObject();
                var groups: Groups = .{ .rows = rows };
                while (groups.next()) |group| {
                    try s.objectField(group[0].group);
                    try writeCounts(&s, class, group);
                }
                try s.endObject();
            } else {
                try member(&s, "not_measured", class.whyNotMeasured());
            }
            try s.endObject();
        }
        try s.endObject();

        try s.objectField("rows");
        try s.beginArray();
        for (self.rows) |row| {
            try s.beginObject();
            try member(&s, "compared", row.class.title());
            try member(&s, "group", row.group);
            try member(&s, "name", row.name);
            try member(&s, "status", @tagName(row.status));
            if (row.detail.len > 0) try member(&s, "detail", row.detail);
            if (row.class == .same_machine_chrome) {
                try member(&s, "chrome_evidence_sha256", row.chrome_evidence_sha256);
                try member(&s, "zig_evidence_sha256", row.zig_evidence_sha256);
            }
            try member(&s, "reports", row.reports);
            try s.endObject();
        }
        try s.endArray();
        try s.endObject();
        try w.writeByte('\n');
    }

    pub fn writeText(self: Board, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("Source commit {s} (given by the caller; the inputs do not record a commit)\n", .{self.commit});
        for (std.enums.values(Class)) |class| {
            const rows = self.of(class);
            try w.print("\n{s}", .{class.title()});
            if (rows.len == 0) {
                try w.print(": not measured ({s})\n", .{class.whyNotMeasured()});
                continue;
            }
            try w.print("\n  {s: <24}", .{""});
            for (class.statuses()) |status| try w.print(" {s: >11}", .{@tagName(status)});
            try w.print(" {s: >11}\n", .{"total"});
            var groups: Groups = .{ .rows = rows };
            while (groups.next()) |group| try writeLine(w, class, group[0].group, group);
            try writeLine(w, class, "total", rows);
        }
        try w.writeByte('\n');
        for (self.paired) |p| {
            try w.print("paired report {s}: {d} rows, {s} against {s}, Zig executable {s}\n", .{
                p.file_sha256[0..12], p.rows, p.zig_product, p.chrome_product, p.zig_sha256[0..12],
            });
            try writeUnread(w, p.unread_members);
        }
        if (self.wpt) |source| {
            try w.print("wpt-v2 scorecard {s}: {d} cases{s}\n", .{
                source.file_sha256[0..12], source.cases, if (source.gate_passed == false) ", its own gate FAILED" else "",
            });
            try writeUnread(w, source.unread_members);
        }
        try w.writeAll("The classes answer different questions and are not added together.\n");
    }
};

const Groups = struct {
    rows: []const Row,

    fn next(self: *Groups) ?[]const Row {
        if (self.rows.len == 0) return null;
        var end: usize = 1;
        while (end < self.rows.len and std.mem.eql(u8, self.rows[end].group, self.rows[0].group)) end += 1;
        defer self.rows = self.rows[end..];
        return self.rows[0..end];
    }
};

pub fn count(rows: []const Row) Counts {
    var counts: Counts = .initFill(0);
    for (rows) |row| counts.getPtr(row.status).* += 1;
    return counts;
}

fn writeCounts(s: *std.json.Stringify, class: Class, rows: []const Row) !void {
    const counts = count(rows);
    try s.beginObject();
    for (class.statuses()) |status| try member(s, @tagName(status), counts.get(status));
    try member(s, "total", rows.len);
    try s.endObject();
}

fn writeLine(w: *std.Io.Writer, class: Class, name: []const u8, rows: []const Row) !void {
    const counts = count(rows);
    try w.print("  {s: <24}", .{name});
    for (class.statuses()) |status| try w.print(" {d: >11}", .{counts.get(status)});
    try w.print(" {d: >11}\n", .{rows.len});
}

fn writeUnread(w: *std.Io.Writer, names: []const []const u8) !void {
    if (names.len == 0) return;
    try w.writeAll("  not read:");
    for (names) |name| try w.print(" {s}", .{name});
    try w.writeByte('\n');
}

fn member(s: *std.json.Stringify, name: []const u8, value: anytype) !void {
    try s.objectField(name);
    try s.write(value);
}

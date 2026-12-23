//! Scoreboard record, correctness hash and JSON output.

const std = @import("std");
const judge = @import("judge.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;

pub const SliceRecord = struct {
    page: []const u8,
    slice: judge.Slice,
    status: judge.Status,
    detail: []const u8 = "",
    chrome_evidence: ?[64]u8 = null,
    zig_evidence: ?[64]u8 = null,
    /// The same slice of an interaction page that was sent no input.
    chrome_control: ?[64]u8 = null,
    zig_control: ?[64]u8 = null,
    chrome_ns: ?u64 = null,
    zig_ns: ?u64 = null,
};

pub const Counts = struct {
    equal: usize = 0,
    different: usize = 0,
    input_independent: usize = 0,
    unsupported: usize = 0,
    @"error": usize = 0,

    pub fn add(self: *Counts, status: judge.Status) void {
        switch (status) {
            inline else => |s| @field(self, @tagName(s)) += 1,
        }
    }

    pub fn paired(self: Counts) usize {
        var n: usize = 0;
        inline for (@typeInfo(judge.Status).@"enum".field_names) |name| {
            if (@field(judge.Status, name).isPaired()) n += @field(self, name);
        }
        return n;
    }

    pub fn of(records: []const SliceRecord, slice: ?judge.Slice) Counts {
        var counts: Counts = .{};
        for (records) |r| if (slice == null or r.slice == slice.?) counts.add(r.status);
        return counts;
    }
};

pub const Executable = struct {
    product: []const u8,
    sha256: [64]u8,
    /// Arguments after the executable path.
    flags: []const []const u8,
    /// Build mode the executable reports about itself; null when it does not.
    optimize: ?[]const u8 = null,
};

/// A comparison other than Chrome against the v2 engine. It has its own member
/// in the report, because every row of `slices` is read as one of those.
pub const Comparison = struct {
    member: []const u8,
    /// What the rows compare, in words.
    what: []const u8,
    /// Name the two sides in the rows.
    sides: judge.Names,
    /// The program behind the second side when it is not the report's `zig`.
    second: ?Executable = null,
    /// Pages of the report that have no rows here, and why.
    left_out: []const LeftOut = &.{},
    /// Set when a program behind it could not be used to the end.
    problem: ?[]const u8 = null,
    rows: []const Row,

    pub const LeftOut = struct { page: []const u8, reason: []const u8 };

    pub const Row = struct {
        page: []const u8,
        slice: judge.Slice,
        status: judge.Status,
        detail: []const u8 = "",
        evidence: [2]?[64]u8 = .{ null, null },
        /// The same slice of an interaction page that was sent no input.
        control: [2]?[64]u8 = .{ null, null },
    };

    pub fn counts(self: Comparison) Counts {
        var out: Counts = .{};
        for (self.rows) |row| out.add(row.status);
        return out;
    }

    /// Why it cannot be used, or null. Evidence from the two sides about
    /// different rows compares nothing.
    pub fn failure(self: Comparison) ?[]const u8 {
        if (self.problem) |text| return text;
        for (self.rows) |row| if (row.evidence[0] != null and row.evidence[1] != null) return null;
        return "no row has evidence from both sides";
    }

    pub fn hash(self: Comparison) ?[64]u8 {
        if (self.failure() != null) return null;
        var h: Sha256 = .init(.{});
        for (self.rows) |row| {
            hashField(&h, row.page);
            hashField(&h, @tagName(row.slice));
            hashField(&h, @tagName(row.status));
            hashField(&h, row.detail);
            for (row.evidence ++ row.control) |evidence| hashField(&h, if (evidence) |*e| e else "none");
        }
        return std.fmt.bytesToHex(h.finalResult(), .lower);
    }

    fn write(self: Comparison, s: *std.json.Stringify) !void {
        try s.objectField(self.member);
        try s.beginObject();
        try member(s, "compares", self.what);
        try member(s, "sides", self.sides);
        if (self.second) |exe| {
            try s.objectField(self.sides[1]);
            try writeExecutable(s, exe);
        }
        try member(s, "failure", self.failure());
        try optionalHash(s, "correctness_sha256", self.hash());
        try s.objectField("summary");
        try writeCounts(s, self.counts());
        try member(s, "left_out", self.left_out);
        try s.objectField("rows");
        try s.beginArray();
        for (self.rows) |row| {
            try s.beginObject();
            try member(s, "page", row.page);
            try member(s, "slice", @tagName(row.slice));
            try member(s, "status", @tagName(row.status));
            if (row.detail.len > 0) try member(s, "detail", row.detail);
            inline for (.{ "evidence", "control" }) |kind| {
                for (self.sides, @field(row, kind)) |side, hashed| {
                    var buf: [64]u8 = undefined;
                    try optionalHash(s, try std.fmt.bufPrint(&buf, "{s}_" ++ kind ++ "_sha256", .{side}), hashed);
                }
            }
            try s.endObject();
        }
        try s.endArray();
        try s.endObject();
    }
};

pub const Side = enum { chrome, zig };

pub const Machine = struct {
    host: []const u8,
    os: []const u8,
    arch: []const u8,
    cpu: []const u8,
    logical_cpus: usize,
    load_before: []const u8,
    load_after: []const u8,
};

pub const Report = struct {
    chrome: Executable,
    zig: Executable,
    machine: Machine,
    viewport: [2]u32,
    /// Set when the Zig side was deliberately given altered content.
    altered_zig_page: ?[]const u8 = null,
    /// Set when a browser could not be started or restarted; its later slices
    /// are errors and the run is incomplete.
    chrome_problem: ?[]const u8 = null,
    zig_problem: ?[]const u8 = null,
    records: []const SliceRecord,
    /// Not covered by any hash of the report itself.
    comparisons: []const Comparison = &.{},

    /// Why one browser's side of the run cannot be used, or null.
    pub fn problem(self: Report, comptime side: Side) ?[]const u8 {
        if (@field(self, @tagName(side) ++ "_problem")) |text| return text;
        for (self.records) |r| if (@field(r, @tagName(side) ++ "_evidence") != null) return null;
        return @tagName(side) ++ " returned no evidence for any page";
    }

    fn incomplete(self: Report) ?[]const u8 {
        if (self.problem(.chrome) orelse self.problem(.zig)) |text| return text;
        for (self.records) |r| if (r.chrome_evidence != null and r.zig_evidence != null) return null;
        return "no page has evidence from both browsers";
    }

    /// Whether both browsers stayed usable to the end and met on some page.
    pub fn complete(self: Report) bool {
        return self.incomplete() == null;
    }

    /// Whether everything that was asked for could be compared.
    pub fn succeeded(self: Report) bool {
        for (self.comparisons) |comparison| if (comparison.failure() != null) return false;
        return self.failure() == null;
    }

    /// Why the comparison with Chrome must not count as a success, or null.
    pub fn failure(self: Report) ?[]const u8 {
        if (self.incomplete()) |text| return text;
        const altered = self.altered_zig_page orelse return null;
        // Other slices of a page may differ unaltered; the DOM only does here.
        for (self.records) |r| {
            if (r.slice == .dom and r.status == .different and std.mem.eql(u8, r.page, altered)) return null;
        }
        return "the DOM of the altered page was not reported as different";
    }

    /// Covers statuses, details and evidence. Timings, paths, flags, host and
    /// executable hashes are left out so that equal results hash equally.
    /// Null for an incomplete run, even if some pages were compared before a
    /// browser was lost, so that it can never look comparable.
    pub fn correctnessHash(self: Report) ?[64]u8 {
        if (!self.complete()) return null;
        var h: Sha256 = .init(.{});
        for (self.records) |r| {
            hashField(&h, r.page);
            hashField(&h, @tagName(r.slice));
            hashField(&h, @tagName(r.status));
            hashField(&h, r.detail);
            hashField(&h, if (r.chrome_evidence) |*e| e else "none");
            hashField(&h, if (r.zig_evidence) |*e| e else "none");
            hashField(&h, if (r.chrome_control) |*e| e else "none");
            hashField(&h, if (r.zig_control) |*e| e else "none");
        }
        return std.fmt.bytesToHex(h.finalResult(), .lower);
    }

    /// Hash of one browser's evidence alone. It says nothing about parity.
    pub fn evidenceHash(self: Report, comptime side: Side) [64]u8 {
        var h: Sha256 = .init(.{});
        for (self.records) |r| {
            hashField(&h, r.page);
            hashField(&h, @tagName(r.slice));
            const evidence = @field(r, @tagName(side) ++ "_evidence");
            hashField(&h, if (evidence) |*e| e else "none");
        }
        return std.fmt.bytesToHex(h.finalResult(), .lower);
    }

    pub fn write(self: Report, w: *std.Io.Writer) !void {
        var s: std.json.Stringify = .{ .writer = w, .options = .{ .whitespace = .indent_2 } };
        try s.beginObject();
        try member(&s, "format", "zig-browser-paired-v1");
        // An incomplete run has no correctness hash and must not be compared.
        try member(&s, "complete", self.complete());
        try member(&s, "failure", self.failure());
        try optionalHash(&s, "correctness_sha256", self.correctnessHash());
        try member(&s, "chrome_evidence_sha256", &self.evidenceHash(.chrome));
        try member(&s, "zig_evidence_sha256", &self.evidenceHash(.zig));
        try member(&s, "altered_zig_page", self.altered_zig_page);
        try member(&s, "chrome_problem", self.problem(.chrome));
        try member(&s, "zig_problem", self.problem(.zig));
        try s.objectField("chrome");
        try writeExecutable(&s, self.chrome);
        try s.objectField("zig");
        try writeExecutable(&s, self.zig);
        try member(&s, "machine", self.machine);
        try member(&s, "viewport", self.viewport);
        try member(&s, "box_tolerance_px", judge.box_tolerance_px);

        try s.objectField("summary");
        try s.beginObject();
        try s.objectField("all");
        try writeCounts(&s, .of(self.records, null));
        for (std.enums.values(judge.Slice)) |slice| {
            try s.objectField(@tagName(slice));
            try writeCounts(&s, .of(self.records, slice));
        }
        try s.endObject();

        try s.objectField("slices");
        try s.beginArray();
        for (self.records) |r| try writeRecord(&s, r);
        try s.endArray();
        for (self.comparisons) |comparison| try comparison.write(&s);
        try s.endObject();
        try w.writeByte('\n');
    }
};

fn hashField(h: *Sha256, bytes: []const u8) void {
    var len: [8]u8 = undefined;
    std.mem.writeInt(u64, &len, bytes.len, .little);
    h.update(&len);
    h.update(bytes);
}

fn member(s: *std.json.Stringify, name: []const u8, value: anytype) !void {
    try s.objectField(name);
    try s.write(value);
}

fn optionalHash(s: *std.json.Stringify, name: []const u8, hash: ?[64]u8) !void {
    try s.objectField(name);
    if (hash) |*h| try s.write(h) else try s.write(null);
}

fn writeExecutable(s: *std.json.Stringify, exe: Executable) !void {
    try s.beginObject();
    try member(s, "product", exe.product);
    try member(s, "sha256", &exe.sha256);
    try member(s, "flags", exe.flags);
    if (exe.optimize) |mode| try member(s, "optimize", mode);
    try s.endObject();
}

fn writeCounts(s: *std.json.Stringify, counts: Counts) !void {
    try s.beginObject();
    try member(s, "equal", counts.equal);
    try member(s, "different", counts.different);
    try member(s, "input_independent", counts.input_independent);
    try member(s, "unsupported", counts.unsupported);
    try member(s, "error", counts.@"error");
    try member(s, "paired", counts.paired());
    try s.endObject();
}

fn writeRecord(s: *std.json.Stringify, r: SliceRecord) !void {
    try s.beginObject();
    try member(s, "page", r.page);
    try member(s, "slice", @tagName(r.slice));
    try member(s, "status", @tagName(r.status));
    if (r.detail.len > 0) try member(s, "detail", r.detail);
    try optionalHash(s, "chrome_evidence_sha256", r.chrome_evidence);
    try optionalHash(s, "zig_evidence_sha256", r.zig_evidence);
    try optionalHash(s, "chrome_control_sha256", r.chrome_control);
    try optionalHash(s, "zig_control_sha256", r.zig_control);
    try s.objectField("timing");
    try s.beginObject();
    try member(s, "diagnostic", true);
    try member(s, "chrome_ns", r.chrome_ns);
    try member(s, "zig_ns", r.zig_ns);
    try s.endObject();
    try s.endObject();
}

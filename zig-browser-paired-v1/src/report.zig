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
    chrome_ns: ?u64 = null,
    zig_ns: ?u64 = null,
};

pub const Counts = struct {
    equal: usize = 0,
    different: usize = 0,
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

    /// Why one browser's side of the run cannot be used, or null.
    pub fn problem(self: Report, comptime side: Side) ?[]const u8 {
        if (@field(self, @tagName(side) ++ "_problem")) |text| return text;
        for (self.records) |r| if (@field(r, @tagName(side) ++ "_evidence") != null) return null;
        return @tagName(side) ++ " returned no evidence for any page";
    }

    /// Whether both browsers stayed usable to the end.
    pub fn complete(self: Report) bool {
        return self.problem(.chrome) == null and self.problem(.zig) == null;
    }

    /// Why the whole run must not count as a success, or null.
    pub fn failure(self: Report) ?[]const u8 {
        if (self.problem(.chrome) orelse self.problem(.zig)) |text| return text;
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
    try s.objectField("timing");
    try s.beginObject();
    try member(s, "diagnostic", true);
    try member(s, "chrome_ns", r.chrome_ns);
    try member(s, "zig_ns", r.zig_ns);
    try s.endObject();
    try s.endObject();
}

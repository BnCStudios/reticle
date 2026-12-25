//! What a test did in a browser, and the report of a run: one header line,
//! then one line per test, sorted.

const std = @import("std");
const plan = @import("plan.zig");

/// First member of the header. A change to what the lines mean needs a new one.
pub const format_name = "zig-browser-web-tests/3";

/// How testharness.js numbers them.
pub const Status = enum(u8) { pass, fail, timeout, notrun, precondition_failed };

pub const Subtest = struct {
    /// Whole, because it identifies the subtest. `clip` it to show it.
    name: []const u8,
    status: Status,
    message: []const u8 = "",
};

pub const Outcome = enum {
    pass,
    fail,
    timeout,
    /// The browser's process died from a signal, as it does after a panic.
    crash,
    /// The runner lacks something the test needs, whatever the browser does.
    unsupported,
};

pub const computed_too_long = "computed for too long";
pub const never_ended = "the process did not end";
/// Begins the reason of a failure where our process neither crashed nor said
/// what the test did. The fault may be the runner's or the machine's.
pub const no_result = "no result from the process: ";

pub const Browser = enum { zig, chrome };

pub const Record = struct {
    url: []const u8,
    kind: plan.Kind,
    outcome: Outcome,
    reason: []const u8 = "",
    subtests: []const Subtest = &.{},
    /// A page that both the test and its reference leave empty, so that a
    /// pass says little.
    blank: bool = false,
    /// The first error of a reference or crash test that no script caught. It
    /// decides nothing but may explain the picture.
    uncaught: ?[]const u8 = null,
    /// What came out when an XML document was read as HTML.
    as_html: ?Outcome = null,

    /// Whether the test ended our process or kept it busy without end.
    pub fn isBroken(self: Record) bool {
        return self.outcome == .crash or (self.outcome == .timeout and (std.mem.eql(u8, self.reason, computed_too_long) or std.mem.eql(u8, self.reason, never_ended)));
    }

    pub fn hasNoResult(self: Record) bool {
        return std.mem.startsWith(u8, self.reason, no_result);
    }

    /// A copy that shares no memory with `self`.
    pub fn clone(self: Record, gpa: std.mem.Allocator) !Record {
        var out = self;
        inline for (@typeInfo(Record).@"struct".field_names) |name| {
            const field = &@field(out, name);
            switch (@TypeOf(field.*)) {
                []const u8 => field.* = try gpa.dupe(u8, field.*),
                ?[]const u8 => if (field.*) |text| {
                    field.* = try gpa.dupe(u8, text);
                },
                []const Subtest => {
                    const subtests = try gpa.dupe(Subtest, field.*);
                    for (subtests) |*subtest| {
                        subtest.name = try gpa.dupe(u8, subtest.name);
                        subtest.message = try gpa.dupe(u8, subtest.message);
                    }
                    field.* = subtests;
                },
                plan.Kind, Outcome, ?Outcome, bool => {},
                else => |T| @compileError("no copy of " ++ @typeName(T)),
            }
        }
        return out;
    }

    pub fn write(self: Record, w: *std.Io.Writer) !void {
        try std.json.Stringify.value(self, .{ .emit_null_optional_fields = false }, w);
        try w.writeByte('\n');
    }
};

pub const Header = struct {
    format: []const u8,
    browser: Browser,
    wpt_commit: []const u8,
    /// Of our engine.
    engine_commit: ?[]const u8 = null,
    engine_modified: ?bool = null,
    build_mode: ?std.builtin.OptimizeMode = null,
    /// Of Chrome.
    chrome: ?[]const u8 = null,
    filter: []const u8,
    /// Of the lines below, which hold no times and versions.
    results_sha256: []const u8,
    elapsed_ms: i64,
    jobs: usize,
};

/// What `harness_report.js` prints after this prefix.
pub const console_prefix = "web-tests:";

const Printed = struct {
    status: u8,
    message: []const u8,
    tests: []const struct { []const u8, u8, []const u8 },
};

pub const max_text = 300;

/// Turns the message of `harness_report.js` into a result, which shares no
/// memory with `text`: the page that printed it goes away first.
pub fn fromHarness(arena: std.mem.Allocator, t: plan.Test, text: []const u8) !Record {
    const printed = std.json.parseFromSliceLeaky(Printed, arena, text, .{ .allocate = .alloc_always }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .url = t.url, .kind = t.kind, .outcome = .fail, .reason = "the page printed a malformed result" },
    };
    const subtests = try arena.alloc(Subtest, printed.tests.len);
    var failed: usize = 0;
    for (printed.tests, subtests) |row, *subtest| {
        const status: Status = if (row[1] < @typeInfo(Status).@"enum".field_names.len) @fromBackingInt(@intCast(row[1])) else .fail;
        failed += @intFromBool(status != .pass);
        subtest.* = .{ .name = row[0], .status = status, .message = if (status == .pass) "" else try clip(arena, row[2]) };
    }
    var record: Record = .{ .url = t.url, .kind = t.kind, .outcome = .pass, .subtests = subtests };
    switch (printed.status) {
        0 => if (failed > 0) {
            record.outcome = .fail;
        } else if (subtests.len == 0) {
            record.outcome = .fail;
            record.reason = "no subtests";
        },
        2 => {
            record.outcome = .timeout;
            record.reason = "harness timeout";
        },
        else => {
            record.outcome = .fail;
            record.reason = try std.fmt.allocPrint(arena, "harness error: {s}", .{try clip(arena, printed.message)});
        },
    }
    return record;
}

/// Bounded, printable, single-line copy of text from a page.
pub fn clip(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        const end = @min(i + len, text.len);
        const valid = end - i == len and std.unicode.utf8ValidateSlice(text[i..end]);
        if (out.items.len + len > max_text) {
            try out.appendSlice(arena, "...");
            break;
        }
        if (!valid) {
            try out.append(arena, '?');
            i += 1;
            continue;
        }
        if (len == 1 and std.ascii.isControl(text[i])) {
            try out.append(arena, ' ');
        } else {
            try out.appendSlice(arena, text[i..end]);
        }
        i = end;
    }
    return out.items;
}

/// Writes a whole report. `header.results_sha256` is filled in here.
pub fn writeReport(arena: std.mem.Allocator, header: Header, records: []const Record) ![]const u8 {
    var lines: std.Io.Writer.Allocating = .init(arena);
    for (records) |record| try record.write(&lines.writer);
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(lines.written(), &hash, .{});
    var head = header;
    head.results_sha256 = &std.fmt.bytesToHex(hash, .lower);
    var out: std.Io.Writer.Allocating = .init(arena);
    try std.json.Stringify.value(head, .{ .emit_null_optional_fields = false }, &out.writer);
    try out.writer.writeByte('\n');
    try out.writer.writeAll(lines.written());
    return out.written();
}

pub const Reader = struct {
    header: Header,
    lines: std.mem.TokenIterator(u8, .scalar),

    /// Refuses a report that is not whole.
    pub fn open(arena: std.mem.Allocator, text: []const u8) !Reader {
        const end = std.mem.indexOfScalar(u8, text, '\n') orelse return error.NotAReport;
        const header = std.json.parseFromSliceLeaky(Header, arena, text[0..end], .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.NotAReport,
        };
        if (!std.mem.eql(u8, header.format, format_name) or !std.mem.eql(u8, header.wpt_commit, @import("checkout.zig").pinned_commit)) return error.OtherFormat;
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(text[end + 1 ..], &hash, .{});
        if (!std.mem.eql(u8, header.results_sha256, &std.fmt.bytesToHex(hash, .lower))) return error.Damaged;
        return .{ .header = header, .lines = std.mem.tokenizeScalar(u8, text[end + 1 ..], '\n') };
    }

    pub fn next(self: *Reader, arena: std.mem.Allocator) !?Record {
        const line = self.lines.next() orelse return null;
        return try std.json.parseFromSliceLeaky(Record, arena, line, .{});
    }
};

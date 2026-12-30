//! Our report beside Chrome's: how much works per area, what Chrome passes
//! and we do not, and why.

const std = @import("std");
const causes_mod = @import("causes.zig");
const checkout = @import("checkout.zig");
const results = @import("results.zig");
const urls = @import("urls.zig");

const Record = results.Record;
const Status = results.Status;

/// A file without subtests counts as one.
pub const Side = struct {
    files: std.enums.EnumArray(results.Outcome, usize) = .initFill(0),
    subtests_passed: usize = 0,
    /// Passes that say little, see `Record.blank` and `Record.uncaught`.
    blank: usize = 0,
    uncaught: usize = 0,
    /// Passes with one or both.
    doubtful: usize = 0,

    fn count(self: *Side, record: Record) void {
        self.files.getPtr(record.outcome).* += 1;
        if (record.outcome != .pass) return;
        self.blank += @intFromBool(record.blank);
        self.uncaught += @intFromBool(record.uncaught != null);
        self.doubtful += @intFromBool(record.blank or record.uncaught != null);
    }
};

pub const Area = struct {
    name: []const u8,
    files: usize = 0,
    /// Of files that the runner supports: every subtest that either browser reports.
    subtests: usize = 0,
    zig: Side = .{},
    chrome: Side = .{},
    /// Our blank passes where Chrome shows something.
    only_we_blank: usize = 0,

    fn addTo(self: Area, total: *Area) void {
        total.files += self.files;
        total.subtests += self.subtests;
        total.only_we_blank += self.only_we_blank;
        inline for (.{ "zig", "chrome" }) |side| {
            const from = @field(self, side);
            const to = &@field(total, side);
            to.subtests_passed += from.subtests_passed;
            to.blank += from.blank;
            to.uncaught += from.uncaught;
            to.doubtful += from.doubtful;
            for (std.enums.values(results.Outcome)) |o| to.files.getPtr(o).* += from.files.get(o);
        }
    }
};

/// Something Chrome passes and we do not. `subtest` is null for a whole file.
pub const Loss = struct {
    url: []const u8,
    subtest: ?[]const u8,
    cause: []const u8,
};

pub const Comparison = struct {
    arena: std.mem.Allocator,
    areas: [checkout.areas.len]Area,
    causes: causes_mod.Causes,
    losses: std.ArrayList(Loss) = .empty,
    /// Tests that crash or hang our engine.
    broken: std.ArrayList(Record) = .empty,
    /// Tests whose process gave no result without a crash.
    without_result: std.ArrayList(Record) = .empty,

    pub fn init(arena: std.mem.Allocator) Comparison {
        var self: Comparison = .{ .arena = arena, .areas = undefined, .causes = .{ .arena = arena } };
        for (checkout.areas, &self.areas) |name, *area| area.* = .{ .name = name };
        return self;
    }

    pub fn add(self: *Comparison, zig: Record, chrome: Record) !void {
        if (!std.mem.eql(u8, zig.url, chrome.url) or zig.kind != chrome.kind) return error.DifferentTests;
        const name = checkout.areaOf(urls.split(zig.url).path[1..]) orelse return error.UnknownArea;
        const area = for (&self.areas) |*area| {
            if (std.mem.eql(u8, area.name, name)) break area;
        } else unreachable;
        area.files += 1;
        area.zig.count(zig);
        area.chrome.count(chrome);
        if ((zig.outcome == .unsupported) != (chrome.outcome == .unsupported)) return error.DifferentTests;
        if (zig.outcome == .unsupported) return;
        area.only_we_blank += @intFromBool(zig.blank and !chrome.blank);
        if (zig.isBroken()) try self.broken.append(self.arena, zig);
        if (zig.hasNoResult()) try self.without_result.append(self.arena, zig);

        const before = self.losses.items.len;
        if (zig.kind == .testharness and (zig.subtests.len > 0 or chrome.subtests.len > 0)) {
            try self.addSubtests(area, zig, chrome);
        } else {
            area.subtests += 1;
            area.zig.subtests_passed += @intFromBool(zig.outcome == .pass);
            area.chrome.subtests_passed += @intFromBool(chrome.outcome == .pass);
        }
        // Chrome may also be ahead only in how the file ends.
        const lost_file = chrome.outcome == .pass and zig.outcome != .pass and self.losses.items.len == before;
        if (lost_file) try self.lose(zig.url, null, try causes_mod.ofRecord(self.arena, zig));

        for (self.losses.items[before..], 0..) |loss, i| try self.causes.add(loss.url, loss.cause, 1, i == 0);
    }

    fn addSubtests(self: *Comparison, area: *Area, zig: Record, chrome: Record) !void {
        // Two subtests may have the same name. Then their order pairs them.
        const Slot = struct { zig: ?results.Subtest = null, chrome_passed: bool = false, name: []const u8 };
        var slots: std.StringArrayHashMapUnmanaged(Slot) = .empty;
        inline for (.{ chrome, zig }, .{ true, false }) |record, is_chrome| {
            var seen: std.StringArrayHashMapUnmanaged(usize) = .empty;
            for (record.subtests) |subtest| {
                const times = try seen.getOrPutValue(self.arena, subtest.name, 0);
                const key = try std.fmt.allocPrint(self.arena, "{d} {s}", .{ times.value_ptr.*, subtest.name });
                times.value_ptr.* += 1;
                const slot = try slots.getOrPutValue(self.arena, key, .{ .name = subtest.name });
                if (is_chrome) slot.value_ptr.chrome_passed = subtest.status == .pass else slot.value_ptr.zig = subtest;
            }
        }
        area.subtests += slots.count();
        for (slots.values()) |slot| {
            const passed = if (slot.zig) |s| s.status == .pass else false;
            area.zig.subtests_passed += @intFromBool(passed);
            area.chrome.subtests_passed += @intFromBool(slot.chrome_passed);
            if (passed or !slot.chrome_passed) continue;
            const cause = if (slot.zig) |s| switch (s.status) {
                .pass => unreachable,
                .fail => try causes_mod.ofMessage(self.arena, zig.url, s.message),
                .timeout, .notrun => "subtest did not finish",
                .precondition_failed => "subtest found a precondition missing",
            } else try causes_mod.ofRecord(self.arena, zig);
            try self.lose(zig.url, slot.name, cause);
        }
    }

    fn lose(self: *Comparison, url: []const u8, subtest: ?[]const u8, cause: []const u8) !void {
        try self.losses.append(self.arena, .{ .url = url, .subtest = subtest, .cause = cause });
    }

    /// The table, the broken pages and the causes, for a person.
    pub fn write(self: *Comparison, w: *std.Io.Writer, max_causes: usize) !void {
        try w.writeAll(
            \\"runnable" leaves out tests that this runner supports in no browser.
            \\"blank" are our passes with an empty picture, "only ours" those where Chrome's is not empty.
            \\"with error" are our passes where the page had a script error that nothing caught.
            \\
            \\| area | tests | runnable | ours pass | Chrome pass | ours timeout/crash | Chrome timeout/crash | subtests | ours pass | Chrome pass | blank | only ours | with error |
            \\|---|---|---|---|---|---|---|---|---|---|---|---|---|
            \\
        );
        var total: Area = .{ .name = "all" };
        for (&self.areas) |area| {
            area.addTo(&total);
            if (area.files > 0) try writeRow(w, area);
        }
        try writeRow(w, total);
        try w.print("\n{d} of our {d} passes say little: blank, with an error, or both.\n", .{ total.zig.doubtful, total.zig.files.get(.pass) });

        try w.print("\n{d} pages crash or hang our engine:\n", .{self.broken.items.len});
        for (self.broken.items) |record| try w.print("  {t}: {s}: {s}\n", .{ record.outcome, record.url, record.reason });

        try w.print("\n{d} pages gave no result although our engine did not crash, which may be the runner's fault:\n", .{self.without_result.items.len});
        for (self.without_result.items) |record| try w.print("  {s}: {s}\n", .{ record.url, record.reason });

        const ranked = try self.causes.ranked();
        try w.print("\n{d} losses with {d} causes (files, files where it comes first, subtests, cause, shortest example):\n", .{ self.losses.items.len, ranked.len });
        for (ranked[0..@min(max_causes, ranked.len)]) |cause| {
            try w.print("  {d}\t{d}\t{d}\t{s}\t{s}\n", .{ cause.files, cause.first_in, cause.lost, cause.text, cause.example });
        }
    }
};

fn writeRow(w: *std.Io.Writer, area: Area) !void {
    try w.print("| {s} | {d} | {d} | {d} | {d} | {d}/{d} | {d}/{d} | {d} | {d} | {d} | {d} | {d} | {d} |\n", .{
        area.name,
        area.files,
        area.files - area.zig.files.get(.unsupported),
        area.zig.files.get(.pass),
        area.chrome.files.get(.pass),
        area.zig.files.get(.timeout),
        area.zig.files.get(.crash),
        area.chrome.files.get(.timeout),
        area.chrome.files.get(.crash),
        area.subtests,
        area.zig.subtests_passed,
        area.chrome.subtests_passed,
        area.zig.blank,
        area.only_we_blank,
        area.zig.uncaught,
    });
}

/// A disposition covers exactly one lost pass. Occurrences start at zero for
/// repeated subtest names. Missing evidence can never be waived.
pub const Disposition = struct {
    url: []const u8,
    subtest: ?[]const u8 = null,
    occurrence: usize = 0,
    reason: []const u8,
};

const Cases = std.StringHashMapUnmanaged(results.Status);
fn cases(a: std.mem.Allocator, record: Record) !Cases {
    var counts: std.StringHashMapUnmanaged(usize) = .empty;
    var map: Cases = .empty;
    for (record.subtests) |s| {
        const n = (try counts.getOrPutValue(a, s.name, 0)).value_ptr;
        try map.put(a, try std.fmt.allocPrint(a, "{d} {s}", .{ n.*, s.name }), s.status);
        n.* += 1;
    }
    return map;
}

fn lost(allowed: []const Disposition, url: []const u8, key: ?[]const u8) !void {
    for (allowed) |d| {
        if (!std.mem.eql(u8, d.url, url) or std.mem.trim(u8, d.reason, &std.ascii.whitespace).len == 0) continue;
        const sub = key orelse {
            if (d.subtest == null and d.occurrence == 0) return;
            continue;
        };
        const space = std.mem.indexOfScalar(u8, sub, ' ').?;
        if (d.subtest != null and std.mem.eql(u8, sub[space + 1 ..], d.subtest.?) and
            d.occurrence == try std.fmt.parseInt(usize, sub[0..space], 10)) return;
    }
    return error.LostPass;
}

fn evaluateCase(a: std.mem.Allocator, records: [4]Record, allowed: []const Disposition) !void {
    const old, const reference, const now, const chrome = records;
    for (records) |r| if (r.kind != old.kind or !std.mem.eql(u8, r.url, old.url)) return error.DifferentTests;
    if (now.outcome == .unsupported or chrome.outcome == .unsupported) {
        if (now.outcome != chrome.outcome or old.outcome != .unsupported or reference.outcome != .unsupported) return error.Unsupported;
        return;
    }
    if ((now.hasNoResult() and !old.hasNoResult()) or (chrome.hasNoResult() and !reference.hasNoResult())) return error.MissingResult;
    if ((now.isBroken() and !old.isBroken()) or (chrome.isBroken() and !reference.isBroken())) return error.BrokenBrowser;
    if (now.blank and (!old.blank or (reference.blank and !chrome.blank))) return error.NewBlank;
    if (now.outcome == .pass and now.uncaught != null and !(old.outcome == .pass and old.uncaught != null)) return error.UncaughtPass;
    if (old.outcome == .pass and now.outcome != .pass) try lost(allowed, old.url, null);
    const left = try cases(a, old);
    const right = try cases(a, reference);
    const ours = try cases(a, now);
    const theirs = try cases(a, chrome);
    var it = left.iterator();
    while (it.next()) |s| {
        const key = s.key_ptr.*;
        const status = ours.get(key) orelse return error.MissingSubtest;
        if (s.value_ptr.* == .pass and status != .pass) try lost(allowed, old.url, key);
    }
    var refs = right.keyIterator();
    while (refs.next()) |k| if (!theirs.contains(k.*)) return error.MissingSubtest;
    var ours_it = ours.keyIterator();
    while (ours_it.next()) |k| if (!theirs.contains(k.*) and !left.contains(k.*)) return error.OneSided;
    var theirs_it = theirs.keyIterator();
    while (theirs_it.next()) |k| if (!ours.contains(k.*) and !right.contains(k.*)) return error.OneSided;
}

/// Reports are sorted by URL. Read in lockstep so that truncation, duplicate
/// records and a missing row on both sides all fail.
pub fn evaluate(a: std.mem.Allocator, reports: *[4]results.Reader, allowed: []const Disposition) !void {
    for (reports, [_]results.Browser{ .zig, .chrome, .zig, .chrome }) |reader, browser| {
        if (reader.header.browser != browser or !std.mem.eql(u8, reader.header.filter, reports[0].header.filter)) return error.DifferentTests;
    }
    var previous: ?[]const u8 = null;
    while (try reports[0].next(a)) |old| {
        if (previous) |url| if (!std.mem.lessThan(u8, url, old.url)) return error.OutOfOrder;
        previous = old.url;
        errdefer std.debug.print("regression at {s}\n", .{old.url});
        var records: [4]Record = undefined;
        records[0] = old;
        for (reports[1..], records[1..]) |*reader, *record| record.* = try reader.next(a) orelse return error.MissingResult;
        try evaluateCase(a, records, allowed);
    }
    if (previous == null) return error.EmptyReport;
    for (reports[1..]) |*reader| if (try reader.next(a) != null) return error.DifferentTests;
}

test "a new blank, uncaught pass, unsupported or missing result fails independently" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ok: Record = .{ .url = "/dom/a", .kind = .reftest, .outcome = .pass };
    var now = ok;
    now.blank = true;
    try std.testing.expectError(error.NewBlank, evaluateCase(a, .{ ok, ok, now, ok }, &.{}));
    try std.testing.expectError(error.NewBlank, evaluateCase(a, .{ ok, ok, now, now }, &.{}));
    try std.testing.expectError(error.NewBlank, evaluateCase(a, .{ now, now, now, ok }, &.{}));
    try evaluateCase(a, .{ now, ok, now, ok }, &.{});
    now = ok;
    now.uncaught = "exception";
    try std.testing.expectError(error.UncaughtPass, evaluateCase(a, .{ ok, ok, now, ok }, &.{}));
    now = ok;
    now.outcome = .unsupported;
    try std.testing.expectError(error.Unsupported, evaluateCase(a, .{ ok, ok, now, now }, &.{}));
    now.outcome = .fail;
    try std.testing.expectError(error.LostPass, evaluateCase(a, .{ ok, ok, now, ok }, &.{}));
    try evaluateCase(a, .{ ok, ok, now, ok }, &.{.{ .url = ok.url, .reason = "upstream correction" }});
    now.reason = results.no_result ++ "closed";
    try std.testing.expectError(error.MissingResult, evaluateCase(a, .{ ok, ok, now, ok }, &.{}));
}

test "a failing page must not turn into a broken process on either side" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const old: Record = .{ .url = "/dom/a", .kind = .reftest, .outcome = .fail };
    var broken = old;
    broken.outcome = .crash;
    try std.testing.expectError(error.BrokenBrowser, evaluateCase(a, .{ old, old, broken, old }, &.{}));
    broken.outcome = .timeout;
    broken.reason = results.never_ended;
    try std.testing.expectError(error.BrokenBrowser, evaluateCase(a, .{ old, old, old, broken }, &.{}));
    broken.reason = results.computed_too_long;
    try std.testing.expectError(error.BrokenBrowser, evaluateCase(a, .{ old, old, broken, old }, &.{}));
}

test "a disposition for one occurrence cannot hide a lost sibling or missing evidence" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const pass: results.Subtest = .{ .name = "same", .status = .pass };
    const fail: results.Subtest = .{ .name = "same", .status = .fail };
    const old: Record = .{ .url = "/dom/t", .kind = .testharness, .outcome = .fail, .subtests = &.{ fail, pass } };
    var now = old;
    now.subtests = &.{ fail, fail };
    var d: Disposition = .{ .url = old.url, .subtest = "same", .reason = "invalid assertion" };
    try std.testing.expectError(error.LostPass, evaluateCase(a, .{ old, old, now, old }, &.{d}));
    d.occurrence = 1;
    try evaluateCase(a, .{ old, old, now, old }, &.{d});
    now.subtests = &.{fail};
    try std.testing.expectError(error.MissingSubtest, evaluateCase(a, .{ old, old, now, old }, &.{d}));
    try std.testing.expectError(error.OneSided, evaluateCase(a, .{ now, now, old, now }, &.{}));
}

test "only Reticle blank counts the right page, independently of other pages" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const blank: Record = .{ .url = "/dom/a.html", .kind = .reftest, .outcome = .pass, .blank = true };
    var visible = blank;
    visible.blank = false;
    for ([_]Record{ visible, blank }, [_]usize{ 1, 0 }) |chrome, expected| {
        var comparison: Comparison = .init(arena.allocator());
        try comparison.add(blank, chrome);
        for (comparison.areas) |area| {
            if (std.mem.eql(u8, area.name, "dom")) {
                try std.testing.expectEqual(expected, area.only_we_blank);
                break;
            }
        } else return error.MissingArea;
    }
}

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
    /// XML documents that would pass if our browser read them as HTML.
    as_html: usize = 0,

    fn addTo(self: Area, total: *Area) void {
        total.files += self.files;
        total.subtests += self.subtests;
        total.only_we_blank += self.only_we_blank;
        total.as_html += self.as_html;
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
        area.as_html += @intFromBool(zig.as_html == .pass);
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
            \\"as HTML" are XML documents that would pass if our browser read them as HTML.
            \\
            \\| area | tests | runnable | ours pass | Chrome pass | ours timeout/crash | Chrome timeout/crash | subtests | ours pass | Chrome pass | blank | only ours | with error | as HTML |
            \\|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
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
    try w.print("| {s} | {d} | {d} | {d} | {d} | {d}/{d} | {d}/{d} | {d} | {d} | {d} | {d} | {d} | {d} | {d} |\n", .{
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
        area.as_html,
    });
}

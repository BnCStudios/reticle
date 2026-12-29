//! What a benchmark measures and in which order. All of it is fixed before the
//! first clock starts, and a reader can work it out again.

const std = @import("std");
const interactions = @import("../interactions.zig");
const judge = @import("../judge.zig");
const pages = @import("../pages.zig");
const Side = @import("../report.zig").Side;

pub const Kind = enum { static, interaction };

pub const Page = struct {
    page: []const u8,
    kind: Kind,
    /// Of the document and the input, see `fixtureHash`.
    fixture_sha256: [64]u8,
};

pub const LeftOut = struct { page: []const u8, reason: []const u8 };

/// The halves of one engine's blocks. Comparing them shows how much two equal
/// things differ here.
pub const Arm = enum { a, b };

/// Which browser a block runs.
pub const Turn = struct { engine: Side, arm: Arm };

/// ABBA for the browsers, and for the halves of each of them.
const turns = [8]Turn{
    .{ .engine = .chrome, .arm = .a }, .{ .engine = .zig, .arm = .a },
    .{ .engine = .zig, .arm = .b },    .{ .engine = .chrome, .arm = .b },
    .{ .engine = .zig, .arm = .b },    .{ .engine = .chrome, .arm = .b },
    .{ .engine = .chrome, .arm = .a }, .{ .engine = .zig, .arm = .a },
};

pub fn turn(index: usize) Turn {
    return turns[index % turns.len];
}

pub const Section = enum { cold, warm, memory };

/// What a browser has done when its memory is read. Each includes the ones before.
pub const Scenario = enum { ready_idle, one_page, every_page, every_page_repeated };

/// Every block is a new process with a new, empty profile.
pub const Plan = struct {
    seed: u64,
    /// Launches for each page and browser. Each is a block with one round.
    cold_rounds: u32,
    /// For both browsers together.
    warm_blocks: u32,
    /// The first rounds of a warm block, which are kept but not counted.
    warmup_rounds: u32,
    /// Counted rounds for each page in a warm block.
    warm_rounds: u32,
    /// Processes of each browser.
    memory_runs: u32,
    /// Visits to every page in one of them.
    memory_passes: u32,
    pages: []const Page,
    left_out: []const LeftOut,

    pub const Problem = error{ UnevenBlocks, NothingPlanned, TooLarge };

    /// Both browsers and both of their halves must get equally many blocks.
    pub fn check(self: Plan) Problem!void {
        if (self.cold_rounds % 2 != 0 or self.warm_blocks % 4 != 0 or self.memory_runs % 2 != 0) return error.UnevenBlocks;
        if (self.cold_rounds > 10_000 or self.warm_blocks > 10_000 or self.warm_rounds > 10_000 or self.warmup_rounds > 10_000 or
            self.memory_runs > 10_000 or self.memory_passes > 1000 or self.pages.len > 1000) return error.TooLarge;
        if (self.pages.len == 0 or (self.cold_rounds == 0 and self.warm_blocks == 0 and self.memory_runs == 0)) return error.NothingPlanned;
        if (self.warm_blocks > 0 and self.warm_rounds == 0) return error.NothingPlanned;
        if (self.memory_runs > 0 and self.memory_passes < 2) return error.NothingPlanned;
    }

    /// The pages of a cold start are the ones both browsers get by the same message.
    pub fn coldPages(self: Plan, arena: std.mem.Allocator) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (self.pages) |p| if (p.kind == .static) try out.append(arena, p.page);
        return out.items;
    }

    pub fn blocks(self: Plan, section: Section) usize {
        var static: usize = 0;
        for (self.pages) |p| static += @intFromBool(p.kind == .static);
        return switch (section) {
            .cold => static * self.cold_rounds * 2,
            .warm => self.warm_blocks,
            .memory => self.memory_runs * 2,
        };
    }

    /// Page indices to visit after the scenario before, so that every page has
    /// been visited equally often at the last two.
    pub fn memoryVisits(self: Plan, arena: std.mem.Allocator, scenario: Scenario) ![]const usize {
        var out: std.ArrayList(usize) = .empty;
        const passes: usize = if (scenario == .every_page_repeated) self.memory_passes - 1 else 1;
        for (0..passes) |_| for (0..self.pages.len) |page| {
            const wanted = switch (scenario) {
                .ready_idle => false,
                .one_page => page == 0,
                .every_page => page != 0,
                .every_page_repeated => true,
            };
            if (wanted) try out.append(arena, page);
        };
        return out.items;
    }

    /// Page indices for one round, shuffled the same way for the same numbers.
    /// No page follows itself, because a browser may restore what input did.
    pub fn order(self: Plan, arena: std.mem.Allocator, len: usize, stream: u64, previous: ?usize) ![]usize {
        const out = try arena.alloc(usize, len);
        for (out, 0..) |*index, i| index.* = i;
        var prng: std.Random.DefaultPrng = .init(self.seed ^ (stream *% 0x9e37_79b9_7f4a_7c15));
        prng.random().shuffle(usize, out);
        if (len > 1 and previous != null and out[0] == previous.?) std.mem.swap(usize, &out[0], &out[len - 1]);
        return out;
    }
};

/// One result of the comparison that was made before the clock started.
pub const Row = struct { page: []const u8, slice: judge.Slice, status: judge.Status };

pub const Selection = struct { pages: []const Page, left_out: []const LeftOut };

/// Only pages where both browsers did the same work can be timed.
pub fn select(arena: std.mem.Allocator, rows: []const Row) !Selection {
    var chosen: std.ArrayList(Page) = .empty;
    var left_out: std.ArrayList(LeftOut) = .empty;
    for (&pages.all) |*p| {
        if (try whyNot(arena, rows, p.id, &judge.static_slices, false)) |reason| {
            try left_out.append(arena, .{ .page = p.id, .reason = reason });
        } else try chosen.append(arena, .{ .page = p.id, .kind = .static, .fixture_sha256 = fixtureHash(p.id).? });
    }
    for (&interactions.all) |*item| {
        const reason = try whyNot(arena, rows, item.id, item.slices(), true) orelse if (loadsAnother(item))
            "its input loads another document, which reaches the two browsers by different routes"
        else {
            try chosen.append(arena, .{ .page = item.id, .kind = .interaction, .fixture_sha256 = fixtureHash(item.id).? });
            continue;
        };
        try left_out.append(arena, .{ .page = item.id, .reason = reason });
    }
    return .{ .pages = chosen.items, .left_out = left_out.items };
}

fn whyNot(arena: std.mem.Allocator, rows: []const Row, page: []const u8, slices: []const judge.Slice, input: bool) !?[]const u8 {
    var equal: usize = 0;
    for (slices) |slice| {
        const status = for (rows) |row| {
            if (row.slice == slice and std.mem.eql(u8, row.page, page)) break row.status;
        } else return try std.fmt.allocPrint(arena, "{t} was not compared", .{slice});
        switch (status) {
            .equal => equal += 1,
            .input_independent => if (!input) return try std.fmt.allocPrint(arena, "{t} is {t}", .{ slice, status }),
            .different, .unsupported, .@"error" => return try std.fmt.allocPrint(arena, "{t} is {t}", .{ slice, status }),
        }
    }
    return if (equal == 0) "the input changes nothing" else null;
}

/// A new fragment stays in the same document.
fn loadsAnother(item: *const interactions.Interaction) bool {
    const lands = item.lands orelse return false;
    return !(std.mem.startsWith(u8, lands, "/") and std.mem.startsWith(u8, lands[1..], item.id) and
        lands.len > item.id.len + 1 and lands[item.id.len + 1] == '#');
}

/// SHA-256 of what a page is made of here, or null when there is no such page.
pub fn fixtureHash(id: []const u8) ?[64]u8 {
    var buffer: [256]u8 = undefined;
    var hashing: std.Io.Writer.Hashing(std.crypto.hash.sha2.Sha256) = .init(&buffer);
    const w = &hashing.writer;
    if (pages.find(id)) |p| {
        w.writeAll(p.html) catch return null;
    } else if (interactions.find(id)) |item| {
        w.writeAll(item.html) catch return null;
        w.writeByte(0) catch return null;
        std.json.Stringify.value(item.steps, .{}, w) catch return null;
    } else return null;
    w.flush() catch return null;
    return std.fmt.bytesToHex(hashing.hasher.finalResult(), .lower);
}

//! A detached size-feedback and publication test, not general CSS layout.
const std = @import("std");
const work = @import("worklist");
const Principal = @FieldType(work.FactChange, "principal");
const g = 81;
const width = 400;
const height = 160;

fn id(v: u32) work.Id {
    return .{ .generation = g, .value = v };
}

const Box = struct {
    border_px64: u32,
    content_left_px64: u32,
    content_px64: u32,
    right_px64: u32,

    fn same(self: Box, other: Box) bool {
        return std.meta.eql(self, other);
    }

    fn principal(self: Box) Principal {
        return .{ .single = .{ .inline_extent = .{ .used_content_px64 = self.content_px64 } } };
    }
};

fn measure(padded: bool, quarter_step: u32) Box {
    // Narrow owned row: one 60% flex:none border-box child, zero min-width,
    // no scrolling or fragmentation; remaining row width is the neighbor.
    // This conversion matches the separately measured Chromium sizing lane.
    const row: u32 = (if (padded) @as(u32, 187) else 167) * 64 + quarter_step * 16;
    const product: f32 = 60.0 * @as(f32, @floatFromInt(row));
    const outer: u32 = @intFromFloat(product / 100.0);
    const inset: u32 = if (padded) (2 + 4) * 64 else 0;
    return .{ .border_px64 = outer, .content_left_px64 = inset, .content_px64 = outer - 2 * inset, .right_px64 = outer };
}

fn makeState(box: Box) !work.Worklist {
    return work.Worklist.init(.{ .generation = g, .scope = .complete_nearest_first, .root_font_px64 = 16 * 64 }, 1, &.{
        .{ .id = id(1), .fact = .{ .generation = g, .containment = .inline_size, .writing_mode = .horizontal, .principal = box.principal() } },
        .{ .id = id(2), .parent = id(1), .fact = .{ .generation = g, .containment = .none, .writing_mode = .horizontal, .principal = .absent } },
        .{ .id = id(3), .fact = .{ .generation = g, .containment = .inline_size, .writing_mode = .horizontal, .principal = measure(false, 0).principal() } },
        .{ .id = id(4), .parent = id(3), .fact = .{ .generation = g, .containment = .none, .writing_mode = .horizontal, .principal = .absent } },
    }, &.{
        .{ .subject = id(2), .rule = id(5), .source_order = 0, .layer_rank = null, .prelude = "(width >= 100.25px)" },
        .{ .subject = id(4), .rule = id(6), .source_order = 1, .layer_rank = null, .prelude = "(width >= 100.25px)" },
    });
}

fn snap(v: u32) u32 {
    return (v + 32) / 64;
}

const Hit = enum { host, target, neighbor, none };
const Frame = struct {
    seq: u64,
    box: Box,
    row_right_px64: u32,
    on: bool,
    evaluations: usize,
    changes: usize,
    digest: [32]u8,

    fn hit(self: Frame, seq: u64, x: u32, y: u32) !Hit {
        if (self.seq != seq) return error.Stale;
        if (y >= 20 or x >= snap(self.row_right_px64)) return .none;
        if (x >= snap(self.box.right_px64)) return .neighbor;
        if (self.on and x >= snap(self.box.content_left_px64) and x < snap(self.box.content_left_px64 + self.box.content_px64)) return .target;
        return .host;
    }
};

fn fill(buf: []u8, x0: u32, x1: u32, color: [3]u8) void {
    for (0..20) |y| for (x0..x1) |x| {
        buf[(y * width + x) * 3 ..][0..3].* = color;
    };
}

fn paint(a: std.mem.Allocator, frame: *Frame, padded: bool) !void {
    const pixels = try a.alloc(u8, width * height * 3);
    defer a.free(pixels);
    @memset(pixels, 255);
    const b = frame.box;
    const outer = snap(b.border_px64);
    const left = snap(b.content_left_px64);
    const right = snap(b.content_left_px64 + b.content_px64);
    if (padded) {
        fill(pixels, 0, 2, .{ 0, 0, 0 });
        fill(pixels, outer - 2, outer, .{ 0, 0, 0 });
    }
    fill(pixels, left, right, if (frame.on) .{ 0, 255, 0 } else .{ 255, 0, 0 });
    fill(pixels, snap(b.right_px64), snap(frame.row_right_px64), .{ 0, 0, 255 });
    std.crypto.hash.sha2.Sha256.hash(pixels, &frame.digest, .{});
}

fn solve(a: std.mem.Allocator, current: *?work.Worklist, published: *?Frame, padded: bool, step: u32, fault: bool) !void {
    const measured = measure(padded, step);
    var w: work.Worklist = undefined;
    var evaluated: usize = 0;
    var changes: usize = 0;
    if (current.*) |*old| {
        w = old.*;
        const receipt = try w.apply(.{ .generation = g, .base = w.seq, .next = w.seq + 1, .box_changes = &.{
            .{ .container = id(1), .principal = measured.principal() },
        } });
        evaluated = receipt.evaluations;
        changes = receipt.changed;
        if ((try w.get(id(4), id(6))) != .does_not_match) return error.UnrelatedQueryChanged;
    } else w = try makeState(measured);
    if ((try w.auditFull()).evaluations != 2) return error.BadAudit;

    const on = (try w.get(id(2), id(5))) == .matches;
    // Check the independent sizing input against the final layout result
    // before committing either state. Fault changes only 1/64 CSS px:
    // a projected screenshot guard alone would not see it.
    var final = measure(padded, step);
    if (fault) final.content_px64 += 1;
    if (!measured.same(final)) return error.ExtentMismatch;
    var frame: Frame = .{
        .seq = w.seq,
        .box = final,
        .row_right_px64 = (if (padded) @as(u32, 187) else 167) * 64 + step * 16,
        .on = on,
        .evaluations = evaluated,
        .changes = changes,
        .digest = undefined,
    };
    try paint(a, &frame, padded);
    current.* = w;
    published.* = frame;
}

pub fn main(proc: std.process.Init) !void {
    for ([_]bool{ false, true }) |padded| {
        var w: ?work.Worklist = null;
        var frame: ?Frame = null;
        for ([_]u32{ 0, 1, 0, 0 }, 0..) |step, i| {
            if (i == 1) {
                const before = frame.?;
                if (solve(proc.gpa, &w, &frame, padded, step, true)) |_| return error.FailedToAbort else |err| {
                    if (err != error.ExtentMismatch) return err;
                }
                if (w.?.seq != before.seq or !std.meta.eql(before, frame.?)) return error.FailedToRollBack;
                if ((try w.?.get(id(2), id(5))) != .does_not_match) return error.FailedToRollBack;
            }
            try solve(proc.gpa, &w, &frame, padded, step, false);
            const f = frame.?;
            const x = snap(f.box.content_left_px64) + 20;
            const nb = snap(f.box.right_px64);
            if (i > 0) {
                if (f.hit(f.seq - 1, x, 10)) |_| return error.AcceptedStale else |err| {
                    if (err != error.Stale) return err;
                }
            }
            std.debug.print("{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{s}\t{s}\t{s}\t{s}\t{d}\t{d}\n", .{
                @intFromBool(padded),        step,                              f.seq,                                  f.box.content_px64,                   f.box.border_px64, f.box.content_left_px64, f.box.right_px64,
                if (f.on) "lime" else "red", @tagName(try f.hit(f.seq, x, 10)), @tagName(try f.hit(f.seq, nb + 1, 10)), std.fmt.bytesToHex(f.digest, .lower), f.evaluations,     f.changes,
            });
        }
    }
}

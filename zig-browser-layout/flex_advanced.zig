//! Bounded CSS flex flexible-length resolution. Sizes are box extents in
//! 1/64 CSS pixel; callers reject unsupported intrinsic or paint geometries.
const std = @import("std");
const gap_rules = @import("gap_rule_geometry.zig");
const legacy = @import("flex_row.zig");
const max = legacy.max_items;
pub const Error = legacy.Error;

pub const Direction = enum { row, row_reverse, column, column_reverse };
pub const ContentAlign = enum { stretch, start, end, center, space_between, space_around, space_evenly };

pub const Settings = struct {
    main: ?u32,
    cross: ?u32,
    main_gap: u32 = 0,
    cross_gap: u32 = 0,
    wrap: bool = false,
    reverse: bool = false,
    cross_reverse: bool = false,
    justify: ContentAlign = .start,
    align_content: ContentAlign = .stretch,
    allow_visible_main_overflow: bool = false,
    allow_distributed_visible_main_overflow: bool = false,
    /// Use the stock browser's positive distributed used-value ticks
    /// only for a previously owned passive fixed-size group.
    stock_passive_distribution: bool = false,
    align_items: legacy.Align = .stretch,
};

pub const Item = struct {
    base: u32,
    inner_base: u32,
    min_main: u32,
    max_main: u32,
    cross: u32,
    cross_auto: bool,
    first_baseline: ?u32 = null,
    grow: f64,
    shrink: f64,
    order: i32,
    main_before: u32,
    main_after: u32,
    auto_main_before: bool = false,
    auto_main_after: bool = false,
    cross_before: u32,
    cross_after: u32,
    alignment_override: ?legacy.Align,
};

pub const Slot = struct { main: u32, cross: u32, main_size: u32, cross_size: u32 };
pub const Result = struct { main: u32, cross: u32 };
const Line = struct { lo: usize, hi: usize, main: u32, cross: u32, baseline: u32 };

fn clamp(item: Item, n: f64) f64 {
    return @min(@max(n, @as(f64, @floatFromInt(item.min_main))), @as(f64, @floatFromInt(item.max_main)));
}

fn hypothetical(item: Item) u32 {
    return @min(@max(item.base, item.min_main), item.max_main);
}

fn fixed(n: f64) Error!u32 {
    if (!std.math.isFinite(n) or n < -0.000001 or n > 33554432) return error.UnsupportedFlexOverflow;
    return @intFromFloat(@max(0, @round(n)));
}

fn lineSizes(items: []const Item, order: []const usize, axis: u32, gap_px: u32, allow_visible_main_overflow: bool, output: *[max]u32) Error!u32 {
    var targets: [max]f64 = undefined;
    var frozen: [max]bool = @splat(false);
    var hypothetical_total: u64 = @as(u64, gap_px) * (order.len - 1);
    var external = hypothetical_total;
    for (order) |index| {
        const item = items[index];
        const margins = @as(u64, item.main_before) + item.main_after;
        hypothetical_total += @as(u64, hypothetical(item)) + margins;
        external += margins;
    }
    const growing = hypothetical_total < axis;
    const available: f64 = @as(f64, @floatFromInt(axis)) - @as(f64, @floatFromInt(external));
    var initial = available;
    for (order, 0..) |index, i| {
        const item = items[index];
        const factor = if (growing) item.grow else item.shrink;
        const hypo = hypothetical(item);
        frozen[i] = factor == 0 or (if (growing) item.base > hypo else item.base < hypo);
        targets[i] = @floatFromInt(if (frozen[i]) hypo else item.base);
        initial -= targets[i];
    }
    for (0..order.len + 1) |_| {
        var remaining = available;
        var sum_factors: f64 = 0;
        var sum_weights: f64 = 0;
        var active: usize = 0;
        for (order, 0..) |index, i| {
            const item = items[index];
            remaining -= if (frozen[i]) targets[i] else @as(f64, @floatFromInt(item.base));
            if (frozen[i]) continue;
            active += 1;
            const factor = if (growing) item.grow else item.shrink;
            sum_factors += factor;
            sum_weights += if (growing) factor else factor * @as(f64, @floatFromInt(item.inner_base));
        }
        if (active == 0) break;
        if (sum_factors < 1 and @abs(initial * sum_factors) < @abs(remaining)) remaining = initial * sum_factors;
        var violations: [max]f64 = undefined;
        var total: f64 = 0;
        for (order, 0..) |index, i| {
            if (frozen[i]) continue;
            const item = items[index];
            const weighted = if (growing) item.grow else item.shrink * @as(f64, @floatFromInt(item.inner_base));
            const raw = @as(f64, @floatFromInt(item.base)) + if (sum_weights > 0) remaining * weighted / sum_weights else 0;
            targets[i] = clamp(item, raw);
            violations[i] = targets[i] - raw;
            total += violations[i];
        }
        var frozen_any = false;
        for (order, 0..) |_, i| {
            if (frozen[i]) continue;
            if (@abs(total) < 0.000001 or (total > 0 and violations[i] > 0) or (total < 0 and violations[i] < 0)) {
                frozen[i] = true;
                frozen_any = true;
            }
        }
        if (!frozen_any) return error.InvalidFlex;
    } else return error.InvalidFlex;
    var occupied = external;
    for (order, 0..) |j, i| {
        output[j] = try fixed(targets[i]);
        occupied += output[j];
    }
    if (occupied > axis and !allow_visible_main_overflow) return error.UnsupportedFlexOverflow;
    if (occupied > 33554432) return error.FlexLimit;
    return @intCast(occupied);
}

fn offset(alignment_override: ContentAlign, free: u32, n: usize, i: usize) f64 {
    const total: f64 = @floatFromInt(free);
    const count: f64 = @floatFromInt(n);
    const index: f64 = @floatFromInt(i);
    return switch (alignment_override) {
        .stretch, .start => 0,
        .end => total,
        .center => total / 2,
        .space_between => if (n > 1) total * index / (count - 1) else 0,
        .space_around => total * (index + 0.5) / count,
        .space_evenly => total * (index + 1) / (count + 1),
    };
}

fn isDistributed(value: ContentAlign) bool {
    return value == .space_between or value == .space_around or value == .space_evenly;
}

fn fixedStart(n: f64, stock_distributed: bool) Error!u32 {
    return fixed(if (stock_distributed) @floor(n) else n);
}

pub fn place(items: []const Item, settings: Settings, output: []Slot) Error!Result {
    return placeMeasured(items, settings, output, {}, existingCross);
}

fn existingCross(_: void, _: usize, _: u32, measured: u32) Error!u32 {
    return measured;
}

/// The caller can reflow inline content at its resolved main size before
/// collecting line cross sizes and applying stretch/baseline alignment.
pub fn placeMeasured(items: []const Item, settings: Settings, output: []Slot, context: anytype, comptime measureCross: anytype) !Result {
    return placeMeasuredObserved(items, settings, output, context, measureCross, null);
}

pub fn placeMeasuredObserved(items: []const Item, settings: Settings, output: []Slot, context: anytype, comptime measureCross: anytype, observation: ?*gap_rules.FlexLines) !Result {
    if (items.len > max or output.len < items.len) return error.FlexLimit;
    if (items.len == 0) return .{ .main = settings.main orelse 0, .cross = settings.cross orelse 0 };
    var ordered: [max]usize = undefined;
    var auto_main: u64 = @as(u64, settings.main_gap) * (items.len - 1);
    for (items, 0..) |item, index| {
        if (item.min_main > item.max_main or !std.math.isFinite(item.grow) or !std.math.isFinite(item.shrink) or
            item.grow < 0 or item.shrink < 0 or
            (item.auto_main_before and item.main_before != 0) or
            (item.auto_main_after and item.main_after != 0)) return error.InvalidFlex;
        auto_main += @as(u64, hypothetical(item)) + item.main_before + item.main_after;
        var at = index;
        while (at > 0 and items[ordered[at - 1]].order > item.order) : (at -= 1)
            ordered[at] = ordered[at - 1];
        ordered[at] = index;
    }
    if (auto_main > 33554432) return error.FlexLimit;
    const main = settings.main orelse @as(u32, @intCast(auto_main));
    var measured: [max]u32 = undefined;
    var measured_cross: [max]u32 = undefined;
    var lines: [max]Line = undefined;
    var used_lines: usize = 0;
    var cross_natural: u64 = 0;
    var lo: usize = 0;
    while (lo < items.len) {
        var hi = lo;
        var hypothesized: u64 = 0;
        var line_cross: u64 = 0;
        var baseline_start: u64 = 0;
        var baseline_end: u64 = 0;
        while (hi < items.len) : (hi += 1) {
            const item = items[ordered[hi]];
            const next = hypothesized + hypothetical(item) + item.main_before + item.main_after + (if (hi == lo) @as(u32, 0) else settings.main_gap);
            if (settings.wrap and hi != lo and next > main) break;
            hypothesized = next;
        }
        const distributed = settings.justify == .space_between or settings.justify == .space_around or settings.justify == .space_evenly;
        const admits_end_overflow = !settings.wrap and !settings.reverse and
            ((settings.allow_visible_main_overflow and settings.justify == .start) or
                (settings.allow_distributed_visible_main_overflow and distributed));
        const occupied = try lineSizes(items, ordered[lo..hi], main, settings.main_gap, admits_end_overflow, &measured);
        for (ordered[lo..hi]) |index| {
            const item = items[index];
            const cross_i = try measureCross(context, index, measured[index], item.cross);
            measured_cross[index] = cross_i;
            line_cross = @max(line_cross, @as(u64, cross_i) + item.cross_before + item.cross_after);
            if ((item.alignment_override orelse settings.align_items) == .baseline) {
                const baseline = item.first_baseline orelse return error.InvalidFlex;
                if (baseline > cross_i or settings.cross_reverse) return error.InvalidFlex;
                baseline_start = @max(baseline_start, @as(u64, item.cross_before) + baseline);
                baseline_end = @max(baseline_end, @as(u64, cross_i - baseline) + item.cross_after);
            }
        }
        line_cross = @max(line_cross, baseline_start + baseline_end);
        if (line_cross > 33554432) return error.FlexLimit;
        lines[used_lines] = .{ .lo = lo, .hi = hi, .main = occupied, .cross = @intCast(line_cross), .baseline = @intCast(baseline_start) };
        cross_natural += line_cross + (if (used_lines == 0) @as(u32, 0) else settings.cross_gap);
        used_lines += 1;
        lo = hi;
    }
    if (cross_natural > 33554432) return error.FlexLimit;
    const cross = settings.cross orelse @as(u32, @intCast(cross_natural));
    if (cross < cross_natural) return error.UnsupportedFlexOverflow;
    const free_cross = cross - @as(u32, @intCast(cross_natural));
    const cross_stretch = !settings.wrap or settings.align_content == .stretch;
    const each_cross: f64 = if (cross_stretch) @as(f64, @floatFromInt(free_cross)) / @as(f64, @floatFromInt(used_lines)) else 0;
    var staged: [max]Slot = undefined;
    var observed: gap_rules.FlexLines = .{};
    var origin: f64 = 0;
    for (lines[0..used_lines], 0..) |line, l| {
        const extra = if (cross_stretch) 0 else offset(settings.align_content, free_cross, used_lines, l);
        const cross_line = @as(f64, @floatFromInt(line.cross)) + each_cross;
        const stock_cross = settings.stock_passive_distribution and !cross_stretch and isDistributed(settings.align_content);
        if (observation != null) {
            if (settings.reverse or settings.cross_reverse) return error.InvalidFlex;
            for (ordered[line.lo..line.hi], line.lo..) |index, expected| if (index != expected) return error.InvalidFlex;
            observed.append(line.lo, line.hi, .{
                .start_64 = try fixedStart(origin + extra, stock_cross),
                .size_64 = try fixedStart(origin + extra + cross_line, stock_cross) - try fixedStart(origin + extra, stock_cross),
            }) catch return error.FlexLimit;
        }
        const free = main -| line.main;
        var automatic_edges: u32 = 0;
        for (ordered[line.lo..line.hi]) |index| {
            automatic_edges += @intFromBool(items[index].auto_main_before);
            automatic_edges += @intFromBool(items[index].auto_main_after);
        }
        // Auto margins are zero during flexing and line formation. Only
        // positive leftover space goes to them, before justify-content.
        const auto_share: f64 = if (automatic_edges != 0) @as(f64, @floatFromInt(free)) / @as(f64, @floatFromInt(automatic_edges)) else 0;
        const justify_free = if (automatic_edges != 0) 0 else free;
        var cursor: f64 = 0;
        for (ordered[line.lo..line.hi], 0..) |index, i| {
            const item = items[index];
            const main_i = measured[index];
            const before = @as(f64, @floatFromInt(item.main_before)) + if (item.auto_main_before) auto_share else 0;
            const after = @as(f64, @floatFromInt(item.main_after)) + if (item.auto_main_after) auto_share else 0;
            const main_offset = cursor + offset(settings.justify, justify_free, line.hi - line.lo, i) + before;
            const available_cross = cross_line - @as(f64, @floatFromInt(item.cross_before + item.cross_after));
            const alignment_override = item.alignment_override orelse settings.align_items;
            const size_cross = if (item.cross_auto and alignment_override == .stretch) available_cross else @as(f64, @floatFromInt(measured_cross[index]));
            const free_item = available_cross - size_cross;
            const cross_offset = origin + extra + @as(f64, @floatFromInt(item.cross_before)) + switch (alignment_override) {
                .start, .stretch => @as(f64, 0),
                .center => free_item / 2,
                .end => free_item,
                .baseline => @as(f64, @floatFromInt(line.baseline - item.cross_before - item.first_baseline.?)),
            };
            staged[index] = .{
                .main = try fixedStart(if (settings.reverse) @as(f64, @floatFromInt(main - main_i)) - main_offset else main_offset, settings.stock_passive_distribution and !settings.reverse and isDistributed(settings.justify)),
                .cross = try fixedStart(if (settings.cross_reverse) @as(f64, @floatFromInt(cross)) - cross_offset - size_cross else cross_offset, stock_cross and !settings.cross_reverse),
                .main_size = main_i,
                .cross_size = try fixed(size_cross),
            };
            cursor += @as(f64, @floatFromInt(main_i + settings.main_gap)) + before + after;
        }
        origin += cross_line + @as(f64, @floatFromInt(settings.cross_gap));
    }
    @memcpy(output[0..items.len], staged[0..items.len]);
    if (observation) |witness| witness.* = observed;
    return .{ .main = main, .cross = cross };
}

test "first baselines share line cross extent and never leak across wrapped lines" {
    const initial: Item = .{
        .base = 100,
        .inner_base = 100,
        .min_main = 0,
        .max_main = 100,
        .cross = 90,
        .first_baseline = 20,
        .cross_auto = false,
        .grow = 0,
        .shrink = 0,
        .order = 0,
        .main_before = 0,
        .main_after = 0,
        .cross_before = 10,
        .cross_after = 0,
        .alignment_override = null,
    };
    var large = initial;
    large.cross = 60;
    large.first_baseline = 50;
    large.cross_before = 5;
    var third = initial;
    third.first_baseline = 80;
    const settings: Settings = .{ .main = 220, .cross = null, .wrap = true, .cross_gap = 8, .align_items = .baseline };
    var slots: [3]Slot = undefined;
    const out = try place(&.{ initial, large, third }, settings, &slots);
    try std.testing.expectEqual(@as(u32, 233), out.cross);
    try std.testing.expectEqual(@as(u32, 35), slots[0].cross);
    try std.testing.expectEqual(@as(u32, 5), slots[1].cross);
    try std.testing.expectEqual(@as(u32, 143), slots[2].cross);
    try std.testing.expectEqual(slots[0].cross + initial.first_baseline.?, slots[1].cross + large.first_baseline.?);
    const saved = slots;
    third.first_baseline = 91;
    try std.testing.expectError(error.InvalidFlex, place(&.{ initial, large, third }, settings, &slots));
    try std.testing.expectEqualDeep(saved, slots);
}

test "positive fractional leftover goes to each auto edge rather than justify" {
    const item: Item = .{
        .base = 128,
        .inner_base = 128,
        .min_main = 0,
        .max_main = 4096,
        .cross = 64,
        .cross_auto = false,
        .grow = 0,
        .shrink = 0,
        .order = 0,
        .main_before = 0,
        .main_after = 0,
        .cross_before = 0,
        .cross_after = 0,
        .alignment_override = null,
    };
    var a = item;
    var b = item;
    a.auto_main_after = true;
    b.auto_main_before = true;
    b.auto_main_after = true;
    var slots: [2]Slot = undefined;
    _ = try place(&.{ a, b }, .{ .main = 320, .cross = null, .justify = .end }, &slots);
    try std.testing.expectEqual(@as(u32, 0), slots[0].main);
    try std.testing.expectEqual(@as(u32, 171), slots[1].main);
    var flipped_a = a;
    flipped_a.auto_main_before = true;
    flipped_a.auto_main_after = false;
    _ = try place(&.{ flipped_a, b }, .{ .main = 320, .cross = null, .reverse = true }, &slots);
    try std.testing.expectEqual(@as(u32, 171), slots[0].main);
    try std.testing.expectEqual(@as(u32, 21), slots[1].main);
    _ = try place(&.{ a, b }, .{ .main = 200, .cross = null, .wrap = true }, &slots);
    try std.testing.expectEqual(@as(u32, 0), slots[0].main);
    try std.testing.expectEqual(@as(u32, 36), slots[1].main);
    try std.testing.expectEqual(@as(u32, 64), slots[1].cross);
}

test "distributed alignment applies start fallback on proved visible main overflow" {
    const entry: Item = .{
        .base = 40,
        .inner_base = 40,
        .min_main = 0,
        .max_main = 90,
        .cross = 10,
        .cross_auto = false,
        .grow = 0,
        .shrink = 0,
        .order = 0,
        .main_before = 5,
        .main_after = 5,
        .cross_before = 0,
        .cross_after = 0,
        .alignment_override = null,
    };
    var slots: [3]Slot = undefined;
    for ([_]ContentAlign{ .space_between, .space_around, .space_evenly }) |mode| {
        const settings: Settings = .{ .main = 100, .cross = 30, .justify = mode, .allow_distributed_visible_main_overflow = true };
        const result = try place(&.{ entry, entry, entry }, settings, &slots);
        try std.testing.expectEqual(@as(u32, 100), result.main);
        for (slots, [_]u32{ 5, 55, 105 }) |slot, x| {
            try std.testing.expectEqual(x, slot.main);
            try std.testing.expectEqual(@as(u32, 40), slot.main_size);
        }
    }
    const prior = slots;
    try std.testing.expectError(error.UnsupportedFlexOverflow, place(&.{ entry, entry, entry }, .{ .main = 100, .cross = 30, .justify = .space_between, .allow_distributed_visible_main_overflow = true, .reverse = true }, &slots));
    try std.testing.expectEqualDeep(prior, slots);
}

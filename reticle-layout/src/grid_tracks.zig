//! Sizes of the columns or rows of a grid (CSS Grid 12.3 to 12.8).

const std = @import("std");
const style = @import("style.zig");
const sizing = @import("sizing.zig");

const Spread = @import("alignment.zig").Spread;
const TrackBreadth = style.TrackBreadth;
const TrackSize = style.TrackSize;
const inf = std.math.inf(f32);

pub const Track = struct {
    min: TrackBreadth,
    max: TrackBreadth,
    /// The argument of `fit-content()`.
    cap: f32 = inf,
    /// An empty track of `repeat(auto-fit, ...)`, which takes no space and no gap.
    collapsed: bool = false,

    size: f32 = 0,
    limit: f32 = 0,
    /// From the start of the grid.
    start: f32 = 0,

    /// Whether the current step hands out space to the track, how much, and the largest share
    /// that any item asked for.
    chosen: bool = false,
    share: f32 = 0,
    planned: f32 = 0,
    /// Whether an item in the current step covers the track.
    covered: bool = false,
    /// Whether the track has no limit yet, or got it in the step before.
    unlimited: bool = false,
    /// Too large for its flex factor.
    inflexible: bool = false,

    /// `basis` is the size of the grid in this direction, which may be indefinite.
    pub fn init(size: TrackSize, basis: f32) Track {
        return switch (size) {
            .auto => .{ .min = .auto, .max = .auto },
            .min_content => .{ .min = .min_content, .max = .min_content },
            .max_content => .{ .min = .max_content, .max = .max_content },
            .px => |v| .{ .min = .{ .px = v }, .max = .{ .px = v } },
            .pct => |v| if (std.math.isFinite(basis)) .{ .min = fixed(v, basis), .max = fixed(v, basis) } else .{ .min = .auto, .max = .auto },
            .calc => |c| if (c.eval(c, basis)) |v| .{ .min = .{ .px = v }, .max = .{ .px = v } } else .{ .min = .auto, .max = .auto },
            .fr => |v| .{ .min = .auto, .max = .{ .fr = v } },
            .fit_content => |v| .{ .min = .auto, .max = .max_content, .cap = switch (definite(v, basis)) {
                .px => |cap| sizing.sanitizeNonNeg(cap),
                else => inf,
            } },
            .minmax => |mm| .{ .min = definite(mm.min, basis), .max = definite(mm.max, basis) },
        };
    }

    fn fixed(percentage: f32, basis: f32) TrackBreadth {
        return .{ .px = style.snap(basis * percentage * 0.01) };
    }

    /// A percentage of an indefinite size is `auto`.
    fn definite(breadth: TrackBreadth, basis: f32) TrackBreadth {
        return switch (breadth) {
            .pct => |v| if (std.math.isFinite(basis)) fixed(v, basis) else .auto,
            .calc => |c| .{ .px = c.eval(c, basis) orelse return .auto },
            else => breadth,
        };
    }

    fn factor(self: *const Track) f32 {
        return if (self.max == .fr) sizing.sanitizeNonNeg(self.max.fr) else 0;
    }

    fn isFlexible(self: *const Track) bool {
        return self.max == .fr;
    }

    /// Whether the track can change with the items in it.
    pub fn dependsOnItems(self: *const Track) bool {
        return self.min != .px or self.max != .px;
    }
};

/// What an item wants from the tracks that it covers, margins included.
pub const Contribution = struct {
    start: usize,
    span: usize,
    /// The least that an `auto` track gives it, and what remains of that if all its tracks have limits
    /// which are smaller.
    automatic: f32,
    least: f32,
    min: f32,
    max: f32,
};

pub const Space = struct {
    /// The size of the grid in this direction, or null if its tracks make it.
    available: ?f32,
    gap: f32,
    /// Whether `auto` tracks take what is left over.
    stretches: bool,
};

/// Finds the size and the start of each track. Sorts `items` by span.
pub fn sizeTracks(tracks: []Track, items: []Contribution, space: Space) void {
    sizeByItems(tracks, items, space.gap);
    handOut(tracks, items, space);
}

/// The size of all tracks if they get no more than their items need, and if they get all that these
/// ask for. Sorts `items` by span.
pub fn leastAndMost(tracks: []Track, items: []Contribution, gap: f32) [2]f32 {
    sizeByItems(tracks, items, gap);
    const least = extent(tracks, gap);
    handOut(tracks, items, .{ .available = null, .gap = gap, .stretches = false });
    return .{ least, @max(least, extent(tracks, gap)) };
}

/// The sizes that the tracks have for the sake of their items, and how far they may grow.
fn sizeByItems(tracks: []Track, items: []Contribution, gap: f32) void {
    for (tracks) |*t| {
        t.size = if (t.min == .px and !t.collapsed) sizing.sanitizeNonNeg(t.min.px) else 0;
        t.limit = if (t.collapsed) 0 else if (t.max == .px) @max(t.size, sizing.sanitizeNonNeg(t.max.px)) else inf;
    }

    std.mem.sort(Contribution, items, {}, struct {
        fn shorter(_: void, a: Contribution, b: Contribution) bool {
            return a.span < b.span;
        }
    }.shorter);
    // Items over flexible tracks come after all others, and all at once.
    for ([_]bool{ false, true }) |flexible| {
        var rest = items;
        while (rest.len > 0) {
            const count = if (flexible) rest.len else for (rest, 0..) |it, i| {
                if (it.span != rest[0].span) break i;
            } else rest.len;
            for ([_]Step{ .automatic, .min, .max }) |step| growSizes(tracks, rest[0..count], gap, flexible, step);
            if (!flexible) for ([_]Step{ .min, .max }) |step| growLimits(tracks, rest[0..count], gap, step);
            rest = rest[count..];
        }
    }
    for (tracks) |*t| if (t.limit == inf) {
        t.limit = t.size;
    };
}

/// Hands out the space that is left over, and finds the start of each track.
fn handOut(tracks: []Track, items: []const Contribution, space: Space) void {
    const free = if (space.available) |a| a - extent(tracks, space.gap) else inf;
    if (free == inf) {
        for (tracks) |*t| t.size = t.limit;
    } else if (free > 0) {
        for (tracks) |*t| t.chosen = !t.collapsed;
        _ = shareUpToLimits(tracks, free);
        for (tracks) |*t| t.size += t.share;
    }
    growFlexible(tracks, items, space);
    if (space.stretches) if (space.available) |a| {
        for (tracks) |*t| t.chosen = !t.collapsed and t.max == .auto;
        shareEqually(tracks, a - extent(tracks, space.gap));
    };

    var at: f32 = 0;
    var any = false;
    for (tracks) |*t| {
        if (!t.collapsed and any) at += space.gap;
        any = any or !t.collapsed;
        t.start = at;
        at += t.size;
    }
}

/// The least that some neighbouring tracks give an item if they are `auto`. More than one track, some
/// of them flexible, do not look at its content.
pub fn automaticIn(tracks: []const Track, automatic: f32, least: f32) f32 {
    return if (tracks.len > 1 and anyFlexible(tracks)) least else automatic;
}

/// The size of some neighbouring tracks with the gaps between them.
pub fn extent(tracks: []const Track, gap: f32) f32 {
    var total = gaps(tracks, gap);
    for (tracks) |*t| total += t.size;
    return total;
}

fn gaps(tracks: []const Track, gap: f32) f32 {
    var count: usize = 0;
    for (tracks) |*t| count += @intFromBool(!t.collapsed);
    return gap * @as(f32, @floatFromInt(count -| 1));
}

/// Which contribution of the items is dealt with.
const Step = enum { automatic, min, max };

fn wanted(it: Contribution, step: Step) f32 {
    return switch (step) {
        .automatic => it.automatic,
        .min => it.min,
        .max => it.max,
    };
}

pub fn anyFlexible(tracks: []const Track) bool {
    for (tracks) |*t| if (t.isFlexible()) return true;
    return false;
}

fn growSizes(tracks: []Track, items: []const Contribution, gap: f32, flexible: bool, step: Step) void {
    for (tracks) |*t| t.planned = 0;
    for (items) |it| {
        const covered = tracks[it.start..][0..it.span];
        if (anyFlexible(covered) != flexible) continue;
        var extra = wanted(it, step) - gaps(covered, gap);
        var most: f32 = 0;
        var any = false;
        for (covered) |*t| {
            most += if (t.max == .px) t.limit else inf;
            t.chosen = !t.collapsed and (!flexible or t.isFlexible()) and switch (step) {
                .automatic => t.min != .px,
                .min => t.min == .min_content or t.min == .max_content,
                .max => t.min == .max_content,
            };
            any = any or t.chosen;
        }
        if (!any) continue;
        if (step == .automatic) extra = @max(it.least - gaps(covered, gap), @min(extra, most));
        for (covered) |*t| extra -= t.size;
        if (extra <= 0) continue;

        if (flexible) {
            shareByFactor(covered, extra);
        } else {
            const beyond = shareUpToLimits(covered, extra);
            if (beyond > 0) shareBeyondLimits(covered, beyond);
        }
        for (covered) |*t| if (t.chosen) {
            t.planned = @max(t.planned, t.share);
        };
    }
    for (tracks) |*t| {
        t.size += t.planned;
        t.limit = @max(t.limit, t.size);
    }
}

fn growLimits(tracks: []Track, items: []const Contribution, gap: f32, step: Step) void {
    for (tracks) |*t| {
        t.planned = 0;
        t.covered = false;
        // What only just got a limit may still pass it.
        t.unlimited = t.limit == inf or step == .max and t.unlimited;
    }
    for (items) |it| {
        const covered = tracks[it.start..][0..it.span];
        if (anyFlexible(covered)) continue;
        var extra = wanted(it, step) - gaps(covered, gap);
        var growing: usize = 0;
        var all: usize = 0;
        for (covered) |*t| {
            extra -= if (t.limit == inf) t.size else t.limit;
            t.chosen = !t.collapsed and switch (t.max) {
                .min_content => step == .min,
                .auto, .max_content => true,
                else => false,
            };
            t.covered = t.covered or t.chosen;
            all += @intFromBool(t.chosen);
            growing += @intFromBool(t.chosen and t.unlimited);
        }
        if (all == 0 or extra <= 0) continue;
        var count = if (growing > 0) growing else all;
        for (covered) |*t| {
            if (!t.chosen or growing > 0 and !t.unlimited) continue;
            const share = if (count == 1) extra else style.snap(extra / @as(f32, @floatFromInt(count)));
            extra -= share;
            count -= 1;
            t.planned = @max(t.planned, share);
        }
    }
    for (tracks) |*t| {
        if (t.covered) t.limit = @max(t.size, @min((if (t.limit == inf) t.size else t.limit) + t.planned, t.cap));
    }
}

/// Fills `share` of the chosen tracks, all alike as long as they stay below their limits.
/// Returns what found no place.
fn shareUpToLimits(tracks: []Track, amount: f32) f32 {
    var left = amount;
    for (tracks) |*t| t.share = 0;
    // Each round either fills a track or is the last.
    while (left > 0) {
        var count: usize = 0;
        for (tracks) |*t| count += @intFromBool(t.chosen and t.size + t.share < t.limit);
        if (count == 0) return left;
        const equal = left / @as(f32, @floatFromInt(count));
        var filled = false;
        for (tracks) |*t| {
            const room = t.limit - t.size;
            if (!t.chosen or t.share >= room or room > equal) continue;
            t.share = room;
            left -= room;
            filled = true;
        }
        if (filled) continue;
        for (tracks) |*t| {
            if (!t.chosen or t.size + t.share >= t.limit) continue;
            t.share = if (count == 1) left else style.snap(left / @as(f32, @floatFromInt(count)));
            left -= t.share;
            count -= 1;
        }
        return 0;
    }
    return 0;
}

/// Tracks that grow with their content take what is above the limits; without one, all do.
fn shareBeyondLimits(tracks: []Track, amount: f32) void {
    var growing: usize = 0;
    var all: usize = 0;
    for (tracks) |*t| {
        all += @intFromBool(t.chosen);
        growing += @intFromBool(t.chosen and t.max != .px);
    }
    var count = if (growing > 0) growing else all;
    var left = amount;
    for (tracks) |*t| {
        if (!t.chosen or growing > 0 and t.max == .px) continue;
        const share = if (count == 1) left else style.snap(left / @as(f32, @floatFromInt(count)));
        t.share += share;
        left -= share;
        count -= 1;
    }
}

fn shareByFactor(tracks: []Track, amount: f32) void {
    var factors: f32 = 0;
    var count: usize = 0;
    for (tracks) |*t| if (t.chosen) {
        factors += t.factor();
        count += 1;
    };
    var carry: f32 = 0;
    for (tracks) |*t| if (t.chosen) {
        const part = if (factors > 0) t.factor() / factors else 1 / @as(f32, @floatFromInt(count));
        t.share = snapShare(amount * part, &carry);
    };
}

/// Makes the chosen tracks larger by equal shares.
fn shareEqually(tracks: []Track, amount: f32) void {
    var count: usize = 0;
    for (tracks) |*t| count += @intFromBool(t.chosen);
    var left = amount;
    if (left <= 0) return;
    for (tracks) |*t| {
        if (!t.chosen) continue;
        const share = if (count == 1) left else style.snap(left / @as(f32, @floatFromInt(count)));
        t.size += share;
        left -= share;
        count -= 1;
    }
}

fn growFlexible(tracks: []Track, items: []const Contribution, space: Space) void {
    if (!anyFlexible(tracks)) return;
    var unit: f32 = 0;
    if (space.available) |a| {
        unit = flexUnit(tracks, a - gaps(tracks, space.gap));
    } else {
        for (tracks) |*t| if (t.isFlexible()) {
            unit = @max(unit, t.size / @max(1, t.factor()));
        };
        for (items) |it| {
            const covered = tracks[it.start..][0..it.span];
            if (anyFlexible(covered)) unit = @max(unit, flexUnit(covered, it.max - gaps(covered, space.gap)));
        }
    }
    var carry: f32 = 0;
    for (tracks) |*t| {
        const share = unit * t.factor();
        if (!t.collapsed and t.isFlexible() and share > t.size) t.size = @max(t.size, snapShare(share, &carry));
    }
}

/// The size of `1fr` when the tracks fill `space`.
fn flexUnit(tracks: []Track, space: f32) f32 {
    for (tracks) |*t| t.inflexible = t.collapsed or !t.isFlexible();
    // Each round takes a track out.
    while (true) {
        var left = space;
        var factors: f32 = 0;
        for (tracks) |*t| {
            if (t.inflexible) left -= t.size else factors += t.factor();
        }
        if (factors == 0) return 0;
        const unit = @max(0, left) / @max(1, factors);
        var fits = true;
        for (tracks) |*t| {
            if (t.inflexible or t.factor() * unit >= t.size) continue;
            t.inflexible = true;
            fits = false;
        }
        if (fits) return unit;
    }
}

/// A flexible track in whole layout units. What it loses goes to the next one through `carry`.
fn snapShare(share: f32, carry: *f32) f32 {
    // Rounding errors may cost the last track a unit, as they do in Chrome.
    const exact = share + carry.*;
    const snapped = style.snap(exact);
    carry.* = exact - snapped;
    return snapped;
}

/// Moves tracks apart, given how much space they leave free.
pub fn spreadTracks(tracks: []Track, mode: style.JustifyContent, free: f32, safe: bool) void {
    if (safe and free < 0) return;
    var count: usize = 0;
    for (tracks) |*t| count += @intFromBool(!t.collapsed);
    const spread: Spread = .of(mode, free, count);
    var before = spread.before;
    for (tracks) |*t| {
        t.start += before;
        if (!t.collapsed) before += style.snap(spread.gap);
    }
}

/// The size of the area of some tracks, with the gaps in it.
pub fn areaOf(tracks: []const Track) f32 {
    const last = &tracks[tracks.len - 1];
    return last.start + last.size - tracks[0].start;
}

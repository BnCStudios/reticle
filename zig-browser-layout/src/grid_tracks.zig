const std = @import("std");
const style = @import("style.zig");
const sizing = @import("sizing.zig");
const box = @import("box.zig");

const TrackSize = style.TrackSize;
const TrackBreadth = style.TrackBreadth;

pub fn rowTrackDef(defs: []const TrackSize, row: usize) TrackSize {
    return if (row < defs.len) defs[row] else .auto;
}

pub fn rowTrackAcceptsContent(tr: TrackSize, avail_row_h: ?f32) bool {
    return switch (tr) {
        .auto, .fr, .min_content, .max_content, .fit_content => true,
        .pct => avail_row_h == null,
        .px => false,
        .minmax => |mm| switch (mm.max) {
            .px => false,
            .pct => avail_row_h == null,
            else => true,
        },
    };
}

pub fn clampRowTrackHeight(tr: TrackSize, val: f32, spec_h: ?f32) f32 {
    return switch (tr) {
        .fit_content => |limit| @min(val, sizing.sanitizeNonNeg(limit)),
        .minmax => |mm| blk: {
            var res = val;
            switch (mm.min) {
                .px => |v| res = @max(res, sizing.sanitizeNonNeg(v)),
                .pct => |p| if (spec_h) |sh| {
                    res = @max(res, sizing.sanitizeNonNeg(sh * p * 0.01));
                },
                else => {},
            }
            switch (mm.max) {
                .px => |v| res = @min(res, sizing.sanitizeNonNeg(v)),
                .pct => |p| if (spec_h) |sh| {
                    res = @min(res, sizing.sanitizeNonNeg(sh * p * 0.01));
                },
                else => {},
            }
            break :blk res;
        },
        else => val,
    };
}

pub fn rowTrackFlexFactor(tr: TrackSize) f32 {
    return switch (tr) {
        .fr => |f| sizing.sanitizeNonNeg(f),
        .minmax => |mm| switch (mm.max) {
            .fr => |f| sizing.sanitizeNonNeg(f),
            else => 0,
        },
        else => 0,
    };
}

/// A flexible track in whole layout units. What it loses goes to the next one through `carry`.
pub fn snapShare(share: f32, carry: *f32) f32 {
    const exact = share + carry.*;
    // Rounding errors of the shares must not cost a whole unit.
    const snapped = style.snap(exact + 0.001);
    carry.* = exact - snapped;
    return snapped;
}

fn resolveBreadth(b: TrackBreadth, available: f32, min_c: f32, max_c: f32, is_max: bool) f32 {
    return switch (b) {
        .px => |v| sizing.sanitizeNonNeg(v),
        .pct => |p| sizing.sanitizeNonNeg(available * p * 0.01),
        .min_content => sizing.sanitizeNonNeg(min_c),
        .max_content => sizing.sanitizeNonNeg(max_c),
        .auto => if (is_max) sizing.sanitizeNonNeg(max_c) else sizing.sanitizeNonNeg(min_c),
        .fr => if (is_max) std.math.inf(f32) else 0,
    };
}

pub fn resolveColumnTracks(
    defs: []const TrackSize,
    count: usize,
    available: f32,
    gap: f32,
    min_c: []const f32,
    max_c: []const f32,
    occupied: []const bool,
    auto_fit_start: usize,
    auto_fit_end: usize,
    out: []f32,
    collapsed: []bool,
) void {
    // 1. Mark empty `auto-fit` tracks as collapsed.
    var active_count: usize = 0;
    for (0..count) |i| {
        const in_auto_fit = (auto_fit_end > auto_fit_start and i >= auto_fit_start and i < auto_fit_end);
        collapsed[i] = in_auto_fit and !occupied[i];
        if (!collapsed[i]) active_count += 1;
    }

    const total_gap = if (active_count > 1) gap * @as(f32, @floatFromInt(active_count - 1)) else 0;
    const avail = @max(0.0, available - total_gap);

    var base: [box.max_grid_tracks]f32 = @splat(0);
    var limit: [box.max_grid_tracks]f32 = @splat(0);
    var flex_factor: [box.max_grid_tracks]f32 = @splat(0);
    var is_auto_stretch: [box.max_grid_tracks]bool = @splat(false);

    // 2. Initialize base size & growth limit per CSS Grid track sizing.
    for (0..count) |i| {
        if (collapsed[i]) {
            out[i] = 0;
            continue;
        }
        const tr: TrackSize = if (i < defs.len) defs[i] else .auto;
        switch (tr) {
            .px => |v| {
                const s = sizing.sanitizeNonNeg(v);
                base[i] = s;
                limit[i] = s;
            },
            .pct => |p| {
                const s = sizing.sanitizeNonNeg(avail * p * 0.01);
                base[i] = s;
                limit[i] = s;
            },
            .min_content => {
                const s = sizing.sanitizeNonNeg(min_c[i]);
                base[i] = s;
                limit[i] = s;
            },
            .max_content => {
                const s = sizing.sanitizeNonNeg(max_c[i]);
                base[i] = s;
                limit[i] = s;
            },
            .fit_content => |cap| {
                const lo = sizing.sanitizeNonNeg(min_c[i]);
                const hi = @max(lo, sizing.sanitizeNonNeg(max_c[i]));
                const s = @min(hi, @max(lo, sizing.sanitizeNonNeg(cap)));
                base[i] = s;
                limit[i] = s;
            },
            .fr => |f| {
                base[i] = 0;
                limit[i] = std.math.inf(f32);
                flex_factor[i] = sizing.sanitizeNonNeg(f);
            },
            .auto => {
                const lo = sizing.sanitizeNonNeg(min_c[i]);
                const hi = @max(lo, sizing.sanitizeNonNeg(max_c[i]));
                base[i] = lo;
                limit[i] = hi;
                is_auto_stretch[i] = true;
            },
            .minmax => |mm| {
                const lo = resolveBreadth(mm.min, avail, min_c[i], max_c[i], false);
                const hi = resolveBreadth(mm.max, avail, min_c[i], max_c[i], true);
                base[i] = lo;
                limit[i] = @max(lo, hi);
                if (mm.max == .fr) {
                    flex_factor[i] = sizing.sanitizeNonNeg(mm.max.fr);
                } else if (mm.max == .auto) {
                    is_auto_stretch[i] = true;
                }
            },
        }
    }

    // 3. Maximize non-flex tracks up to their growth limit.
    var used: f32 = 0;
    for (0..count) |i| {
        if (!collapsed[i]) used += base[i];
    }

    var rem = @max(0.0, avail - used);
    if (rem > 0) {
        var grow_count: usize = 0;
        for (0..count) |i| {
            if (!collapsed[i] and flex_factor[i] == 0 and std.math.isFinite(limit[i]) and limit[i] > base[i]) {
                grow_count += 1;
            }
        }
        if (grow_count > 0) {
            // Iteratively distribute free space up to each track's growth limit.
            var iter: usize = 0;
            while (iter < count and rem > 0.0001) : (iter += 1) {
                var active_grow: usize = 0;
                for (0..count) |i| {
                    if (!collapsed[i] and flex_factor[i] == 0 and std.math.isFinite(limit[i]) and limit[i] > base[i] + 0.0001) {
                        active_grow += 1;
                    }
                }
                if (active_grow == 0) break;
                const share = rem / @as(f32, @floatFromInt(active_grow));
                var spent: f32 = 0;
                for (0..count) |i| {
                    if (!collapsed[i] and flex_factor[i] == 0 and std.math.isFinite(limit[i]) and limit[i] > base[i] + 0.0001) {
                        const room = limit[i] - base[i];
                        const add = @min(share, room);
                        base[i] += add;
                        spent += add;
                    }
                }
                if (spent <= 0.0001) break;
                rem = @max(0.0, rem - spent);
            }
        }
    }

    // 4. Expand flexible (`fr` and `minmax(min, Xfr)`) tracks with minimum freezing.
    var total_fr: f32 = 0;
    for (0..count) |i| {
        if (!collapsed[i]) total_fr += flex_factor[i];
    }

    if (total_fr > 0) {
        var frozen: [box.max_grid_tracks]bool = @splat(false);
        var non_flex_sum: f32 = 0;
        for (0..count) |i| {
            if (!collapsed[i] and flex_factor[i] == 0) non_flex_sum += base[i];
        }

        var iter: usize = 0;
        while (iter < count) : (iter += 1) {
            var active_fr: f32 = 0;
            var frozen_sum: f32 = 0;
            for (0..count) |i| {
                if (collapsed[i] or flex_factor[i] == 0) continue;
                if (frozen[i]) {
                    frozen_sum += base[i];
                } else {
                    active_fr += flex_factor[i];
                }
            }
            if (active_fr <= 0) break;
            const flex_rem = @max(0.0, avail - non_flex_sum - frozen_sum);
            const fr_unit = flex_rem / active_fr;

            var froze_any = false;
            for (0..count) |i| {
                if (collapsed[i] or flex_factor[i] == 0 or frozen[i]) continue;
                const share = flex_factor[i] * fr_unit;
                if (share < base[i]) {
                    frozen[i] = true;
                    froze_any = true;
                }
            }
            if (!froze_any) {
                var carry: f32 = 0;
                for (0..count) |i| {
                    if (collapsed[i] or flex_factor[i] == 0 or frozen[i]) continue;
                    base[i] = snapShare(flex_factor[i] * fr_unit, &carry);
                }
                break;
            }
        }
    } else {
        // 5. No flex tracks: distribute any remaining free space equally across `auto` tracks.
        used = 0;
        var auto_count: usize = 0;
        for (0..count) |i| {
            if (collapsed[i]) continue;
            used += base[i];
            if (is_auto_stretch[i]) auto_count += 1;
        }
        const auto_rem = @max(0.0, avail - used);
        if (auto_count > 0 and auto_rem > 0) {
            const add = auto_rem / @as(f32, @floatFromInt(auto_count));
            for (0..count) |i| {
                if (!collapsed[i] and is_auto_stretch[i]) {
                    base[i] += add;
                }
            }
        }
    }

    for (0..count) |i| {
        out[i] = if (collapsed[i]) 0 else base[i];
    }
}

pub fn spanExtent(sizes: []const f32, collapsed: []const bool, start: usize, span: usize, gap: f32) f32 {
    var total: f32 = 0;
    var active: usize = 0;
    const end = @min(sizes.len, start + span);
    for (start..end) |i| {
        if (!collapsed[i]) {
            if (active > 0) total += gap;
            total += sizes[i];
            active += 1;
        }
    }
    return total;
}

pub fn spanHeight(sizes: []const f32, start: usize, span: usize, gap: f32) f32 {
    var total: f32 = 0;
    const end = @min(sizes.len, start + span);
    for (start..end) |i| {
        if (i > start) total += gap;
        total += sizes[i];
    }
    return total;
}

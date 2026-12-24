const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const media_query = @import("media_query.zig");
const color_mod = @import("color.zig");
const source_text = @import("source_text.zig");
const length_value = @import("length_value.zig");
const tokenizer = @import("tokenizer.zig");

pub const KeyframeStop = struct {
    offset: f32,
    declarations: []const stylesheet.Declaration,
};

pub const KeyframeRule = struct {
    name: []const u8,
    stops: []const KeyframeStop,
    media_queries: []const media_query.MediaQuery = &.{},

    pub fn matchesMedia(self: KeyframeRule, ctx: media_query.MediaContext) bool {
        for (self.media_queries) |mq| {
            if (!mq.matches(ctx)) return false;
        }
        return true;
    }
};

pub const StepPosition = enum {
    jump_start,
    jump_end,
    jump_none,
    jump_both,
    start,
    end,
};

pub const Steps = struct {
    count: u32,
    position: StepPosition = .end,
};

pub const CubicBezier = struct {
    x1: f32,
    y1: f32,
    x2: f32,
    y2: f32,

    pub fn sample(self: CubicBezier, x_in: f32) f32 {
        if (!std.math.isFinite(x_in)) return 0.0;
        if (x_in <= 0.0) return 0.0;
        if (x_in >= 1.0) return 1.0;

        // Solve B_x(t) = x_in for t in [0, 1] using bounded Newton-Raphson + bisection.
        var lo: f32 = 0.0;
        var hi: f32 = 1.0;
        var t: f32 = x_in;

        var iter: u8 = 0;
        while (iter < 12) : (iter += 1) {
            const x = evalBezier(self.x1, self.x2, t);
            const err = x - x_in;
            if (@abs(err) < 1e-6) break;
            if (err < 0.0) {
                lo = t;
            } else {
                hi = t;
            }
            const dx = evalBezierDeriv(self.x1, self.x2, t);
            if (@abs(dx) > 1e-6) {
                const next = t - err / dx;
                if (next > lo and next < hi) {
                    t = next;
                    continue;
                }
            }
            t = 0.5 * (lo + hi);
        }

        return evalBezier(self.y1, self.y2, t);
    }

    fn evalBezier(p1: f32, p2: f32, t: f32) f32 {
        const u = 1.0 - t;
        return 3.0 * u * u * t * p1 + 3.0 * u * t * t * p2 + t * t * t;
    }

    fn evalBezierDeriv(p1: f32, p2: f32, t: f32) f32 {
        const u = 1.0 - t;
        return 3.0 * u * u * p1 + 6.0 * u * t * (p2 - p1) + 3.0 * t * t * (1.0 - p2);
    }
};

pub const TimingFunction = union(enum) {
    linear,
    ease,
    ease_in,
    ease_out,
    ease_in_out,
    cubic_bezier: CubicBezier,
    steps: Steps,

    pub fn sample(self: TimingFunction, raw_t: f32) f32 {
        if (!std.math.isFinite(raw_t)) return 0.0;
        const t = std.math.clamp(raw_t, 0.0, 1.0);
        return switch (self) {
            .linear => t,
            .ease => (CubicBezier{ .x1 = 0.25, .y1 = 0.1, .x2 = 0.25, .y2 = 1.0 }).sample(t),
            .ease_in => (CubicBezier{ .x1 = 0.42, .y1 = 0.0, .x2 = 1.0, .y2 = 1.0 }).sample(t),
            .ease_out => (CubicBezier{ .x1 = 0.0, .y1 = 0.0, .x2 = 0.58, .y2 = 1.0 }).sample(t),
            .ease_in_out => (CubicBezier{ .x1 = 0.42, .y1 = 0.0, .x2 = 0.58, .y2 = 1.0 }).sample(t),
            .cubic_bezier => |cb| cb.sample(t),
            .steps => |st| sampleSteps(st, t),
        };
    }

    fn sampleSteps(st: Steps, t: f32) f32 {
        if (st.count == 0) return t;
        const n: f32 = @floatFromInt(st.count);
        var current_step: f32 = @floor(t * n);
        switch (st.position) {
            .jump_start, .start, .jump_both => current_step += 1.0,
            .jump_end, .end, .jump_none => {},
        }
        const jumps: f32 = switch (st.position) {
            .jump_none => if (n > 1.0) n - 1.0 else 1.0,
            .jump_both => n + 1.0,
            else => n,
        };
        if (t >= 1.0) return 1.0;
        const clamped = std.math.clamp(current_step, 0.0, jumps);
        return clamped / jumps;
    }
};

pub const IterationCount = union(enum) {
    finite: f32,
    infinite,
};

pub const AnimationDirection = enum {
    normal,
    reverse,
    alternate,
    alternate_reverse,
};

pub const AnimationFillMode = enum {
    none,
    forwards,
    backwards,
    both,
};

pub const AnimationPlayState = enum {
    running,
    paused,
};

pub const AnimationDescriptor = struct {
    name: []const u8 = "none",
    duration_ms: f32 = 0.0,
    timing_function: TimingFunction = .ease,
    delay_ms: f32 = 0.0,
    iteration_count: IterationCount = .{ .finite = 1.0 },
    direction: AnimationDirection = .normal,
    fill_mode: AnimationFillMode = .none,
    play_state: AnimationPlayState = .running,
};

pub const TransitionDescriptor = struct {
    property: []const u8 = "all",
    duration_ms: f32 = 0.0,
    timing_function: TimingFunction = .ease,
    delay_ms: f32 = 0.0,
};

pub const InterpolatedValue = union(enum) {
    number: f32,
    length_px: f32,
    color: color_mod.Color,
    discrete: []const u8,
};

pub fn parseTimeMs(raw: []const u8) ?f32 {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.endsWithIgnoreCase(s, "ms")) {
        const v = std.fmt.parseFloat(f32, source_text.trimCss(s[0 .. s.len - 2])) catch return null;
        return if (std.math.isFinite(v)) v else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "s")) {
        const v = std.fmt.parseFloat(f32, source_text.trimCss(s[0 .. s.len - 1])) catch return null;
        const ms = v * 1000.0;
        return if (std.math.isFinite(ms)) ms else null;
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    if (v == 0.0) return 0.0;
    return null;
}

pub fn parseTimingFunction(raw: []const u8) ?TimingFunction {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "linear")) return .linear;
    if (std.ascii.eqlIgnoreCase(s, "ease")) return .ease;
    if (std.ascii.eqlIgnoreCase(s, "ease-in")) return .ease_in;
    if (std.ascii.eqlIgnoreCase(s, "ease-out")) return .ease_out;
    if (std.ascii.eqlIgnoreCase(s, "ease-in-out")) return .ease_in_out;
    if (std.ascii.eqlIgnoreCase(s, "step-start")) return .{ .steps = .{ .count = 1, .position = .jump_start } };
    if (std.ascii.eqlIgnoreCase(s, "step-end")) return .{ .steps = .{ .count = 1, .position = .jump_end } };

    if (std.ascii.startsWithIgnoreCase(s, "cubic-bezier(") and s[s.len - 1] == ')') {
        const inner = source_text.trimCss(s["cubic-bezier(".len .. s.len - 1]);
        var nums: [4]f32 = undefined;
        var count: usize = 0;
        var it = std.mem.splitScalar(u8, inner, ',');
        while (it.next()) |part| {
            if (count >= 4) return null;
            const v = std.fmt.parseFloat(f32, source_text.trimCss(part)) catch return null;
            if (!std.math.isFinite(v)) return null;
            nums[count] = v;
            count += 1;
        }
        if (count != 4) return null;
        if (nums[0] < 0.0 or nums[0] > 1.0 or nums[2] < 0.0 or nums[2] > 1.0) return null;
        return .{ .cubic_bezier = .{
            .x1 = nums[0],
            .y1 = nums[1],
            .x2 = nums[2],
            .y2 = nums[3],
        } };
    }

    if (std.ascii.startsWithIgnoreCase(s, "steps(") and s[s.len - 1] == ')') {
        const inner = source_text.trimCss(s["steps(".len .. s.len - 1]);
        var it = std.mem.splitScalar(u8, inner, ',');
        const first = source_text.trimCss(it.next() orelse return null);
        const count = std.fmt.parseInt(u32, first, 10) catch return null;
        if (count == 0) return null;
        var pos: StepPosition = .end;
        if (it.next()) |second_raw| {
            if (it.next() != null) return null;
            const second = source_text.trimCss(second_raw);
            if (std.ascii.eqlIgnoreCase(second, "jump-start")) {
                pos = .jump_start;
            } else if (std.ascii.eqlIgnoreCase(second, "jump-end")) {
                pos = .jump_end;
            } else if (std.ascii.eqlIgnoreCase(second, "jump-none")) {
                if (count < 2) return null;
                pos = .jump_none;
            } else if (std.ascii.eqlIgnoreCase(second, "jump-both")) {
                pos = .jump_both;
            } else if (std.ascii.eqlIgnoreCase(second, "start")) {
                pos = .start;
            } else if (std.ascii.eqlIgnoreCase(second, "end")) {
                pos = .end;
            } else {
                return null;
            }
        }
        return .{ .steps = .{ .count = count, .position = pos } };
    }

    return null;
}

pub fn parseIterationCount(raw: []const u8) ?IterationCount {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "infinite")) return .infinite;
    const v = std.fmt.parseFloat(f32, s) catch return null;
    if (!std.math.isFinite(v) or v < 0.0) return null;
    return .{ .finite = v };
}

pub fn parseDirection(raw: []const u8) ?AnimationDirection {
    const s = source_text.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "normal")) return .normal;
    if (std.ascii.eqlIgnoreCase(s, "reverse")) return .reverse;
    if (std.ascii.eqlIgnoreCase(s, "alternate")) return .alternate;
    if (std.ascii.eqlIgnoreCase(s, "alternate-reverse")) return .alternate_reverse;
    return null;
}

pub fn parseFillMode(raw: []const u8) ?AnimationFillMode {
    const s = source_text.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "none")) return .none;
    if (std.ascii.eqlIgnoreCase(s, "forwards")) return .forwards;
    if (std.ascii.eqlIgnoreCase(s, "backwards")) return .backwards;
    if (std.ascii.eqlIgnoreCase(s, "both")) return .both;
    return null;
}

pub fn parsePlayState(raw: []const u8) ?AnimationPlayState {
    const s = source_text.trimCss(raw);
    if (std.ascii.eqlIgnoreCase(s, "running")) return .running;
    if (std.ascii.eqlIgnoreCase(s, "paused")) return .paused;
    return null;
}

pub fn parseAnimationShorthand(allocator: std.mem.Allocator, raw: []const u8) ![]AnimationDescriptor {
    const items = try splitCommaTopLevel(allocator, raw);
    defer allocator.free(items);

    var out: std.ArrayList(AnimationDescriptor) = .empty;
    errdefer out.deinit(allocator);

    for (items) |item| {
        const desc = try parseSingleAnimation(allocator, item);
        try out.append(allocator, desc);
    }
    return out.toOwnedSlice(allocator);
}

fn parseSingleAnimation(allocator: std.mem.Allocator, raw: []const u8) !AnimationDescriptor {
    const tokens = try splitWhitespaceTopLevel(allocator, raw);
    defer allocator.free(tokens);

    var desc = AnimationDescriptor{};
    var time_idx: u8 = 0;
    var has_timing = false;
    var has_iter = false;
    var has_dir = false;
    var has_fill = false;
    var has_play = false;
    var has_name = false;

    for (tokens) |tok| {
        if (parseTimeMs(tok)) |ms| {
            if (time_idx == 0) {
                desc.duration_ms = @max(0.0, ms);
                time_idx = 1;
                continue;
            } else if (time_idx == 1) {
                desc.delay_ms = ms;
                time_idx = 2;
                continue;
            }
        }
        if (!has_timing) {
            if (parseTimingFunction(tok)) |tf| {
                desc.timing_function = tf;
                has_timing = true;
                continue;
            }
        }
        if (!has_iter) {
            if (parseIterationCount(tok)) |ic| {
                desc.iteration_count = ic;
                has_iter = true;
                continue;
            }
        }
        if (!has_dir) {
            if (parseDirection(tok)) |dir| {
                desc.direction = dir;
                has_dir = true;
                continue;
            }
        }
        if (!has_fill) {
            if (parseFillMode(tok)) |fm| {
                desc.fill_mode = fm;
                has_fill = true;
                continue;
            }
        }
        if (!has_play) {
            if (parsePlayState(tok)) |ps| {
                desc.play_state = ps;
                has_play = true;
                continue;
            }
        }
        if (!has_name) {
            desc.name = stripQuotes(tok);
            has_name = true;
        }
    }
    return desc;
}

pub fn parseTransitionShorthand(allocator: std.mem.Allocator, raw: []const u8) ![]TransitionDescriptor {
    const items = try splitCommaTopLevel(allocator, raw);
    defer allocator.free(items);

    var out: std.ArrayList(TransitionDescriptor) = .empty;
    errdefer out.deinit(allocator);

    for (items) |item| {
        const desc = try parseSingleTransition(allocator, item);
        try out.append(allocator, desc);
    }
    return out.toOwnedSlice(allocator);
}

fn parseSingleTransition(allocator: std.mem.Allocator, raw: []const u8) !TransitionDescriptor {
    const tokens = try splitWhitespaceTopLevel(allocator, raw);
    defer allocator.free(tokens);

    var desc = TransitionDescriptor{};
    var time_idx: u8 = 0;
    var has_timing = false;
    var has_prop = false;

    for (tokens) |tok| {
        if (parseTimeMs(tok)) |ms| {
            if (time_idx == 0) {
                desc.duration_ms = @max(0.0, ms);
                time_idx = 1;
                continue;
            } else if (time_idx == 1) {
                desc.delay_ms = ms;
                time_idx = 2;
                continue;
            }
        }
        if (!has_timing) {
            if (parseTimingFunction(tok)) |tf| {
                desc.timing_function = tf;
                has_timing = true;
                continue;
            }
        }
        if (!has_prop) {
            desc.property = tok;
            has_prop = true;
        }
    }
    return desc;
}

pub fn resolveAnimations(
    allocator: std.mem.Allocator,
    getProp: *const fn (*const anyopaque, []const u8) ?[]const u8,
    ctx: *const anyopaque,
) ![]AnimationDescriptor {
    var base: []AnimationDescriptor = &.{};
    if (getProp(ctx, "animation")) |shorthand| {
        base = try parseAnimationShorthand(allocator, shorthand);
    }
    errdefer if (base.len > 0) allocator.free(base);

    const names_raw = getProp(ctx, "animation-name");
    const durs_raw = getProp(ctx, "animation-duration");
    const tfs_raw = getProp(ctx, "animation-timing-function");
    const delays_raw = getProp(ctx, "animation-delay");
    const iters_raw = getProp(ctx, "animation-iteration-count");
    const dirs_raw = getProp(ctx, "animation-direction");
    const fills_raw = getProp(ctx, "animation-fill-mode");
    const plays_raw = getProp(ctx, "animation-play-state");

    if (names_raw == null and durs_raw == null and tfs_raw == null and delays_raw == null and
        iters_raw == null and dirs_raw == null and fills_raw == null and plays_raw == null)
    {
        return base;
    }

    const names = if (names_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (names_raw != null) allocator.free(names);
    const durs = if (durs_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (durs_raw != null) allocator.free(durs);
    const tfs = if (tfs_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (tfs_raw != null) allocator.free(tfs);
    const delays = if (delays_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (delays_raw != null) allocator.free(delays);
    const iters = if (iters_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (iters_raw != null) allocator.free(iters);
    const dirs = if (dirs_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (dirs_raw != null) allocator.free(dirs);
    const fills = if (fills_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (fills_raw != null) allocator.free(fills);
    const plays = if (plays_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (plays_raw != null) allocator.free(plays);

    const count: usize = if (names.len > 0) names.len else if (base.len > 0) base.len else 1;
    var out = try allocator.alloc(AnimationDescriptor, count);
    errdefer allocator.free(out);

    for (0..count) |idx| {
        var d = if (base.len > 0) base[idx % base.len] else AnimationDescriptor{};
        if (names.len > 0) d.name = stripQuotes(names[idx % names.len]);
        if (durs.len > 0) {
            if (parseTimeMs(durs[idx % durs.len])) |ms| d.duration_ms = @max(0.0, ms);
        }
        if (tfs.len > 0) {
            if (parseTimingFunction(tfs[idx % tfs.len])) |tf| d.timing_function = tf;
        }
        if (delays.len > 0) {
            if (parseTimeMs(delays[idx % delays.len])) |ms| d.delay_ms = ms;
        }
        if (iters.len > 0) {
            if (parseIterationCount(iters[idx % iters.len])) |ic| d.iteration_count = ic;
        }
        if (dirs.len > 0) {
            if (parseDirection(dirs[idx % dirs.len])) |dir| d.direction = dir;
        }
        if (fills.len > 0) {
            if (parseFillMode(fills[idx % fills.len])) |fm| d.fill_mode = fm;
        }
        if (plays.len > 0) {
            if (parsePlayState(plays[idx % plays.len])) |ps| d.play_state = ps;
        }
        out[idx] = d;
    }

    if (base.len > 0) allocator.free(base);
    return out;
}

pub fn resolveTransitions(
    allocator: std.mem.Allocator,
    getProp: *const fn (*const anyopaque, []const u8) ?[]const u8,
    ctx: *const anyopaque,
) ![]TransitionDescriptor {
    var base: []TransitionDescriptor = &.{};
    if (getProp(ctx, "transition")) |shorthand| {
        base = try parseTransitionShorthand(allocator, shorthand);
    }
    errdefer if (base.len > 0) allocator.free(base);

    const props_raw = getProp(ctx, "transition-property");
    const durs_raw = getProp(ctx, "transition-duration");
    const tfs_raw = getProp(ctx, "transition-timing-function");
    const delays_raw = getProp(ctx, "transition-delay");

    if (props_raw == null and durs_raw == null and tfs_raw == null and delays_raw == null) {
        return base;
    }

    const props = if (props_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (props_raw != null) allocator.free(props);
    const durs = if (durs_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (durs_raw != null) allocator.free(durs);
    const tfs = if (tfs_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (tfs_raw != null) allocator.free(tfs);
    const delays = if (delays_raw) |v| try splitCommaTopLevel(allocator, v) else &.{};
    defer if (delays_raw != null) allocator.free(delays);

    const count: usize = if (props.len > 0) props.len else if (base.len > 0) base.len else 1;
    var out = try allocator.alloc(TransitionDescriptor, count);
    errdefer allocator.free(out);

    for (0..count) |idx| {
        var d = if (base.len > 0) base[idx % base.len] else TransitionDescriptor{};
        if (props.len > 0) d.property = props[idx % props.len];
        if (durs.len > 0) {
            if (parseTimeMs(durs[idx % durs.len])) |ms| d.duration_ms = @max(0.0, ms);
        }
        if (tfs.len > 0) {
            if (parseTimingFunction(tfs[idx % tfs.len])) |tf| d.timing_function = tf;
        }
        if (delays.len > 0) {
            if (parseTimeMs(delays[idx % delays.len])) |ms| d.delay_ms = ms;
        }
        out[idx] = d;
    }

    if (base.len > 0) allocator.free(base);
    return out;
}

/// Compute the normalized, eased animation progress in `[0.0, 1.0]` at `elapsed_ms`,
/// or `null` if the animation is inactive (before delay without backwards fill, or after end without forwards fill).
pub fn computeAnimationProgress(desc: AnimationDescriptor, elapsed_ms: f32) ?f32 {
    if (!std.math.isFinite(elapsed_ms) or !std.math.isFinite(desc.duration_ms) or !std.math.isFinite(desc.delay_ms)) {
        return null;
    }
    if (std.ascii.eqlIgnoreCase(desc.name, "none")) return null;

    const local_ms = elapsed_ms - desc.delay_ms;
    const is_backwards_fill = (desc.fill_mode == .backwards or desc.fill_mode == .both);
    const is_forwards_fill = (desc.fill_mode == .forwards or desc.fill_mode == .both);

    const iter_limit: ?f32 = switch (desc.iteration_count) {
        .infinite => null,
        .finite => |c| c,
    };
    if (iter_limit) |c| {
        if (c <= 0.0) {
            if (local_ms < 0.0 and is_backwards_fill) {
                return desc.timing_function.sample(applyDirection(desc.direction, 0, 0.0));
            }
            if (local_ms >= 0.0 and is_forwards_fill) {
                return desc.timing_function.sample(applyDirection(desc.direction, 0, 0.0));
            }
            return null;
        }
    }

    if (local_ms < 0.0) {
        if (!is_backwards_fill) return null;
        return desc.timing_function.sample(applyDirection(desc.direction, 0, 0.0));
    }

    if (desc.duration_ms <= 0.0) {
        if (!is_forwards_fill) return null;
        const end_iter: u64 = if (iter_limit) |c| blk: {
            const ceil_c = @ceil(c);
            break :blk if (ceil_c >= 1.0) @intFromFloat(ceil_c - 1.0) else 0;
        } else 0;
        const end_frac: f32 = if (iter_limit) |c| blk: {
            const f = c - @floor(c);
            break :blk if (f == 0.0) 1.0 else f;
        } else 1.0;
        return desc.timing_function.sample(applyDirection(desc.direction, end_iter, end_frac));
    }

    const total_iters = local_ms / desc.duration_ms;
    if (iter_limit) |limit| {
        if (total_iters >= limit) {
            if (!is_forwards_fill) return null;
            const whole = @floor(limit);
            const frac = limit - whole;
            const end_iter: u64 = if (frac == 0.0 and whole >= 1.0)
                @intFromFloat(whole - 1.0)
            else
                @intFromFloat(whole);
            const end_t: f32 = if (frac == 0.0) 1.0 else frac;
            return desc.timing_function.sample(applyDirection(desc.direction, end_iter, end_t));
        }
    }

    const iter_floor = @floor(total_iters);
    const iter_idx: u64 = @intFromFloat(iter_floor);
    const iter_t = std.math.clamp(total_iters - iter_floor, 0.0, 1.0);
    return desc.timing_function.sample(applyDirection(desc.direction, iter_idx, iter_t));
}

fn applyDirection(dir: AnimationDirection, iter_idx: u64, t: f32) f32 {
    return switch (dir) {
        .normal => t,
        .reverse => 1.0 - t,
        .alternate => if (iter_idx % 2 == 1) 1.0 - t else t,
        .alternate_reverse => if (iter_idx % 2 == 0) 1.0 - t else t,
    };
}

/// Deterministically sample an interpolated property value from a `@keyframes` rule at `elapsed_ms`.
pub fn sampleKeyframeProperty(
    rule: KeyframeRule,
    desc: AnimationDescriptor,
    property: []const u8,
    elapsed_ms: f32,
    length_ctx: length_value.LengthContext,
) ?InterpolatedValue {
    const progress = computeAnimationProgress(desc, elapsed_ms) orelse return null;

    var prev_offset: f32 = -1.0;
    var prev_val: ?[]const u8 = null;
    var next_offset: f32 = 2.0;
    var next_val: ?[]const u8 = null;

    for (rule.stops) |stop| {
        const stop_val = findDeclValue(stop.declarations, property) orelse continue;
        if (stop.offset <= progress and stop.offset >= prev_offset) {
            prev_offset = stop.offset;
            prev_val = stop_val;
        }
        if (stop.offset >= progress and stop.offset <= next_offset) {
            next_offset = stop.offset;
            next_val = stop_val;
        }
    }

    if (prev_val == null and next_val == null) return null;
    const from_v = prev_val orelse next_val.?;
    const to_v = next_val orelse prev_val.?;

    if (prev_val == null or next_val == null or next_offset <= prev_offset) {
        return interpolateValues(from_v, to_v, 0.0, length_ctx);
    }

    const seg_t = std.math.clamp((progress - prev_offset) / (next_offset - prev_offset), 0.0, 1.0);
    return interpolateValues(from_v, to_v, seg_t, length_ctx);
}

/// Deterministically sample an interpolated CSS transition value at `elapsed_ms`.
pub fn sampleTransitionValue(
    from_val: []const u8,
    to_val: []const u8,
    desc: TransitionDescriptor,
    elapsed_ms: f32,
    length_ctx: length_value.LengthContext,
) ?InterpolatedValue {
    if (!std.math.isFinite(elapsed_ms) or !std.math.isFinite(desc.duration_ms) or !std.math.isFinite(desc.delay_ms)) {
        return null;
    }
    const local_ms = elapsed_ms - desc.delay_ms;
    if (local_ms <= 0.0) {
        return interpolateValues(from_val, to_val, 0.0, length_ctx);
    }
    if (desc.duration_ms <= 0.0 or local_ms >= desc.duration_ms) {
        return interpolateValues(from_val, to_val, 1.0, length_ctx);
    }
    const raw_t = std.math.clamp(local_ms / desc.duration_ms, 0.0, 1.0);
    const eased = desc.timing_function.sample(raw_t);
    return interpolateValues(from_val, to_val, eased, length_ctx);
}

pub fn interpolateValues(
    from_raw: []const u8,
    to_raw: []const u8,
    t_in: f32,
    length_ctx: length_value.LengthContext,
) InterpolatedValue {
    const t = if (std.math.isFinite(t_in)) std.math.clamp(t_in, 0.0, 1.0) else 0.0;
    const from_s = source_text.trimCss(from_raw);
    const to_s = source_text.trimCss(to_raw);

    // 1. Color interpolation
    if (color_mod.parseColor(from_s)) |c1_v| {
        if (color_mod.parseColor(to_s)) |c2_v| {
            if (c1_v == .rgba and c2_v == .rgba) {
                const c1 = c1_v.rgba;
                const c2 = c2_v.rgba;
                return .{ .color = .{
                    .r = lerpU8(c1.r, c2.r, t),
                    .g = lerpU8(c1.g, c2.g, t),
                    .b = lerpU8(c1.b, c2.b, t),
                    .a = lerpU8(c1.a, c2.a, t),
                } };
            }
        }
    }

    // 2. Pure number interpolation (check before length so unitless `0` interpolates cleanly with `1`)
    if (std.fmt.parseFloat(f32, from_s)) |n1| {
        if (std.fmt.parseFloat(f32, to_s)) |n2| {
            if (std.math.isFinite(n1) and std.math.isFinite(n2)) {
                return .{ .number = n1 + (n2 - n1) * t };
            }
        } else |_| {}
    } else |_| {}

    // 3. Length interpolation
    if (length_value.parseLength(from_s)) |l1| {
        if (length_value.parseLength(to_s)) |l2| {
            if (l1.tryToPx(length_ctx)) |px1| {
                if (l2.tryToPx(length_ctx)) |px2| {
                    return .{ .length_px = px1 + (px2 - px1) * t };
                }
            }
        }
    }

    // 4. Discrete fallback (50% flip)
    return .{ .discrete = if (t < 0.5) from_s else to_s };
}

fn lerpU8(a: u8, b: u8, t: f32) u8 {
    const af: f32 = @floatFromInt(a);
    const bf: f32 = @floatFromInt(b);
    const v = @round(af + (bf - af) * t);
    return @intFromFloat(std.math.clamp(v, 0.0, 255.0));
}

fn findDeclValue(decls: []const stylesheet.Declaration, property: []const u8) ?[]const u8 {
    var found: ?[]const u8 = null;
    for (decls) |d| {
        if (std.ascii.eqlIgnoreCase(d.property, property)) {
            found = d.value;
        }
    }
    return found;
}

fn stripQuotes(s: []const u8) []const u8 {
    if (s.len >= 2 and ((s[0] == '"' and s[s.len - 1] == '"') or (s[0] == '\'' and s[s.len - 1] == '\''))) {
        return s[1 .. s.len - 1];
    }
    return s;
}

fn splitCommaTopLevel(allocator: std.mem.Allocator, raw: []const u8) ![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    errdefer list.deinit(allocator);

    var i: usize = 0;
    var start: usize = 0;
    var pdepth: usize = 0;
    var quote: u8 = 0;

    while (i <= raw.len) : (i += 1) {
        const at_end = (i == raw.len);
        if (!at_end) {
            const c = raw[i];
            if (quote != 0) {
                if (c == '\\' and i + 1 < raw.len) {
                    i += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                pdepth += 1;
                continue;
            }
            if (c == ')' and pdepth > 0) {
                pdepth -= 1;
                continue;
            }
            if (c != ',' or pdepth > 0) continue;
        }
        const part = source_text.trimCss(raw[start..i]);
        start = i + 1;
        if (part.len > 0) {
            try list.append(allocator, part);
        }
    }
    return list.toOwnedSlice(allocator);
}

fn splitWhitespaceTopLevel(allocator: std.mem.Allocator, raw: []const u8) ![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    errdefer list.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len) {
        while (i < raw.len and tokenizer.isWhitespace(raw[i])) : (i += 1) {}
        if (i >= raw.len) break;
        const start = i;
        var pdepth: usize = 0;
        var quote: u8 = 0;
        while (i < raw.len) : (i += 1) {
            const c = raw[i];
            if (quote != 0) {
                if (c == '\\' and i + 1 < raw.len) {
                    i += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                pdepth += 1;
            } else if (c == ')' and pdepth > 0) {
                pdepth -= 1;
            } else if (tokenizer.isWhitespace(c) and pdepth == 0) {
                break;
            }
        }
        const tok = raw[start..i];
        if (tok.len > 0) {
            try list.append(allocator, tok);
        }
    }
    return list.toOwnedSlice(allocator);
}

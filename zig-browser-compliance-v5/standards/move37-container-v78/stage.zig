//! Bridge a verified ancestor-size stage into the unmodified query evaluator.
//! This module does not compute styles, fit intrinsic boxes or traverse DOM.
const std = @import("std");
const values = @import("container_values.zig");

pub const Unit = u32; // quantized 1/64 CSS px, not pixels from a transformed AABB
const max_quantized: Unit = 16_777_216 * 64;
const max_ancestors: usize = 128;
const max_names: usize = 16;

pub const FixedBorder = struct {
    independent_css_px64: Unit,
    padding_start: Unit,
    padding_end: Unit,
    border_start: Unit,
    border_end: Unit,
};

pub const Axis = union(enum) {
    /// Independently verified used content-box measurement from layout.
    used_content_px64: Unit,
    /// Fixed independently established border-box CSS extent, before floor
    /// at the applicable edge sum. Only a verified no-scrollbar axis may
    /// use this conversion; no intrinsic/layout default estimate allowed.
    fixed_border_box: FixedBorder,
    unresolved,
};

pub const Principal = union(enum) {
    /// Exporter verified the principal layout-containment box exists,
    /// is unfragmented and these axes are independent of descendant style.
    single: struct { inline_extent: Axis, block_extent: Axis = .unresolved },
    /// Exact absent principal box, not a failed layout lookup.
    absent,
    unknown,
};

pub const Candidate = struct {
    generation: u64,
    names: []const []const u8 = &.{},
    containment: values.SizeContainment,
    writing_mode: values.WritingMode,
    principal: Principal,
};

pub const Context = struct {
    /// Bind DOM tree, cascade inputs, geometry, root metrics and viewport
    /// atomically. Even viewport changes without DOM mutation invalidate it.
    generation: u64,
    scope: enum { complete_nearest_first, unverified },
    root_font_px64: Unit,
};

pub const State = values.State;
pub const Result = union(enum) { known: State, deferred, unsupported };

pub fn contentExtent(axis: Axis) ?Unit {
    switch (axis) {
        .unresolved => return null,
        .used_content_px64 => |known| return if (known <= max_quantized) known else null,
        .fixed_border_box => |f| {
            if (f.independent_css_px64 > max_quantized) return null;
            const edges: u64 = @as(u64, f.padding_start) + f.padding_end + f.border_start + f.border_end;
            if (edges > max_quantized) return null;
            return if (f.independent_css_px64 >= edges) f.independent_css_px64 - @as(Unit, @intCast(edges)) else 0;
        },
    }
}

fn cssPx(value: Unit) f64 {
    return @as(f64, @floatFromInt(value)) / 64.0;
}

/// The caller may only paint conditional declarations from .known matches.
/// A valid but unmeasurable query defers certification; it is not false.
/// No emitted CSS or CSSOM mutation, no viewport fallback, and no escape
/// hatch for stylesheet or DOM parser uncertainty.
pub fn evaluate(raw: []const u8, context: Context, ancestor_candidates: []const Candidate) Result {
    const query = values.parse(raw) orelse return .unsupported;
    if (context.scope == .unverified or context.generation == 0 or
        context.root_font_px64 == 0 or context.root_font_px64 > max_quantized or
        ancestor_candidates.len > max_ancestors)
        return .deferred;
    var records: [max_ancestors]values.Ancestor = undefined;
    for (ancestor_candidates, records[0..ancestor_candidates.len]) |c, *record| {
        if (c.generation != context.generation or c.names.len > max_names) return .deferred;
        // A known nonmatching name cannot be selected by this query.
        if (query.name) |name| {
            var matched_name = false;
            for (c.names) |candidate_name| if (std.mem.eql(u8, candidate_name, name)) {
                matched_name = true;
                break;
            };
            if (!matched_name) {
                record.* = .{};
                continue;
            }
        }
        record.* = .{ .names = c.names, .containment = c.containment, .writing_mode = c.writing_mode };
        if (c.containment == .none) continue;
        switch (c.principal) {
            .unknown => return .deferred,
            .absent => {}, // evaluator will yield unknown if selected by its eligibility rules
            .single => |dimensions| {
                const inline_extent = contentExtent(dimensions.inline_extent) orelse return .deferred;
                const block_extent = if (c.containment == .size)
                    cssPx(contentExtent(dimensions.block_extent) orelse return .deferred)
                else
                    // Evaluator only permits queries over .inline_size's
                    // contained inline axis. Poison the unavailable field;
                    // if that invariant changes, never emit a guessed size.
                    std.math.nan(f64);
                record.content_box = switch (c.writing_mode) {
                    .horizontal => .{ .width = cssPx(inline_extent), .height = block_extent },
                    .vertical => .{ .width = block_extent, .height = cssPx(inline_extent) },
                };
            },
        }
    }
    return .{ .known = query.evaluate(records[0..ancestor_candidates.len], cssPx(context.root_font_px64)) };
}

fn number(token: ?[]const u8) !Unit {
    return std.fmt.parseInt(Unit, token orelse return error.MissingWitness, 10);
}

test "same authored conditions and independent measured extents as pinned Chromium" {
    var rows = std.mem.tokenizeScalar(u8, @embedFile("fixtures.tsv"), '\n');
    var tested: u64 = 0;
    while (rows.next()) |row| {
        tested += 1;
        var cols = std.mem.splitScalar(u8, row, '\t');
        _ = cols.next(); // identity
        const query = cols.next().?;
        const expected = try number(cols.next()) != 0;
        const root = try number(cols.next());
        const count = try number(cols.next());
        try std.testing.expect(count <= 2);
        var isolated: [2]Candidate = undefined;
        for (isolated[0..count]) |*c| {
            const writing: values.WritingMode = if (try number(cols.next()) == 0) .horizontal else .vertical;
            const containment: values.SizeContainment = if (try number(cols.next()) == 0) .inline_size else .size;
            const name = cols.next().?;
            const names: []const []const u8 = if (std.mem.eql(u8, name, "route")) &.{"route"} else if (std.mem.eql(u8, name, "other")) &.{"other"} else &.{};
            const mode = try number(cols.next());
            const inline_value = try number(cols.next());
            const block_value = try number(cols.next());
            var insets: [4]Unit = undefined;
            for (&insets) |*v| v.* = try number(cols.next());
            const measured_inline = try number(cols.next());
            const measured_block = try number(cols.next());
            var inline_extent: Axis = .{ .used_content_px64 = inline_value };
            var block_extent: Axis = .{ .used_content_px64 = block_value };
            if (mode == 1) {
                inline_extent = .{ .fixed_border_box = .{ .independent_css_px64 = inline_value, .padding_start = insets[0], .padding_end = insets[1], .border_start = 0, .border_end = 0 } };
                block_extent = .{ .fixed_border_box = .{ .independent_css_px64 = block_value, .padding_start = insets[2], .padding_end = insets[3], .border_start = 0, .border_end = 0 } };
            }
            try std.testing.expectEqual(measured_inline, contentExtent(inline_extent).?);
            if (containment == .size) try std.testing.expectEqual(measured_block, contentExtent(block_extent).?);
            c.* = .{ .generation = tested, .names = names, .containment = containment, .writing_mode = writing, .principal = .{ .single = .{
                .inline_extent = inline_extent,
                .block_extent = if (containment == .size) block_extent else .unresolved,
            } } };
        }
        try std.testing.expect(cols.next() == null);
        const result = evaluate(query, .{ .generation = tested, .scope = .complete_nearest_first, .root_font_px64 = root }, isolated[0..count]);
        try std.testing.expect(result == .known);
        try std.testing.expectEqual(expected, result.known == .matches);
    }
    try std.testing.expectEqual(@as(u64, 18), tested);
}

test "cannot promote a dependent or stale measurement into a CSS verdict" {
    const context: Context = .{ .generation = 12, .scope = .complete_nearest_first, .root_font_px64 = 16 * 64 };
    const near: Candidate = .{ .generation = 11, .containment = .inline_size, .writing_mode = .horizontal, .principal = .{ .single = .{ .inline_extent = .{ .used_content_px64 = 512 * 64 } } } };
    const far: Candidate = .{ .generation = 12, .containment = .size, .writing_mode = .horizontal, .principal = .{ .single = .{ .inline_extent = .{ .used_content_px64 = 1536 * 64 }, .block_extent = .{ .used_content_px64 = 50 * 64 } } } };
    const query = "not (min-width:1200px)";
    try std.testing.expect(evaluate(query, context, &.{ near, far }) == .deferred);
    var resized = near;
    resized.generation = 12;
    resized.principal.single.inline_extent = .unresolved;
    try std.testing.expect(evaluate(query, context, &.{ resized, far }) == .deferred);
    resized.principal = .absent;
    try std.testing.expectEqual(State.unknown, evaluate(query, context, &.{ resized, far }).known);
    resized.principal = .{ .single = .{ .inline_extent = .{ .used_content_px64 = 1400 * 64 } } };
    try std.testing.expectEqual(State.does_not_match, evaluate(query, context, &.{ resized, far }).known);
    try std.testing.expectEqual(State.unknown, evaluate("not (min-height:1200px)", context, &.{resized}).known);
    try std.testing.expect(evaluate("style(--foo:1)", context, &.{resized}) == .unsupported);
    try std.testing.expectEqual(@as(Unit, 0), contentExtent(.{ .fixed_border_box = .{ .independent_css_px64 = 10, .padding_start = 20, .padding_end = 30, .border_start = 40, .border_end = 50 } }).?);
}

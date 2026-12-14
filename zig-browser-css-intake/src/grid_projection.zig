//! Computed Grid style converted to typed layout values. No document, archive,
//! frame, or paint authority enters this module.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");

fn gridTracks(allocator: std.mem.Allocator, list: ?cascade.Grid.List) ![]const layout.grid.Track {
    const selected = list orelse return &.{};
    if (selected.expandedLen() == 0) return &.{};
    if (selected.expandedLen() > layout.grid.max_tracks) return error.UnsupportedGridScope;
    const out = try allocator.alloc(layout.grid.Track, selected.expandedLen());
    for (out, 0..) |*track, index| {
        const input = selected.trackAt(index);
        const length: layout.grid.Length = switch (input.unit) {
            .px64 => .{ .px_64 = input.minimum },
            .percent => .{ .percent = input.minimum },
        };
        track.* = if (input.min_content_track)
            .min_content
        else if (input.auto_track)
            (if (input.minimum_is_auto) .auto else .{ .auto_above = input.minimum })
        else if (input.flex) |factor|
            .{ .flex = .{ .minimum = length, .factor = factor, .minimum_is_auto = input.minimum_is_auto } }
        else if (input.maximum) |maximum|
            .{ .bounded = .{ .minimum = length, .maximum = switch (input.unit) {
                .px64 => .{ .px_64 = maximum },
                .percent => .{ .percent = maximum },
            } } }
        else
            .{ .fixed = length };
    }
    return out;
}

fn gridContentAlignment(value: cascade.JustifyContent, inline_axis: bool) !layout.grid.Alignment {
    return switch (value) {
        .normal, .stretch, .start, .flex_start => .start,
        .end, .flex_end => .end,
        .left => if (inline_axis) .start else error.UnsupportedGridScope,
        .right => if (inline_axis) .end else error.UnsupportedGridScope,
        .center => .center,
        .space_between => .space_between,
        .space_around => .space_around,
        .space_evenly => .space_evenly,
    };
}

fn gridAreaTrackExtent(allocator: std.mem.Allocator, explicit: []const layout.grid.Track, auto_tracks: []const layout.grid.Track, extent: u8) ![]const layout.grid.Track {
    if (explicit.len >= extent) return explicit;
    if (extent > layout.grid.max_tracks or auto_tracks.len > 1) return error.UnsupportedGridScope;
    const expanded = try allocator.alloc(layout.grid.Track, extent);
    @memcpy(expanded[0..explicit.len], explicit);
    for (expanded[explicit.len..], 0..) |*track, i|
        track.* = if (auto_tracks.len == 0) .auto else auto_tracks[i % auto_tracks.len];
    return expanded;
}

pub fn mapGridTemplate(allocator: std.mem.Allocator, style: cascade.Style, static_visible: bool) !layout.GridTemplate {
    if (style.align_items != null and style.align_items != .normal and style.align_items != .stretch and style.align_items != .center)
        return error.UnsupportedGridScope;
    if (style.grid_template_rows != null and style.grid_template_rows.?.subgrid) return error.UnsupportedGridScope;
    const subgrid_columns = style.grid_template_columns != null and style.grid_template_columns.?.subgrid;
    const justify = style.justify_content orelse .normal;
    const align_content = style.align_content orelse .normal;
    const areas = style.grid_template_areas orelse cascade.Grid.Areas{};
    if (areas.rows != 0 and ((style.grid_template_columns != null and style.grid_template_columns.?.auto_repeat != null) or
        (style.grid_template_rows != null and style.grid_template_rows.?.auto_repeat != null)))
        return error.UnsupportedGridScope;
    const explicit_columns = try gridTracks(allocator, style.grid_template_columns);
    const explicit_rows = try gridTracks(allocator, style.grid_template_rows);
    const auto_rows = try gridTracks(allocator, style.grid_auto_rows);
    const auto_columns = try gridTracks(allocator, style.grid_auto_columns);
    return .{
        .subgrid_columns = subgrid_columns,
        .subgrid_column_gap = if (subgrid_columns and style.column_gap != null and style.column_gap.? == .px) style.column_gap.?.px else null,
        .columns = if (subgrid_columns) explicit_columns else try gridAreaTrackExtent(allocator, explicit_columns, auto_columns, areas.columns),
        .rows = try gridAreaTrackExtent(allocator, explicit_rows, auto_rows, areas.rows),
        .auto_rows = auto_rows,
        .auto_columns = auto_columns,
        .row_repeat = if (style.grid_template_rows) |r| if (r.auto_repeat) |range| .{ .start = range.start, .len = range.len, .collapse = range.collapse } else null else null,
        .column_repeat = if (style.grid_template_columns) |c| if (c.auto_repeat) |range| .{ .start = range.start, .len = range.len, .collapse = range.collapse } else null else null,
        .mode = switch (style.grid_auto_flow orelse .row) {
            .row => .row_sparse,
            .column => .column_sparse,
            .row_dense => .row_dense,
            .column_dense => .column_dense,
        },
        .stretch_rows = align_content == .normal or align_content == .stretch,
        .stretch_columns = justify == .normal or justify == .stretch,
        .align_rows = try gridContentAlignment(align_content, false),
        .align_columns = try gridContentAlignment(justify, true),
        .allow_visible_overflow = static_visible and style.box_shadow == null and
            (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible,
        .row_gap = style.row_gap orelse 0,
        .column_gap = style.flexGridColumnGap(),
        .justify_items_inline = switch (style.justify_items orelse .normal) {
            .normal, .stretch => .stretch,
            .start => .start,
            .center => .center,
            .end => .end,
        },
        .align_items_at_center = style.align_items == .center,
    };
}

fn gridAuthoredLine(source: ?cascade.Grid.Line, parent: ?cascade.Grid.List, areas: ?cascade.Grid.Areas, inline_axis: bool, startward: bool) !layout.grid.Line {
    return switch (source orelse .auto) {
        .auto => .auto,
        .line => |n| .{ .positive = n },
        .from_end => |n| .{ .from_end = n },
        .span => |n| .{ .span = n },
        .named => |name| name: {
            if (areas) |specified| if (specified.rows != 0) {
                // Subgrid names also depend on the inherited parent span,
                // which is not established by this mapped child style.
                if (parent != null and parent.?.subgrid) return error.UnsupportedGridScope;
                break :name .{ .positive = specified.resolve(parent, name, inline_axis, startward) orelse return error.UnsupportedGridScope };
            };
            break :name .{ .positive = (parent orelse return error.UnsupportedGridScope).resolveName(name, startward) orelse return error.UnsupportedGridScope };
        },
    };
}

/// Paint polarity is separate from layout participation. Never drop a
/// zero-alpha box here, and never use this fact to bypass a paint gate.
pub fn endTextPaint(style: cascade.Style) ?layout.GridEndTextPaint {
    if ((style.white_space orelse .normal) != .nowrap or
        (style.direction orelse .ltr) != .ltr or (style.position orelse .static) != .static or
        (style.visibility orelse .visible) != .visible or
        (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
        style.hasUsedBorder() or style.hasCornerPaint() or style.background_image != null or
        style.background_color != null or style.outline_style != null or style.box_shadow != null or
        style.transform != null or style.translate != null or style.z_index != null or
        style.animation_effect == .possible or (style.text_align orelse .start) != .start or
        (style.text_transform orelse .none) != .none) return null;
    const opacity = style.opacity orelse 1;
    if (opacity == 0) return .transparent;
    if (opacity == 1 and (style.filter orelse .none) == .none) return .ink;
    return null;
}

pub fn gridSelfAlignment(specified: ?cascade.AlignSelf, inline_axis: bool) !?layout.GridItemAlignment {
    return switch (specified orelse .auto) {
        .auto => null,
        .normal, .stretch => .stretch,
        .center => .center,
        .start => if (inline_axis) .start else error.UnsupportedGridScope,
        .end => if (inline_axis) .end else error.UnsupportedGridScope,
        else => error.UnsupportedGridScope,
    };
}

pub fn mapGridItem(style: cascade.Style, container: cascade.Style) !layout.grid.Item {
    if ((style.order orelse 0) != 0) return error.UnsupportedGridScope;
    _ = try gridSelfAlignment(style.align_self, false);
    _ = try gridSelfAlignment(style.justify_self, true);
    return .{ .authored = .{
        .row_start = try gridAuthoredLine(style.grid_row_start, container.grid_template_rows, container.grid_template_areas, false, true),
        .row_end = try gridAuthoredLine(style.grid_row_end, container.grid_template_rows, container.grid_template_areas, false, false),
        .column_start = try gridAuthoredLine(style.grid_column_start, container.grid_template_columns, container.grid_template_areas, true, true),
        .column_end = try gridAuthoredLine(style.grid_column_end, container.grid_template_columns, container.grid_template_areas, true, false),
    } };
}

test "Grid projection preserves explicit columns and child line ownership" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const container: cascade.Style = .{
        .display = .grid,
        .grid_template_columns = try cascade.Grid.List.parse("auto repeat(2,minmax(0,1fr))"),
        .row_gap = 40,
    };
    const template = try mapGridTemplate(arena.allocator(), container, true);
    try std.testing.expectEqual(@as(usize, 3), template.columns.len);
    try std.testing.expect(template.columns[0] == .auto);
    try std.testing.expect(template.columns[2] == .flex);
    try std.testing.expectEqual(@as(u32, 40), template.row_gap);
    const item = try mapGridItem(.{ .grid_column_start = .{ .line = 2 }, .grid_column_end = .{ .span = 1 } }, container);
    try std.testing.expect(item.authored.?.column_start == .positive);
    try std.testing.expect(item.authored.?.column_end == .span);
    try std.testing.expectError(error.UnsupportedGridScope, mapGridItem(.{ .order = 1 }, container));
}

test "Grid item minimum distinguishes a zero authored floor from the auto keyword" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const tmpl = try mapGridTemplate(arena.allocator(), .{
        .display = .grid,
        .grid_template_columns = try cascade.Grid.List.parse("auto minmax(auto,auto) minmax(0px,auto) minmax(11px,auto)"),
    }, true);
    try std.testing.expect(tmpl.columns[0] == .auto and tmpl.columns[1] == .auto);
    try std.testing.expectEqual(@as(u32, 0), tmpl.columns[2].auto_above);
    try std.testing.expectEqual(@as(u32, 11 * 64), tmpl.columns[3].auto_above);
}

test "Grid inline item default END is independent of content and child self alignment" {
    const a = std.testing.allocator;
    const parsed = try cascade.parse("div{display:grid;justify-items:end;justify-content:start}.item{justify-self:start}");
    const parent = try parsed.compute(.{ .tag = "div" });
    const child = try parsed.compute(.{ .tag = "div", .classes = &.{"item"} });
    try std.testing.expectEqual(cascade.JustifyItems.end, parent.justify_items.?);
    try std.testing.expectEqual(layout.GridItemAlignment.end, (try mapGridTemplate(a, parent, true)).justify_items_inline);
    try std.testing.expectEqual(layout.GridItemAlignment.start, (try gridSelfAlignment(child.justify_self, true)).?);
    try std.testing.expectEqual(layout.grid.Alignment.start, (try mapGridTemplate(a, parent, true)).align_columns);
    try std.testing.expectEqual(layout.GridItemAlignment.stretch, (try mapGridTemplate(a, .{}, true)).justify_items_inline);
    try std.testing.expectEqual(layout.GridEndTextPaint.transparent, endTextPaint(.{ .white_space = .nowrap, .opacity = 0 }).?);
    try std.testing.expectEqual(layout.GridEndTextPaint.ink, endTextPaint(.{ .white_space = .nowrap }).?);
    try std.testing.expect(endTextPaint(.{ .white_space = .nowrap, .opacity = 0.5 }) == null);
}

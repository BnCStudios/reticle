//! CSS/DOM-certified intrinsic contribution for a neutral desktop local link
//! roster. No icon geometry, action creation, or unrelated viewport behavior.
const std = @import("std");
const unit: u32 = 64;
pub const Link = struct {
    wrapper: u16,
    anchor: u16,
    parent: u16, // link's actual DOM parent
    wrapper_parent: u16,
    visual_text: []const u8,
    shaped_advance: u32, // px64 from the actual whole-run stock font
    pads: struct { start: u32, end: u32, before: u32, after: u32 },
    line_height: u32,
    local_source_href: bool,
    passive_auto_min_wrapper: bool,
    cyclic_fill_link: bool,
};
pub const Placed = struct {
    wrapper: u16,
    anchor: u16,
    inline_offset_64: u32,
    border_inline_64: u32,
    border_block_64: u32,
    label_inline_64: u32,
    label_block_64: u32,
};
pub const Group = struct {
    source: u16,
    /// Min-content/max-content coincide in this nowrap token subset.
    intrinsic_inline_64: u32,
    intrinsic_block_64: u32,
    members: [4]Placed,

    /// All flex wrappers start with zero basis and freeze at auto minima;
    /// do not reuse this result for injected spare space or clipped shrink.
    pub fn validateAssignedInline(group: Group, used_64: u32) !void {
        if (used_64 != group.intrinsic_inline_64) return error.UnprovedDesktopLinkTransfer;
    }
};

pub fn measure(owner: u16, gap_64: u32, links: [4]Link) !Group {
    if (owner == 0 or gap_64 > 64 * unit) return error.UnprovedDesktopLinkRoster;
    var out: Group = .{ .source = owner, .intrinsic_inline_64 = 0, .intrinsic_block_64 = 0, .members = undefined };
    var after = owner;
    for (links, &out.members, 0..) |link, *placed, i| {
        if (link.wrapper <= after or link.anchor <= link.wrapper or link.parent != link.wrapper or link.wrapper_parent != owner or
            !link.local_source_href or !link.passive_auto_min_wrapper or !link.cyclic_fill_link or
            link.visual_text.len < 2 or link.visual_text.len > 64 or link.shaped_advance == 0 or link.shaped_advance > 512 * unit or
            link.pads.start > 64 * unit or link.pads.start != link.pads.end or
            link.pads.before > 64 * unit or link.pads.before != link.pads.after or
            link.line_height == 0 or link.line_height > 128 * unit)
            return error.UnprovedDesktopLinkRoster;
        for (link.visual_text) |c| if (!std.ascii.isAlphabetic(c)) return error.UnprovedDesktopLinkRoster;
        const width = link.pads.start + link.shaped_advance + link.pads.end;
        const height = link.pads.before + link.line_height + link.pads.after;
        if (i != 0) out.intrinsic_inline_64 += gap_64;
        placed.* = .{
            .wrapper = link.wrapper,
            .anchor = link.anchor,
            .inline_offset_64 = out.intrinsic_inline_64,
            .border_inline_64 = width,
            .border_block_64 = height,
            .label_inline_64 = out.intrinsic_inline_64 + link.pads.start,
            .label_block_64 = link.pads.before,
        };
        out.intrinsic_inline_64 += width;
        out.intrinsic_block_64 = @max(out.intrinsic_block_64, height);
        after = link.anchor;
    }
    // Stretching the wrappers can give their sole child new cross sizing.
    // The current proof is limited to the actual equal strut and edges.
    for (out.members) |link| if (link.border_block_64 != out.intrinsic_block_64) return error.UnprovedDesktopLinkTransfer;
    return out;
}

test "unequal automatic minima preserve genuine anchor identity and padding" {
    const widths = [_]u32{ 2573, 4525, 5254, 2043 };
    const words = [_][]const u8{ "Learn", "Reference", "Community", "Blog" };
    var links: [4]Link = undefined;
    for (&links, 0..) |*link, i| {
        const wrapper: u16 = @intCast(139 + 3 * i);
        link.* = .{ .wrapper = wrapper, .anchor = wrapper + 1, .parent = wrapper, .wrapper_parent = 138, .visual_text = words[i], .shaped_advance = widths[i], .pads = .{ .start = 12 * unit, .end = 12 * unit, .before = 6 * unit, .after = 6 * unit }, .line_height = 30 * unit, .local_source_href = true, .passive_auto_min_wrapper = true, .cyclic_fill_link = true };
    }
    const group = try measure(138, 6 * unit, links);
    try std.testing.expectEqual(@as(u32, 21691), group.intrinsic_inline_64);
    try std.testing.expectEqual(@as(u32, 42 * unit), group.intrinsic_block_64);
    try std.testing.expectEqual(@as(u32, 4493), group.members[1].inline_offset_64);
    try std.testing.expectEqual(@as(u32, 4109), group.members[0].border_inline_64);
    try std.testing.expectEqual(@as(u32, 6061), group.members[1].border_inline_64);
    try group.validateAssignedInline(21691);
    try std.testing.expectError(error.UnprovedDesktopLinkTransfer, group.validateAssignedInline(22000));
    for (&links) |*link| {
        link.pads.start += 8 * unit;
        link.pads.end += 8 * unit;
    }
    try std.testing.expectEqual(@as(u32, 25787), (try measure(138, 6 * unit, links)).intrinsic_inline_64);
    links[1].parent = 138;
    try std.testing.expectError(error.UnprovedDesktopLinkRoster, measure(138, 6 * unit, links));
    links[1].parent = links[1].wrapper;
    links[0].local_source_href = false;
    try std.testing.expectError(error.UnprovedDesktopLinkRoster, measure(138, 6 * unit, links));
}

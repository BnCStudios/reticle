//! Bounded cross-fit and signed auto-column geometry for an H2 / P title
//! card. This module consumes source-attested font/run measurements; it
//! never obtains paint authority or substitutes for the containing flex row.
const std = @import("std");
const hold = error.UnprovedContainedIntroCard;

pub const Scope = struct {
    parent: u32,
    owner: u32,
    parent_content_inline: u32,
    max_inline: u32,
    pad_inline_edge: u32,
};

pub const InlineContribution = struct {
    source: u32,
    parent: u32,
    min_content: u32,
    max_content: u32,
    max_inline: u32,
    /// Exactly authored 100% for the heading, ordinary auto for the prose.
    fill: bool,
    before: i32,
    after: u32,
};

pub const Inline = struct { source: u32, x: u32, width: u32 };
pub const Cross = struct { source: u32, x: u32, width: u32, children: [2]Inline };
pub const LineBlock = struct { source: u32, parent: u32, inline_used: u32, block_used: u32 };
pub const Child = struct { x: u32, y: i32, width: u32, height: u32 };
pub const Geometry = struct { card: Child, contents: [2]Child };

pub fn crossFit(scope: Scope, lanes: [2]InlineContribution) !Cross {
    if (scope.parent == 0 or scope.parent >= scope.owner or scope.owner >= lanes[0].source or
        lanes[0].source >= lanes[1].source or !lanes[0].fill or lanes[1].fill or
        scope.parent_content_inline == 0 or scope.parent_content_inline > 262144 or
        scope.max_inline == 0 or scope.max_inline > 262144 or scope.pad_inline_edge > 16384)
        return hold;
    const padding = scope.pad_inline_edge * 2;
    const offered = @min(scope.parent_content_inline, scope.max_inline);
    if (offered <= padding) return hold;
    var low: u32 = 0;
    var high: u32 = 0;
    for (lanes) |lane| {
        if (lane.parent != scope.owner or lane.min_content == 0 or lane.min_content > lane.max_content or
            lane.max_content > 1048576 or lane.max_inline == 0 or lane.max_inline > 262144 or
            lane.before < -32768 or lane.before > 32768 or lane.after > 32768)
            return hold;
        low = @max(low, @min(lane.min_content, lane.max_inline));
        high = @max(high, @min(lane.max_content, lane.max_inline));
    }
    // The percentage heading is cyclic in the parent's intrinsic pass;
    // resolve it only after the parent's cross size is chosen. Do not
    // enroll overflowing min-content or asymmetric inline edge cases.
    const available = offered - padding;
    if (low > available) return hold;
    const used = @min(available, high);
    var result: Cross = .{
        .source = scope.owner,
        .x = (scope.parent_content_inline - used - padding) / 2,
        .width = used + padding,
        .children = undefined,
    };
    for (lanes, 0..) |lane, i| {
        const inline_used = @min(@min(used, lane.max_inline), if (lane.fill) used else lane.max_content);
        result.children[i] = .{ .source = lane.source, .x = scope.pad_inline_edge + (used - inline_used) / 2, .width = inline_used };
    }
    return result;
}

pub fn bind(scope: Scope, lanes: [2]InlineContribution, blocks: [2]LineBlock) !Geometry {
    const cross = try crossFit(scope, lanes);
    var cursor: i32 = 0;
    var result: Geometry = .{ .card = .{ .x = cross.x, .y = 0, .width = cross.width, .height = 0 }, .contents = undefined };
    for (lanes, blocks, cross.children, 0..) |lane, block, placed, i| {
        if (block.source != placed.source or block.parent != cross.source or block.inline_used != placed.width or
            block.block_used == 0 or block.block_used > 262144)
            return hold;
        cursor += lane.before;
        result.contents[i] = .{ .x = placed.x, .y = cursor, .width = placed.width, .height = block.block_used };
        cursor += @as(i32, @intCast(block.block_used + lane.after));
    }
    if (cursor <= 0) return hold;
    result.card.height = @intCast(cursor);
    return result;
}

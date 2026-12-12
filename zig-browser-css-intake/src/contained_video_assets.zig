//! Independently retain the declared background resource and related video
//! action under their actual source owners. Resource selection, fetch and
//! paint happen in a different phase. No fake response is generated here.
const std = @import("std");

pub const Error = error{UnprovedPreviewAsset};
const guard = error.UnprovedPreviewAsset;
pub const Asset = struct {
    source: u16,
    related_action: u16,
    parent: u16,
    local_path: []const u8,
    video_href: []const u8,
};
pub const Evidence = struct {
    row: u16,
    thumbnail: u16,
    action: u16,
    actual_thumb_parent: u16,
    actual_action_parent: u16,
    inline_source: []const u8,
    thumbnail_href: []const u8,
    action_href: []const u8,
    media_link_hidden_to_ax: bool,
    thumbnail_tabindex_negative: bool,
};

pub fn bind(e: Evidence) Error!Asset {
    if (e.row == 0 or e.row >= e.thumbnail or e.thumbnail >= e.action or
        e.row != e.actual_thumb_parent or e.row != e.actual_action_parent or
        !e.media_link_hidden_to_ax or !e.thumbnail_tabindex_negative or
        !std.mem.eql(u8, e.thumbnail_href, e.action_href) or
        !std.mem.startsWith(u8, e.action_href, "https://") or e.action_href.len > 240)
        return guard;
    for (e.action_href) |c| if (c <= ' ' or c >= 0x7f or c == '\\') return guard;
    // Bounded literal only; canonical CSS parsing/capture remains a
    // caller obligation before fetching. This accepts neither a data URL,
    // network authority, inline fragment, encoded alias nor unresolved var.
    const prefix = "background-image:url(";
    if (!std.mem.startsWith(u8, e.inline_source, prefix) or !std.mem.endsWith(u8, e.inline_source, ")")) return guard;
    const path = e.inline_source[prefix.len .. e.inline_source.len - 1];
    if (path.len < 5 or path.len > 160 or path[0] != '/' or path[1] == '/') return guard;
    var segments = std.mem.splitScalar(u8, path[1..], '/');
    while (segments.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) return guard;
        for (seg) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '.' and c != '-') return guard;
    }
    if (!std.mem.endsWith(u8, path, ".webp") and !std.mem.endsWith(u8, path, ".jpg") and !std.mem.endsWith(u8, path, ".png")) return guard;
    return .{ .source = e.thumbnail, .parent = e.row, .related_action = e.action, .local_path = path, .video_href = e.action_href };
}

/// Eventual loading phase is attached to a *proved* compositor phase.
/// Fresh skipped retains its declared reference as a pending obligation;
/// this method never approves offscreen recognition or a synthetic response.
pub const Phase = enum { unproved, fresh_skipped, active, retained_skipped };
pub const Disposition = enum { hold, pending, resolve_original };
pub fn disposition(phase: Phase, painted_before: bool) Disposition {
    return switch (phase) {
        .unproved => .hold,
        .fresh_skipped => if (painted_before) .hold else .pending,
        .active => .resolve_original,
        .retained_skipped => if (painted_before) .pending else .hold,
    };
}

const example: Evidence = .{
    .row = 2,
    .thumbnail = 3,
    .action = 4,
    .actual_thumb_parent = 2,
    .actual_action_parent = 2,
    .inline_source = "background-image:url(/images/home/videos/example.webp)",
    .thumbnail_href = "https://example.test/videos/a",
    .action_href = "https://example.test/videos/a",
    .media_link_hidden_to_ax = true,
    .thumbnail_tabindex_negative = true,
};

test "literal resource and visible action remain separate original source obligations" {
    const asset = try bind(example);
    try std.testing.expectEqualStrings("/images/home/videos/example.webp", asset.local_path);
    try std.testing.expectEqual(@as(u16, 3), asset.source);
    try std.testing.expectEqual(@as(u16, 4), asset.related_action);
    try std.testing.expectEqual(Disposition.pending, disposition(.fresh_skipped, false));
    try std.testing.expectEqual(Disposition.resolve_original, disposition(.active, false));
    try std.testing.expectEqual(Disposition.hold, disposition(.unproved, false));
    try std.testing.expectEqual(Disposition.hold, disposition(.retained_skipped, false));
}
test "foreign roots, wrong source/action, traversal and missing style cannot borrow the image" {
    var e = example;
    e.actual_thumb_parent -= 1;
    try std.testing.expectError(guard, bind(e));
    e = example;
    e.thumbnail_href = "https://example.test/videos/b";
    try std.testing.expectError(guard, bind(e));
    for ([_][]const u8{
        "background-image:url(//example.test/z.png)",
        "background-image:url(/images/../z.png)",
        "background-image:url(/images/%2f.png)",
        "background-image:url(/images/z.png);background-image:none",
        "background-image:var(--thumb)",
        "background-image:url(/images/z.svg)",
    }) |v| {
        e = example;
        e.inline_source = v;
        try std.testing.expectError(guard, bind(e));
    }
}

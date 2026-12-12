//! Source-bound frame and action-map projection for the closed owned journey.
//! This layer has no transport; it can replay only its already held styles.
const std = @import("std");
const inline_doc = @import("owned_inline.zig");
const journey = @import("journey_http.zig");
const ParentEdge = @import("owned_parent_edge.zig").Edge;
const paint = @import("painter");
const layout = @import("layout");

pub const Policy = struct {
    options: layout.Options,
    prefs: paint.Preferences,
    fonts: *const paint.TrustedFonts,
    sheet_path: []const u8,

    pub fn renderDocument(self: Policy, page: *const inline_doc.Document, revision: inline_doc.Revision) !journey.VisualRevision {
        return self.render(page.allocator, page.path, page.source, page.stylesheet, revision, null);
    }

    pub fn render(self: Policy, a: std.mem.Allocator, path: journey.Path, source: []const u8, css: []const u8, revision: ?inline_doc.Revision, parent: ?ParentEdge) !journey.VisualRevision {
        var sheet: Sheet = .{ .document = path, .route = self.sheet_path, .bytes = css };
        var effective = self.prefs;
        if (revision) |view| effective.owned_link_revision = .{
            .document_sha256 = view.document,
            .tag_start = view.anchor_tag.start,
            .tag_end = view.anchor_tag.end,
            .id = view.id,
            .label = view.text,
            .href = view.href,
        };
        var out: std.Io.Writer.Allocating = .init(a);
        defer out.deinit();
        var receipt: paint.Certification = .{};
        try paint.snapshotWithTrustedFonts(a, source, self.options, effective, .{ .ctx = &sheet, .load = Sheet.load }, &receipt, self.fonts, &out.writer);
        if (!sheet.read) return error.UnlistedOwnedStylesheet;
        return fromSnapshot(a, &out, revision != null, parent);
    }
};

pub const Sheet = struct {
    document: journey.Path,
    route: []const u8,
    bytes: []const u8,
    read: bool = false,

    pub fn load(ptr: *anyopaque, href: []const u8, remaining: usize) ![]const u8 {
        const self: *Sheet = @ptrCast(@alignCast(ptr));
        const route = try self.document.resolve(href);
        if (self.read or self.bytes.len > remaining or !equal(route.slice(), self.route))
            return error.UnlistedOwnedStylesheet;
        self.read = true;
        return self.bytes;
    }
};

pub fn fromSnapshot(a: std.mem.Allocator, snapshot: *std.Io.Writer.Allocating, requires_single: bool, parent: ?ParentEdge) !journey.VisualRevision {
    if (snapshot.written().len > journey.max_frame_bytes) return error.NavigationFrameLimit;
    // Same snapshot for display and the visible-frame action admission.
    const Row = struct {
        id: u32,
        href: ?[]const u8 = null,
        rect: journey.HitRect,
        vertical_64: ?journey.VerticalGeometry = null,
    };
    const parsed = try std.json.parseFromSlice(struct { actions: []Row }, a, snapshot.written(), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    var links: journey.LinkSet = .{};
    for (parsed.value.actions) |action| {
        if (action.href) |href| {
            var hit = action.rect;
            hit.vertical_64 = action.vertical_64;
            const transport_path = if (parent) |edge| matched: {
                if (!equal(href, edge.href)) return error.InvalidOwnedParentEdge;
                break :matched edge.target;
            } else href;
            try links.addHit(action.id, transport_path, hit);
        }
    }
    if ((requires_single or parent != null) and (links.count != 1 or parsed.value.actions.len != 1))
        return error.UnsupportedOwnedLinkProjection;
    return .{ .frame_json = try snapshot.toOwnedSlice(), .links = links };
}

fn equal(left: []const u8, right: []const u8) bool {
    return std.mem.eql(u8, left, right);
}

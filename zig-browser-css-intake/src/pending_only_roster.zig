//! Bounded declarations for a distinct zero-read group. This leaf cannot
//! answer a material lookup, fetch, observe a status, or publish a frame.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const picture = @import("picture_source.zig");
const sizes = @import("responsive_image_sizes.zig");
const root = @import("background_placement_witness.zig");
const media = @import("responsive_resource_lifecycle.zig");
const figure = @import("pending_inline_figure.zig");
const literal = @import("pending_literal_png_key.zig");

pub const max_opaque = 12; // existing physical readiness-set capacity
pub const max_material = 32; // unchanged ordinary broker census
const max_route = 512;
pub const Kind = enum { responsive_img, ordered_picture, literal_png };
pub const Error = error{ UnprovedOpaqueRoster, UnprovedOpaqueSource, UnprovedOpaqueGeometry };
pub const Offer = struct { path: []const u8, kind: Kind };
pub const Frame = struct {
    origin: media.Digest,
    document: media.Digest,
    css_and_document: media.Digest,
    revision: u64,
    media_attempt: u64,
    viewport: media.Viewport,
    scroll_y: u32 = 0,
};
/// A copied per-source selection stage; no HTML attribute or parser
/// scratch slices are retained until the layout callback consumes it.
pub const PreparedToken = struct { slot: usize, digest: media.Digest };
const Prepared = struct {
    request: media.Digest,
    owner: u32,
    selected_width: u32,
    source_size_64: u32,
    hint: ?picture.Dimensions,
};

const Entry = struct {
    root_path: [max_route]u8 = undefined,
    len: u16,
    kind: Kind,

    fn path(self: *const Entry) []const u8 {
        return self.root_path[0..self.len];
    }
};

/// This carries only native layout ownership. Successful network issue,
/// common readiness and raster provenance are separate host facts.
pub const Claim = struct {
    source_id: u32,
    key: media.Digest,
    bound: root.Rect64,
    kind: Kind,
    mapped_ratio: ?picture.Dimensions = null,
};
// The only code that may construct Issue values from actual wire state
// is the trusted same-origin host using the complete-set native poll.
pub const Issue = struct {
    slot: usize,
    native_key: media.Digest,
    sent_wire_digest: media.Digest,
};
pub const Witness = struct {
    owner: *const Roster,
    digest: media.Digest,
    observed_start_ns: i96,
    observed_end_ns: i96,
};

pub const Ordered = struct {
    slot: usize,
    summary: Claim,
};
pub const Roster = struct {
    frame: Frame,
    entries: [max_opaque]Entry,
    proofs: [max_opaque]?Claim,
    prepared: [max_opaque]?Prepared,
    count: usize,

    /// The adapter must construct the Frame and material path list from
    /// the committed ordinary capture, never from an author URL response.
    /// This fresh explicit group is the only new allocation.
    pub noinline fn acquire(allocator: std.mem.Allocator, frame: Frame, material_paths: []const []const u8, offers: []const Offer) (Error || std.mem.Allocator.Error)!*Roster {
        if (!present(frame.origin) or !present(frame.document) or !present(frame.css_and_document) or
            frame.revision == 0 or frame.media_attempt == 0 or frame.scroll_y != 0 or
            frame.viewport.width == 0 or frame.viewport.width > 4096 or frame.viewport.height == 0 or frame.viewport.height > 4096 or
            material_paths.len > max_material or offers.len < 2 or offers.len > max_opaque)
            return error.UnprovedOpaqueRoster;
        var saw_literal = false;
        for (offers, 0..) |offer, i| {
            if (offer.path.len > max_route or !cascade.StaticBackground.rootResourcePath(offer.path))
                return error.UnprovedOpaqueRoster;
            if (offer.kind == .literal_png) {
                if (saw_literal or !std.mem.endsWith(u8, offer.path, ".png")) return error.UnprovedOpaqueRoster;
                saw_literal = true;
            }
            for (material_paths) |previous| if (std.mem.eql(u8, offer.path, previous)) return error.UnprovedOpaqueRoster;
            for (offers[0..i]) |previous| if (std.mem.eql(u8, offer.path, previous.path)) return error.UnprovedOpaqueRoster;
        }
        const self = try allocator.create(Roster);
        self.frame = frame;
        self.count = offers.len;
        for (offers, 0..) |offer, i| {
            const entry = &self.entries[i];
            entry.kind = offer.kind;
            entry.len = @intCast(offer.path.len);
            @memcpy(entry.root_path[0..entry.len], offer.path);
            self.proofs[i] = null;
            self.prepared[i] = null;
        }
        return self;
    }

    pub fn close(self: *Roster, allocator: std.mem.Allocator) void {
        allocator.destroy(self);
    }

    pub fn rootPath(self: *const Roster, slot: usize) Error![]const u8 {
        if (slot >= self.count) return error.UnprovedOpaqueRoster;
        return self.entries[slot].path();
    }

    pub fn contains(self: *const Roster, path: []const u8, kind: Kind) bool {
        _ = self.find(path, kind) catch return false;
        return true;
    }

    pub fn literalRoot(self: *const Roster) ?[]const u8 {
        for (self.entries[0..self.count]) |*entry|
            if (entry.kind == .literal_png) return entry.path();
        return null;
    }

    /// Not a body/provider lookup. Capture uses this to keep positive and
    /// opaque authority disjoint even when its verified manifest is supplied
    /// after the standalone owner's heap initialization.
    pub fn hasMaterialAlias(self: *const Roster, path: []const u8) bool {
        for (self.entries[0..self.count]) |*entry|
            if (std.mem.eql(u8, entry.path(), path)) return true;
        return false;
    }

    fn find(self: *const Roster, path: []const u8, kind: Kind) Error!usize {
        for (self.entries[0..self.count], 0..) |*entry, i| {
            if (entry.kind == kind and std.mem.eql(u8, entry.path(), path)) return i;
        }
        return error.UnprovedOpaqueSource;
    }

    fn setClaim(self: *Roster, i: usize, claim: Claim) Error!void {
        if (i >= self.count or self.proofs[i] != null or self.entries[i].kind != claim.kind or
            !present(claim.key) or claim.source_id == 0)
            return error.UnprovedOpaqueSource;
        for (self.proofs[0..self.count]) |previous| if (previous) |seen| {
            if (seen.source_id == claim.source_id or std.mem.eql(u8, &seen.key, &claim.key))
                return error.UnprovedOpaqueSource;
        };
        self.proofs[i] = claim;
    }

    fn checkOrigin(self: *const Roster, origin: []const u8) Error!void {
        var sum: media.Digest = undefined;
        std.crypto.hash.sha2.Sha256.hash(origin, &sum, .{});
        if (!std.mem.eql(u8, &sum, &self.frame.origin))
            return error.UnprovedOpaqueSource;
    }

    fn prepareSelection(self: *Roster, source: u32, kind: Kind, result: sizes.Result, hint: ?picture.Dimensions) !PreparedToken {
        const slot = try self.find(result.route, kind);
        if (self.prepared[slot] != null or self.proofs[slot] != null)
            return error.UnprovedOpaqueSource;
        for (self.prepared[0..self.count]) |entry| if (entry) |other| {
            if (other.owner == source) return error.UnprovedOpaqueSource;
        };
        for (self.proofs[0..self.count]) |entry| if (entry) |other| {
            if (other.source_id == source) return error.UnprovedOpaqueSource;
        };
        const exact = try self.scopedRequest(source, result);
        self.prepared[slot] = .{ .owner = source, .request = exact.digest, .selected_width = result.width, .source_size_64 = result.source_size_64, .hint = hint };
        return .{ .slot = slot, .digest = exact.digest };
    }

    pub fn stageResponsiveImg(self: *Roster, origin: []const u8, source: u32, img_srcset: []const u8, img_sizes: []const u8) !PreparedToken {
        try self.checkOrigin(origin);
        const decision = try sizes.select(img_srcset, img_sizes, origin, self.frame.viewport.width);
        return self.prepareSelection(source, .responsive_img, decision, null);
    }

    /// The direct IMG producer already computes this exact typed selection
    /// from the real HTML attributes and CSS viewport, before native layout.
    pub fn stageNativeResponsiveImg(self: *Roster, origin: []const u8, source: u32, decision: sizes.Result) !PreparedToken {
        try self.checkOrigin(origin);
        return self.prepareSelection(source, .responsive_img, decision, null);
    }

    pub fn stagePicture(self: *Roster, origin: []const u8, source: u32, authored: []const picture.Source, fallback: picture.Source) !PreparedToken {
        try self.checkOrigin(origin);
        const decision = try picture.select(authored, fallback, origin, self.frame.viewport.width);
        if (decision.source) |index| {
            if (authored[index].dimensions == null) return error.UnprovedOpaqueSource;
        }
        return self.prepareSelection(source, .ordered_picture, decision.candidate, decision.hint);
    }

    /// Commit a staged only-initial selection from the actual native
    /// geometry callback. Wrong ratio leaves the source unpublished and
    /// doesn't allow a later resource to borrow this entry.
    pub fn bindPrepared(self: *Roster, token: PreparedToken, owner: media.ReserveOwner) !void {
        if (token.slot >= self.count or self.proofs[token.slot] != null)
            return error.UnprovedOpaqueSource;
        const pending = self.prepared[token.slot] orelse return error.UnprovedOpaqueSource;
        const slot = &self.entries[token.slot];
        if (!std.mem.eql(u8, &token.digest, &pending.request) or owner.box.id != pending.owner or
            slot.kind == .literal_png) return error.UnprovedOpaqueSource;
        if (pending.hint) |source_hint| try requireRasterHint(owner, source_hint);
        const exact = try self.scopedRequest(pending.owner, .{ .route = slot.path(), .width = pending.selected_width, .source_size_64 = pending.source_size_64 });
        if (!std.mem.eql(u8, &exact.digest, &pending.request)) return error.UnprovedOpaqueSource;
        const native = try media.Transaction.proveReserve(exact, owner);
        try self.setClaim(token.slot, .{ .source_id = owner.box.id, .key = exact.digest, .bound = native.bound, .kind = slot.kind, .mapped_ratio = pending.hint });
    }

    pub fn bindStagedSelection(self: *Roster, kind: Kind, actual: sizes.Result, owner: media.ReserveOwner) !void {
        const slot = try self.find(actual.route, kind);
        const registration = self.prepared[slot] orelse return error.UnprovedOpaqueSource;
        if (registration.selected_width != actual.width or registration.source_size_64 != actual.source_size_64)
            return error.UnprovedOpaqueSource;
        try self.bindPrepared(.{ .slot = slot, .digest = owner.request_digest }, owner);
    }

    fn scopedRequest(self: *const Roster, source: u32, decision: sizes.Result) !media.Request {
        const f = self.frame;
        return media.Request.fromSelection(f.origin, f.document, f.css_and_document, source, f.revision, f.media_attempt, f.viewport, decision);
    }

    fn requireRasterHint(owner: media.ReserveOwner, expected: picture.Dimensions) Error!void {
        const field = switch (owner.reserve) {
            .fallback_ratio => |value| value,
            .independent => return error.UnprovedOpaqueGeometry,
        };
        if (field.width_attr != expected.width or field.height_attr != expected.height)
            return error.UnprovedOpaqueGeometry;
    }

    pub fn bindResponsive(self: *Roster, origin: []const u8, img_srcset: []const u8, img_sizes: []const u8, owner: media.ReserveOwner) !void {
        try self.checkOrigin(origin);
        const selection = try sizes.select(img_srcset, img_sizes, origin, self.frame.viewport.width);
        try self.bindSelection(.responsive_img, selection, null, owner);
    }

    /// Recompute the first matching SOURCE by the real authored attributes
    /// and this same viewport. Never project the fallback IMG ratio for a
    /// distinct selected source or trust a supposed natural aspect ratio.
    pub fn bindOrderedPicture(self: *Roster, origin: []const u8, authored: []const picture.Source, fallback: picture.Source, owner: media.ReserveOwner) !void {
        try self.checkOrigin(origin);
        const selected = try picture.select(authored, fallback, origin, self.frame.viewport.width);
        if (selected.source) |index| {
            if (authored[index].dimensions == null) return error.UnprovedOpaqueSource;
        }
        const expected = selected.hint;
        try requireRasterHint(owner, expected);
        try self.bindSelection(.ordered_picture, selected.candidate, expected, owner);
    }

    fn bindSelection(self: *Roster, kind: Kind, selection: sizes.Result, hint: ?picture.Dimensions, owner: media.ReserveOwner) !void {
        const slot = try self.find(selection.route, kind);
        if (self.prepared[slot] != null) return error.UnprovedOpaqueSource;
        const derived = try self.scopedRequest(owner.box.id, selection);
        const native = try media.Transaction.proveReserve(derived, owner);
        try self.setClaim(slot, .{ .source_id = owner.box.id, .key = derived.digest, .bound = native.bound, .kind = kind, .mapped_ratio = hint });
    }

    /// Use the actually staged Figure fragment, not an offscreen record
    /// fabricated from the pathname or a reference/browser rectangle.
    pub fn bindLiteralFigure(self: *Roster, placed: figure.Placed, native_effect_proven: bool) !void {
        if (!native_effect_proven or placed.child.visible != null or placed.child.actionable or
            placed.child.continuations != null or placed.child.line_count != 0 or placed.child.visible_text_overflow)
            return error.UnprovedOpaqueGeometry;
        const at = try self.find(placed.literal_route, .literal_png);
        const f = self.frame;
        const h = placed.child.horizontal orelse return error.UnprovedOpaqueGeometry;
        const y = placed.child.precise orelse return error.UnprovedOpaqueGeometry;
        if (placed.width_attr == 0 or placed.height_attr == 0 or h.width_px64 == 0 or y.height_64 == 0 or
            @as(u64, h.x_px64) + h.width_px64 > std.math.maxInt(u32) - 64 or
            @as(u64, y.y_64) + y.height_64 > std.math.maxInt(u32) - 64 or
            !std.meta.eql(h.project(y), placed.child.rect))
            return error.UnprovedOpaqueGeometry;
        const projected = placed.child.rect;
        const min_x = @min(@as(u64, h.x_px64), @as(u64, projected.x) * 64);
        const min_y = @min(@as(u64, y.y_64), @as(u64, projected.y) * 64);
        const max_x = @max(@as(u64, h.x_px64) + h.width_px64, (@as(u64, projected.x) + projected.width) * 64);
        const max_y = @max(@as(u64, y.y_64) + y.height_64, (@as(u64, projected.y) + projected.height) * 64);
        const ink: root.Rect64 = .{
            .left = std.math.cast(i32, min_x) orelse return error.UnprovedOpaqueGeometry,
            .top = std.math.cast(i32, min_y) orelse return error.UnprovedOpaqueGeometry,
            .right = std.math.cast(i32, max_x) orelse return error.UnprovedOpaqueGeometry,
            .bottom = std.math.cast(i32, max_y) orelse return error.UnprovedOpaqueGeometry,
        };
        const aperture: root.Rect64 = .{ .left = 0, .top = 0, .right = @intCast(f.viewport.width * 64), .bottom = @intCast(f.viewport.height * 64) };
        if (!root.outsideGuardedAperture(aperture, ink)) return error.UnprovedOpaqueGeometry;
        const keyed = try literal.Key.bind(.{ .origin = f.origin, .document = f.document, .css_and_document = f.css_and_document, .document_revision = f.revision, .media_attempt = f.media_attempt, .viewport = f.viewport, .exact_lease_path = self.entries[at].path() }, placed);
        try self.setClaim(at, .{ .source_id = placed.child.id, .key = keyed.digest, .bound = ink, .kind = .literal_png, .mapped_ratio = .{ .width = placed.width_attr, .height = placed.height_attr } });
    }

    /// Build the exact native source order before any scoped GET. This
    /// cannot by itself authorize a sample or provisional frame.
    pub fn ordered(self: *const Roster, out: *[max_opaque]Ordered) Error![]const Ordered {
        for (out[0..self.count], 0..) |*entry, i| {
            const proof = self.proofs[i] orelse return error.UnprovedOpaqueSource;
            entry.* = .{ .slot = i, .summary = proof };
        }
        std.mem.sort(Ordered, out[0..self.count], {}, less);
        return out[0..self.count];
    }

    pub fn sealSharedSample(self: *const Roster, issued: []const Issue, start: i96, end: i96) Error!Witness {
        if (issued.len != self.count or start <= 0 or end < start)
            return error.UnprovedOpaqueSource;
        var storage: [max_opaque]Ordered = undefined;
        const ordered_owners = try self.ordered(&storage);
        var hash = std.crypto.hash.sha2.Sha256.init(.{});
        hash.update("native-opaque-roster-witness/v1\x00");
        hash.update(&self.frame.origin);
        hash.update(&self.frame.document);
        hash.update(&self.frame.css_and_document);
        var clocks: [32]u8 = undefined;
        std.mem.writeInt(i128, clocks[0..16], start, .little);
        std.mem.writeInt(i128, clocks[16..32], end, .little);
        hash.update(&clocks);
        for (ordered_owners, issued) |entry, wire| {
            const owner = entry.summary;
            if (entry.slot != wire.slot or !std.mem.eql(u8, &owner.key, &wire.native_key) or !present(wire.sent_wire_digest))
                return error.UnprovedOpaqueSource;
            hash.update(&wire.native_key);
            hash.update(&wire.sent_wire_digest);
            var metadata: [24]u8 = undefined;
            std.mem.writeInt(u32, metadata[0..4], owner.source_id, .little);
            std.mem.writeInt(u32, metadata[4..8], @backingInt(owner.kind), .little);
            std.mem.writeInt(i32, metadata[8..12], owner.bound.left, .little);
            std.mem.writeInt(i32, metadata[12..16], owner.bound.top, .little);
            std.mem.writeInt(i32, metadata[16..20], owner.bound.right, .little);
            std.mem.writeInt(i32, metadata[20..24], owner.bound.bottom, .little);
            hash.update(&metadata);
        }
        return .{ .owner = self, .digest = hash.finalResult(), .observed_start_ns = start, .observed_end_ns = end };
    }

    pub fn permitsPrivatePaint(self: *const Roster, witness: Witness) bool {
        return witness.owner == self and present(witness.digest) and witness.observed_start_ns > 0 and
            witness.observed_end_ns >= witness.observed_start_ns;
    }

    fn less(_: void, a: Ordered, b: Ordered) bool {
        return a.summary.source_id < b.summary.source_id;
    }
};

fn present(digest: media.Digest) bool {
    return !std.mem.allEqual(u8, &digest, 0);
}

test "active SOURCE chooses its exact landscape reserve, not the portrait fallback or fabricated fit" {
    const origin = "https://shaped-fixture.invalid";
    var digest: media.Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(origin, &digest, .{});
    const frame: Frame = .{
        .origin = digest,
        .document = @splat(7),
        .css_and_document = @splat(11),
        .revision = 1,
        .media_attempt = 1,
        .viewport = .{ .width = 1280, .height = 1000 },
    };
    const active: picture.Source = .{
        .media = "(max-width: 1311px)",
        .srcset = "/art400.jpg 400w, /art600.jpg 600w, /art800.jpg 800w",
        .sizes = "(min-width: 768px) calc((100vw - 32px) / 2), calc(100vw - 32px)",
        .dimensions = .{ .width = 1400, .height = 700 },
    };
    const fallback: picture.Source = .{
        .srcset = "/vertical.jpg 800w",
        .sizes = "800px",
        .dimensions = .{ .width = 1400, .height = 1120 },
    };
    const roster = try Roster.acquire(std.testing.allocator, frame, &.{"/known.svg"}, &.{ .{ .path = "/art800.jpg", .kind = .ordered_picture }, .{ .path = "/literal.png", .kind = .literal_png } });
    defer roster.close(std.testing.allocator);
    var roster_order: [max_opaque]Ordered = undefined;
    try std.testing.expectError(error.UnprovedOpaqueSource, roster.ordered(&roster_order));
    const selection = try picture.select(&.{active}, fallback, origin, frame.viewport.width);
    const keyed = try media.Request.fromSelection(frame.origin, frame.document, frame.css_and_document, 456, frame.revision, frame.media_attempt, frame.viewport, selection.candidate);
    const h: layout.HorizontalGeometry = .{ .x_px64 = 24 * 64, .width_px64 = 610 * 64, .content_px64 = 610 * 64 };
    const v: layout.VerticalGeometry = .{ .y_64 = 4061 * 64 + 62, .height_64 = 305 * 64 };
    var actual: media.ReserveOwner = .{
        .request_digest = keyed.digest,
        .scroll_y = 0,
        .source_owned_untransformed_unfragmented_replaced_content = true,
        .box = .{ .id = 456, .rect = h.project(v), .horizontal = h, .precise = v, .visible = null, .first_line = 0, .line_count = 0, .actionable = false },
        .reserve = .{ .fallback_ratio = .{ .width_attr = 1400, .height_attr = 1120 } },
    };
    try std.testing.expectError(error.UnprovedOpaqueGeometry, roster.bindOrderedPicture(origin, &.{active}, fallback, actual));
    const token = try roster.stagePicture(origin, 456, &.{active}, fallback);
    try std.testing.expectError(error.UnprovedOpaqueGeometry, roster.bindPrepared(token, actual));
    actual.reserve = .{ .fallback_ratio = .{ .width_attr = 1400, .height_attr = 700 } };
    var absent = active;
    absent.dimensions = null;
    try std.testing.expectError(error.UnprovedOpaqueSource, roster.bindOrderedPicture(origin, &.{absent}, fallback, actual));
    var wrong_token = token;
    wrong_token.digest[0] ^= 1;
    try std.testing.expectError(error.UnprovedOpaqueSource, roster.bindPrepared(wrong_token, actual));
    try roster.bindPrepared(token, actual);
    try std.testing.expectError(error.UnprovedOpaqueSource, roster.bindPrepared(token, actual));

    const params = try figure.Prepared.initialize(.{ .figure = 436, .image = 437, .direct_parent = 435, .literal_route = "/literal.png", .width = 40, .height = 30 }, .{ .above_64 = 15 * 64, .below_64 = 5 * 64 });
    const fh: layout.HorizontalGeometry = .{ .x_px64 = 0, .width_px64 = 20 * 64, .content_px64 = 20 * 64 };
    const fv: layout.VerticalGeometry = .{ .y_64 = 1100 * 64, .height_64 = 20 * 64 };
    const placed = try params.bind(.{ .width = 1280, .height = 1000 }, .{ .id = 436, .rect = fh.project(fv), .visible = null, .first_line = 0, .line_count = 0, .actionable = false, .horizontal = fh, .precise = fv }, 435, 437, "/literal.png");
    try std.testing.expectError(error.UnprovedOpaqueGeometry, roster.bindLiteralFigure(placed, false));
    try roster.bindLiteralFigure(placed, true);
    const ordered_roster = try roster.ordered(&roster_order);
    try std.testing.expectEqual(@as(usize, 2), ordered_roster.len);
    try std.testing.expectEqual(@as(u32, 437), ordered_roster[0].summary.source_id);
    try std.testing.expectEqual(@as(u32, 456), ordered_roster[1].summary.source_id);
}

test "opaque paths are independently bounded and copied, with no material alias" {
    const f: Frame = .{ .origin = @splat(1), .document = @splat(2), .css_and_document = @splat(3), .revision = 1, .media_attempt = 1, .viewport = .{ .width = 1280, .height = 800 } };
    var path: [8]u8 = "/alt.jpg".*;
    const offers = [_]Offer{ .{ .path = &path, .kind = .ordered_picture }, .{ .path = "/figure.png", .kind = .literal_png } };
    var unauth: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    try std.testing.expectError(error.UnprovedOpaqueRoster, Roster.acquire(unauth.allocator(), f, &.{"/alt.jpg"}, &offers));
    const material_overflow: [max_material + 1][]const u8 = @splat("/other.svg");
    try std.testing.expectError(error.UnprovedOpaqueRoster, Roster.acquire(unauth.allocator(), f, &material_overflow, &offers));
    const opaque_overflow: [max_opaque + 1]Offer = @splat(.{ .path = "/one.jpg", .kind = .responsive_img });
    try std.testing.expectError(error.UnprovedOpaqueRoster, Roster.acquire(unauth.allocator(), f, &.{}, &opaque_overflow));
    try std.testing.expect(!unauth.has_induced_failure);
    const slate = try Roster.acquire(std.testing.allocator, f, &.{"/different.svg"}, &offers);
    defer slate.close(std.testing.allocator);
    path[2] = 'b';
    try std.testing.expectEqualStrings("/alt.jpg", try slate.rootPath(0));
}

test "24 authenticated paths and 10 opaque slots use separate budgets without a body provider" {
    const f: Frame = .{ .origin = @splat(1), .document = @splat(2), .css_and_document = @splat(3), .revision = 1, .media_attempt = 1, .viewport = .{ .width = 1280, .height = 1000 } };
    var path_storage: [24][32]u8 = undefined;
    var known: [24][]const u8 = undefined;
    for (&path_storage, &known, 0..) |*body, *slot, i|
        slot.* = try std.fmt.bufPrint(body, "/known/{d}.svg", .{i});
    const deferred_offers = [_]Offer{
        .{ .kind = .responsive_img, .path = "/img.jpg" },
        .{ .kind = .ordered_picture, .path = "/chosen0.jpg" },
        .{ .kind = .ordered_picture, .path = "/chosen1.png" },
        .{ .kind = .literal_png, .path = "/plain.png" },
        .{ .kind = .ordered_picture, .path = "/chosen2.jpg" },
        .{ .kind = .ordered_picture, .path = "/chosen3.jpg" },
        .{ .kind = .ordered_picture, .path = "/chosen4.png" },
        .{ .kind = .ordered_picture, .path = "/chosen5.jpg" },
        .{ .kind = .ordered_picture, .path = "/chosen6.png" },
        .{ .kind = .ordered_picture, .path = "/chosen7.jpg" },
    };
    const r = try Roster.acquire(std.testing.allocator, f, &known, &deferred_offers);
    defer r.close(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 10), r.count);
    try std.testing.expectEqualStrings("/plain.png", try r.rootPath(3));
    var untouched: [max_opaque]Ordered = undefined;
    try std.testing.expectError(error.UnprovedOpaqueSource, r.ordered(&untouched));
}

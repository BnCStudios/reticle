//! Explicit loopback route and body pins for the owned classic-script fixture.
//! The page cannot add pins or select a non-loopback origin.
const std = @import("std");
const inline_doc = @import("owned_inline.zig");
const journey = @import("journey_http.zig");
const ParentEdge = @import("owned_parent_edge.zig").Edge;
const transport = @import("transport");
const paint = @import("painter");
const layout = @import("layout");

const Digest = [32]u8;
const Entry = struct {
    inline_script: bool,
    document: []const u8,
    document_sha: Digest,
    css: []const u8,
    css_sha: Digest,
};

pub const Routes = struct {
    entries: [3]Entry = undefined,
    count: usize = 0,
    parent: ?ParentEdge = null,
    classic: ?inline_doc.Classic = null,
    click_events: bool = false,

    pub fn classicScript(self: *Routes, fields: []const []const u8) !void {
        if (self.classic != null or fields.len != 3) return error.InvalidOwnedScriptRoute;
        const pin: inline_doc.Classic = .{
            .path = fields[0],
            .digest = try parseDigest(fields[1]),
            .size = std.fmt.parseInt(usize, fields[2], 10) catch return error.InvalidOwnedScriptRoute,
        };
        try pin.validate();
        self.classic = pin;
    }

    pub fn parentEdge(self: *Routes, fields: []const []const u8) !void {
        if (self.parent != null) return error.InvalidOwnedParentEdge;
        self.parent = try ParentEdge.init(fields);
    }

    pub fn add(self: *Routes, inline_script: bool, args: []const []const u8) !void {
        if (args.len != 4 or self.count == self.entries.len or (self.count == 0) != inline_script) return error.InvalidOwnedJourneyRoster;
        _ = try journey.Path.absolute(args[0]);
        _ = try journey.Path.absolute(args[2]);
        if (equal(args[0], args[2]) or self.lookup(args[0]) != null) return error.InvalidOwnedJourneyRoster;
        self.entries[self.count] = .{
            .inline_script = inline_script,
            .document = args[0],
            .document_sha = try parseDigest(args[1]),
            .css = args[2],
            .css_sha = try parseDigest(args[3]),
        };
        self.count += 1;
    }

    pub fn validateStart(self: Routes, path: []const u8) !void {
        if (self.count < 2 or !equal(self.entries[0].document, path)) return error.InvalidOwnedJourneyRoster;
        if (self.parent) |edge| {
            const source = self.lookup(edge.source) orelse return error.InvalidOwnedParentEdge;
            if (source.inline_script or self.lookup(edge.target) == null) return error.InvalidOwnedParentEdge;
        }
        for (self.entries[0..self.count]) |entry| {
            if (self.lookup(entry.css) != null) return error.InvalidOwnedJourneyRoster;
            if (self.classic) |pin| {
                if (equal(entry.document, pin.path) or equal(entry.css, pin.path)) return error.InvalidOwnedScriptRoute;
            }
        }
    }

    fn lookup(self: Routes, path: []const u8) ?Entry {
        for (self.entries[0..self.count]) |entry| if (equal(entry.document, path)) return entry;
        return null;
    }
};

const ScriptLoader = struct {
    io: std.Io,
    fn load(ctx: *anyopaque, port: u16, path: []const u8, storage: []u8) ![]const u8 {
        const self: *ScriptLoader = @ptrCast(@alignCast(ctx));
        return transport.fetchOwnedClassicAt(self.io, port, path, storage);
    }
};

const Sheet = struct {
    document: journey.Path,
    route: []const u8,
    bytes: []const u8,
    read: bool = false,

    fn load(ptr: *anyopaque, href: []const u8, remaining: usize) ![]const u8 {
        const self: *Sheet = @ptrCast(@alignCast(ptr));
        const route = try self.document.resolve(href);
        if (self.read or self.bytes.len > remaining or !equal(route.slice(), self.route))
            return error.UnlistedOwnedStylesheet;
        self.read = true;
        return self.bytes;
    }
};

const Owner = struct {
    document: *inline_doc.Document,
    tried: bool = false,

    fn cleanup(ptr: *anyopaque) void {
        const self: *Owner = @ptrCast(@alignCast(ptr));
        const allocator = self.document.allocator;
        self.document.deinit();
        allocator.destroy(self);
    }

    fn dispatch(ptr: *anyopaque) !journey.OwnedActivation {
        const self: *Owner = @ptrCast(@alignCast(ptr));
        // On failure a displayed revision remains intact, but a consumed
        // realm cannot be dispatched again using stale published geometry.
        if (self.tried) return error.InvalidInlineState;
        self.tried = true;
        const old = try self.document.revision();
        // Copy projected strings before script mutates their storage.
        const text = try self.document.copyText(old.text);
        const href = try self.document.copyText(old.href);
        const new = try self.document.click(old.generation, old.anchor_tag);
        if (new.canceled) {
            // A retained frame may only represent an unchanged visible DOM.
            // A canceled turn that needs repaint is not published by this profile.
            if (!equal(text.slice(), new.text) or !equal(href.slice(), new.href)) return error.UnpublishedCanceledMutation;
            self.tried = false;
            return .canceled;
        }
        return .{ .navigate = new.href };
    }
};

pub fn prepare(a: std.mem.Allocator, io: std.Io, port: u16, path: []const u8, routes: Routes, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts) !journey.Prepared {
    const entry = routes.lookup(path) orelse return error.UnlistedOwnedJourneyRoute;
    const storage = try a.alloc(u8, paint.document_byte_limit);
    defer a.free(storage);
    const response = try transport.fetchDocumentWithMetadataAt(io, port, path, storage);
    if (response.refresh_present or (response.charset_present and !std.ascii.eqlIgnoreCase(response.charset().?, "utf-8")) or
        !equal(&digest(response.body), &entry.document_sha)) return error.InvalidOwnedJourneyDocument;
    const css_storage = try a.alloc(u8, paint.certified_stylesheet_byte_limit);
    defer a.free(css_storage);
    const css = try transport.fetchStylesheetAt(io, port, path, entry.css, css_storage);
    if (css.len == 0 or !equal(&digest(css), &entry.css_sha)) return error.InvalidOwnedJourneyStylesheet;
    var sheet: Sheet = .{ .document = try journey.Path.absolute(path), .route = entry.css, .bytes = css };
    var effective = prefs;
    const parent = if (routes.parent) |edge| (if (equal(path, edge.source)) edge else null) else null;
    if (parent) |edge| {
        if (entry.inline_script) return error.InvalidOwnedParentEdge;
        effective.owned_parent_href = .{ .document_sha256 = entry.document_sha, .raw = edge.href };
    }
    var owner: ?*Owner = null;
    errdefer if (owner) |value| Owner.cleanup(value);

    if (entry.inline_script) {
        const value = try a.create(Owner);
        var loader = ScriptLoader{ .io = io };
        const page = inline_doc.Document.create(a, .{
            .port = port,
            .path = path,
            .document = entry.document_sha,
            .stylesheet_path = entry.css,
            .stylesheet = entry.css_sha,
            .click_events = routes.click_events,
            .external = if (routes.classic) |pin| .{ .pin = pin, .ctx = &loader, .load = ScriptLoader.load } else null,
        }, .{ .port = port, .path = path, .document = response.body, .stylesheet_path = entry.css, .stylesheet = css }) catch |err| {
            a.destroy(value);
            return err;
        };
        value.* = .{ .document = page };
        owner = value;
        const revision = try page.revision();
        effective.owned_link_revision = .{
            .document_sha256 = revision.document,
            .tag_start = revision.anchor_tag.start,
            .tag_end = revision.anchor_tag.end,
            .id = revision.id,
            .label = revision.text,
            .href = revision.href,
        };
    }

    var out: std.Io.Writer.Allocating = .init(a);
    defer out.deinit();
    var receipt: paint.Certification = .{};
    try paint.snapshotWithTrustedFonts(a, response.body, options, effective, .{ .ctx = &sheet, .load = Sheet.load }, &receipt, fonts, &out.writer);
    if (!sheet.read) return error.UnlistedOwnedStylesheet;
    return prepareFrame(a, &out, if (owner) |value| .{ .ctx = value, .destroy = Owner.cleanup, .dispatch = Owner.dispatch } else null, parent);
}

pub fn prepareFrame(a: std.mem.Allocator, snapshot: *std.Io.Writer.Allocating, owner: ?journey.Owner, parent: ?ParentEdge) !journey.Prepared {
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
    if ((owner != null or parent != null) and (links.count != 1 or parsed.value.actions.len != 1))
        return error.UnsupportedOwnedLinkProjection;
    return .{ .frame_json = try snapshot.toOwnedSlice(), .links = links, .owner = owner };
}

fn equal(left: []const u8, right: []const u8) bool {
    return std.mem.eql(u8, left, right);
}

fn digest(input: []const u8) Digest {
    var out: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(input, &out, .{});
    return out;
}

fn parseDigest(raw: []const u8) !Digest {
    if (raw.len != 64) return error.InvalidOwnedJourneyDigest;
    var out: Digest = undefined;
    _ = std.fmt.hexToBytes(&out, raw) catch return error.InvalidOwnedJourneyDigest;
    return out;
}

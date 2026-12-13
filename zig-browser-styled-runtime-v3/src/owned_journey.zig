//! Explicit loopback route and body pins for the owned classic-script fixture.
//! The page cannot add pins or select a non-loopback origin.
const std = @import("std");
const inline_doc = @import("owned_inline.zig");
const journey = @import("journey_http.zig");
const ParentEdge = @import("owned_parent_edge.zig").Edge;
const transport = @import("transport");
const paint = @import("painter");
const conditional_journey = @import("conditional_journey.zig");
const owned_frame = @import("owned_frame.zig");
const layout = @import("layout");

const Digest = [32]u8;

pub const DocumentScript = union(enum) {
    passive,
    inline_classic,
    owned_external: inline_doc.Classic,
};

const Entry = struct {
    script: DocumentScript,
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
    scroll_profile: bool = false,
    history_restoration: journey.HistoryRestoration = .manual,
    keyboard_profile: ?journey.keyboard.Profile = null,
    passive_default_serif: ?*const paint.PassiveDefaultSerif = null,

    pub fn classicScript(self: *Routes, fields: []const []const u8) !void {
        if (self.classic != null or fields.len != 3) return error.InvalidOwnedScriptRoute;
        self.classic = try parseClassic(fields);
    }

    pub fn parentEdge(self: *Routes, fields: []const []const u8) !void {
        if (self.parent != null) return error.InvalidOwnedParentEdge;
        self.parent = try ParentEdge.init(fields);
    }

    pub fn addExternal(self: *Routes, args: []const []const u8) !void {
        if (args.len != 7) return error.InvalidOwnedScriptRoute;
        try self.add(.{ .owned_external = try parseClassic(args[4..7]) }, args[0..4]);
    }

    pub fn add(self: *Routes, script: DocumentScript, args: []const []const u8) !void {
        if (args.len != 4 or self.count == self.entries.len or (script == .inline_classic and self.count != 0)) return error.InvalidOwnedJourneyRoster;
        _ = try journey.Path.absolute(args[0]);
        _ = try journey.Path.absolute(args[2]);
        if (equal(args[0], args[2]) or self.lookup(args[0]) != null) return error.InvalidOwnedJourneyRoster;
        self.entries[self.count] = .{
            .script = script,
            .document = args[0],
            .document_sha = try parseDigest(args[1]),
            .css = args[2],
            .css_sha = try parseDigest(args[3]),
        };
        self.count += 1;
    }

    pub fn validateStart(self: Routes, path: []const u8) !void {
        if (self.keyboard_profile != null and !self.scroll_profile) return error.UnsupportedOwnedKeyboardScope;
        if (self.history_restoration == .auto_scroll and !self.scroll_profile)
            return error.UnsupportedOwnedScrollRestoration;
        if (self.count < 2 or !equal(self.entries[0].document, path)) return error.InvalidOwnedJourneyRoster;
        const entries = self.entries[0..self.count];
        var has_external = false;
        for (entries) |entry| {
            if (entry.script == .owned_external) has_external = true;
            if (self.scroll_profile and entry.script != .passive) return error.UnsupportedOwnedScrollScope;
        }
        if (self.classic != null and (has_external or self.entries[0].script != .inline_classic))
            return error.InvalidOwnedScriptRoute;
        if (self.scroll_profile) {
            if (self.parent != null or self.classic != null or self.click_events)
                return error.UnsupportedOwnedScrollScope;
        } else if (self.entries[0].script == .passive and !has_external) return error.InvalidOwnedJourneyRoster;
        if (self.parent) |edge| {
            const source = self.lookup(edge.source) orelse return error.InvalidOwnedParentEdge;
            if (source.script != .passive or self.lookup(edge.target) == null) return error.InvalidOwnedParentEdge;
        }
        for (entries, 0..) |entry, index| {
            if (self.lookup(entry.css) != null) return error.InvalidOwnedJourneyRoster;
            if (self.scriptFor(entry)) |pin| {
                for (entries) |other| {
                    if (equal(other.document, pin.path) or equal(other.css, pin.path))
                        return error.InvalidOwnedScriptRoute;
                }
                for (entries[0..index]) |other| {
                    const earlier = self.scriptFor(other) orelse continue;
                    if (equal(earlier.path, pin.path) and
                        (earlier.size != pin.size or !equal(&earlier.digest, &pin.digest)))
                        return error.InvalidOwnedScriptRoute;
                }
            }
        }
    }

    /// Only the existing immutable owned root-scroll journey may combine
    /// with this explicit stylesheet revalidation profile; scripts and
    /// focus-specific owner state still have separate authority.
    /// A separate host input is possible only if an ordinary authorized
    /// passive destination exists. No automatic fetch or route enrollment.
    pub fn allowsPassiveDefaultSerif(self: *const Routes) bool {
        if (self.count < 2 or self.scroll_profile or self.keyboard_profile != null or self.parent != null) return false;
        for (self.entries[0..self.count]) |entry| if (entry.script == .passive) return true;
        return false;
    }

    pub fn allowsConditionalStyles(self: *const Routes) bool {
        if (self.count < 2 or !self.scroll_profile or self.keyboard_profile != null or
            self.parent != null or self.classic != null or self.click_events) return false;
        for (self.entries[0..self.count]) |entry| if (entry.script != .passive) return false;
        return true;
    }

    fn scriptFor(self: Routes, entry: Entry) ?inline_doc.Classic {
        return switch (entry.script) {
            .passive => null,
            .inline_classic => self.classic,
            .owned_external => |pin| pin,
        };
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

const Owner = struct {
    document: *inline_doc.Document,
    projection: owned_frame.Policy,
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
            if (equal(text.slice(), new.text) and equal(href.slice(), new.href)) {
                self.tried = false;
                return .canceled;
            }
            // Render and certify the changed DOM/projected action together
            // from the same held source and font inputs, without a fetch.
            const visual = try self.projection.renderDocument(self.document, new);
            self.tried = false;
            return .{ .repaint = visual };
        }
        return .{ .navigate = new.href };
    }
};

pub fn prepare(a: std.mem.Allocator, io: std.Io, port: u16, path: []const u8, routes: Routes, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts, conditional: ?*conditional_journey.Store) !journey.Prepared {
    if (conditional != null and !routes.allowsConditionalStyles()) return error.InvalidRevalidatedJourneyScope;
    const entry = routes.lookup(path) orelse return error.UnlistedOwnedJourneyRoute;
    const storage = try a.alloc(u8, paint.document_byte_limit);
    defer a.free(storage);
    const response = try transport.fetchDocumentWithMetadataAt(io, port, path, storage);
    if (response.refresh_present or (response.charset_present and !std.ascii.eqlIgnoreCase(response.charset().?, "utf-8")) or
        !equal(&digest(response.body), &entry.document_sha)) return error.InvalidOwnedJourneyDocument;
    const css_storage = try a.alloc(u8, paint.certified_stylesheet_byte_limit);
    defer a.free(css_storage);
    // Even after a valid 304, the selected path and bytes must pass the
    // same independent stylesheet pin and owned DOM/viewport checks.
    // Resize and scroll continue to use the prepared copy, not the cache.
    const css = if (conditional) |cache|
        try cache.get(io, .stylesheet, entry.css, css_storage)
    else
        try transport.fetchStylesheetAt(io, port, path, entry.css, css_storage);
    if (css.len == 0 or !equal(&digest(css), &entry.css_sha)) return error.InvalidOwnedJourneyStylesheet;

    if (routes.scroll_profile)
        return @import("owned_scroll.zig").prepare(a, try journey.Path.absolute(path), response.body, entry.css, css, options, prefs, fonts, routes.keyboard_profile);
    var effective = prefs;
    const parent = if (routes.parent) |edge| (if (equal(path, edge.source)) edge else null) else null;
    if (parent) |edge| {
        if (entry.script != .passive) return error.InvalidOwnedParentEdge;
        effective.owned_parent_href = .{ .document_sha256 = entry.document_sha, .raw = edge.href };
    }
    const policy: owned_frame.Policy = .{ .options = options, .prefs = effective, .fonts = fonts, .sheet_path = entry.css };

    if (entry.script != .passive) {
        const value = try a.create(Owner);
        var loader = ScriptLoader{ .io = io };
        const page = inline_doc.Document.create(a, .{
            .port = port,
            .path = path,
            .document = entry.document_sha,
            .stylesheet_path = entry.css,
            .stylesheet = entry.css_sha,
            .click_events = routes.click_events,
            .external = if (routes.scriptFor(entry)) |pin| .{ .pin = pin, .ctx = &loader, .load = ScriptLoader.load } else null,
        }, .{ .port = port, .path = path, .document = response.body, .stylesheet_path = entry.css, .stylesheet = css }) catch |err| {
            a.destroy(value);
            return err;
        };
        value.* = .{ .document = page, .projection = policy };
        errdefer Owner.cleanup(value);
        const visual = try policy.renderDocument(page, try page.revision());
        return .{ .frame_json = visual.frame_json, .links = visual.links, .authority = .{ .script = .{ .ctx = value, .destroy = Owner.cleanup, .dispatch = Owner.dispatch } } };
    }
    if (routes.passive_default_serif) |ref| {
        if (!routes.allowsPassiveDefaultSerif() or conditional != null or parent != null)
            return error.UncertifiedPassiveDefaultFont;
        return passiveSerifFrame(a, policy, ref, try journey.Path.absolute(path), response.body, css);
    }
    const visual = try policy.render(a, try journey.Path.absolute(path), response.body, css, null, parent);
    return .{ .frame_json = visual.frame_json, .links = visual.links };
}

noinline fn passiveSerifFrame(a: std.mem.Allocator, policy: owned_frame.Policy, ref: *const paint.PassiveDefaultSerif, path: journey.Path, bytes: []const u8, css: []const u8) !journey.Prepared {
    var scoped = policy;
    const fonts = try policy.fonts.withPassiveDefaultSerif(ref);
    scoped.fonts = &fonts;
    const visual = try scoped.render(a, path, bytes, css, null, null);
    return .{ .frame_json = visual.frame_json, .links = visual.links };
}

pub fn prepareFrame(a: std.mem.Allocator, snapshot: *std.Io.Writer.Allocating, owner: ?journey.Owner, parent: ?ParentEdge) !journey.Prepared {
    const result = try owned_frame.fromSnapshot(a, snapshot, owner != null, parent);
    return .{ .frame_json = result.frame_json, .links = result.links, .authority = if (owner) |script| .{ .script = script } else .none };
}

fn equal(left: []const u8, right: []const u8) bool {
    return std.mem.eql(u8, left, right);
}

fn digest(input: []const u8) Digest {
    var out: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(input, &out, .{});
    return out;
}

fn parseClassic(fields: []const []const u8) !inline_doc.Classic {
    const pin: inline_doc.Classic = .{
        .path = fields[0],
        .digest = try parseDigest(fields[1]),
        .size = std.fmt.parseInt(usize, fields[2], 10) catch return error.InvalidOwnedScriptRoute,
    };
    try pin.validate();
    return pin;
}

fn parseDigest(raw: []const u8) !Digest {
    if (raw.len != 64) return error.InvalidOwnedJourneyDigest;
    var out: Digest = undefined;
    _ = std.fmt.hexToBytes(&out, raw) catch return error.InvalidOwnedJourneyDigest;
    return out;
}

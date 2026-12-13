//! Retains one already authenticated static document and stylesheet for
//! viewport repaint. The projection has no transport import or callback.
const std = @import("std");
const journey = @import("journey_http.zig");
const paint = @import("painter");
const layout = @import("layout");
const frame = @import("owned_frame.zig");

const State = struct {
    allocator: std.mem.Allocator,
    path: journey.Path,
    source: []u8,
    css: []u8,
    stylesheet_path: []const u8,
    options: layout.Options,
    prefs: paint.Preferences,
    fonts: *const paint.TrustedFonts,
    keyboard_scroll: bool,

    fn cleanup(ctx: *anyopaque) void {
        const self: *State = @ptrCast(@alignCast(ctx));
        const a = self.allocator;
        a.free(self.source);
        a.free(self.css);
        a.destroy(self);
    }

    fn project(ctx: *anyopaque, viewport: journey.ScrollViewport, offset: u32, expected_max: u32) !journey.VisualRevision {
        const self: *State = @ptrCast(@alignCast(ctx));
        var measured: paint.OwnedScrollCertificate = undefined;
        const visual = try self.render(viewport, offset, null, &measured);
        errdefer self.allocator.free(visual.frame_json);
        if (measured.max_y != expected_max) return error.UnstableScrollGeometry;
        return visual;
    }

    fn resize(ctx: *anyopaque, viewport: journey.ScrollViewport, previous_y: u32, vertical_flow: [32]u8, focus: ?journey.keyboard.State) !journey.ScrollProjection {
        const self: *State = @ptrCast(@alignCast(ctx));
        var next: paint.OwnedScrollCertificate = undefined;
        // Certify the new extent at zero before attempting a retained offset.
        // Nothing here mutates the held source or the committed viewport.
        const initial = try self.render(viewport, 0, focus, &next);
        if (focus != null and (previous_y != 0 or next.max_y != 0)) {
            self.allocator.free(initial.frame_json);
            return error.UnsupportedOwnedKeyboardRoster;
        }
        if (previous_y != 0 and !std.mem.eql(u8, &next.vertical_flow, &vertical_flow)) {
            self.allocator.free(initial.frame_json);
            return error.UnsupportedOwnedViewportAnchoring;
        }
        const offset = @min(previous_y, next.max_y);
        if (offset == 0) return .{ .visual = initial, .offset_y = 0, .max_y = next.max_y, .vertical_flow = next.vertical_flow };
        self.allocator.free(initial.frame_json);
        return .{ .visual = try project(ctx, viewport, offset, next.max_y), .offset_y = offset, .max_y = next.max_y, .vertical_flow = next.vertical_flow };
    }

    fn projectKey(ctx: *anyopaque, viewport: journey.ScrollViewport, state: journey.keyboard.State) !journey.VisualRevision {
        const self: *State = @ptrCast(@alignCast(ctx));
        var measured: paint.OwnedScrollCertificate = undefined;
        const visual = try self.render(viewport, 0, state, &measured);
        errdefer self.allocator.free(visual.frame_json);
        if (measured.max_y != 0) return error.UnsupportedOwnedKeyboardRoster;
        return visual;
    }

    fn projectKeyboardScroll(ctx: *anyopaque, viewport: journey.ScrollViewport, offset: u32, max_y: u32, focus: journey.keyboard.State, roster: *const journey.LinkSet) !journey.VisualRevision {
        const self: *State = @ptrCast(@alignCast(ctx));
        var measured: paint.OwnedScrollCertificate = undefined;
        const visual = try self.render(viewport, offset, focus, &measured);
        errdefer self.allocator.free(visual.frame_json);
        const current = if (measured.keyboard_roster) |*value| value else return error.UnsupportedOwnedKeyboardRoster;
        const links = try convertRoster(current);
        if (measured.max_y != max_y or !roster.sameGeometry(&links))
            return error.UnsupportedOwnedKeyboardReflow;
        return visual;
    }

    fn render(self: *const State, viewport: journey.ScrollViewport, offset: u32, focus: ?journey.keyboard.State, certificate: *paint.OwnedScrollCertificate) !journey.VisualRevision {
        var sheet: frame.Sheet = .{ .document = self.path, .route = self.stylesheet_path, .bytes = self.css };
        var options = self.options;
        options.width = viewport.width;
        options.height = viewport.height;
        options.scroll_y = offset;
        var scratch: std.Io.Writer.Allocating = .init(self.allocator);
        defer scratch.deinit();
        var receipt: paint.Certification = .{};
        var prefs = self.prefs;
        prefs.owned_keyboard_focus = if (focus) |value| .{ .node = value.owner(), .scrolling = self.keyboard_scroll } else null;
        certificate.* = try paint.ownedScrollSnapshot(self.allocator, self.source, options, prefs, .{ .ctx = &sheet, .load = frame.Sheet.load }, &receipt, self.fonts, &scratch.writer);
        if (!sheet.read) return error.UnlistedOwnedStylesheet;
        return frame.fromSnapshot(self.allocator, &scratch, false, null);
    }
};

fn convertRoster(witness: anytype) !journey.LinkSet {
    var roster: journey.LinkSet = .{};
    for (witness.entries()) |*item| {
        const rect = item.rect;
        try roster.addHit(item.id, item.href(), .{ .x = rect.x, .y = rect.y, .width = rect.width, .height = rect.height });
    }
    return roster;
}

/// HTML and CSS response bytes are copied; the stylesheet route, any
/// preference referents, and trusted fonts are borrowed from the CLI host.
/// That host and its immutable inputs must outlive the Journey Session.
pub fn prepare(a: std.mem.Allocator, path: journey.Path, html: []const u8, css_path: []const u8, css: []const u8, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts, keyboard_profile: ?journey.keyboard.Profile) !journey.Prepared {
    const state = try a.create(State);
    errdefer a.destroy(state);
    const source = try a.dupe(u8, html);
    errdefer a.free(source);
    const held_sheet = try a.dupe(u8, css);
    errdefer a.free(held_sheet);
    var scoped = prefs;
    scoped.owned_root_scroll = true;
    state.* = .{ .allocator = a, .path = path, .source = source, .css = held_sheet, .stylesheet_path = css_path, .options = options, .prefs = scoped, .fonts = fonts, .keyboard_scroll = keyboard_profile == .scrolling };
    var measured: paint.OwnedScrollCertificate = undefined;
    const viewport: journey.ScrollViewport = .{ .width = options.width, .height = options.height };
    const visual = try state.render(viewport, 0, if (keyboard_profile != null) .body else null, &measured);
    errdefer a.free(visual.frame_json);
    if (keyboard_profile == .flat and measured.max_y != 0) return error.UnsupportedOwnedKeyboardRoster;
    const document: ?journey.KeyboardDocument = if (measured.keyboard_roster) |roster|
        .{ .roster = try convertRoster(&roster), .project = State.projectKeyboardScroll }
    else if (state.keyboard_scroll)
        return error.UnsupportedOwnedKeyboardRoster
    else
        null;
    return .{ .frame_json = visual.frame_json, .links = visual.links, .authority = .{ .scroll = .{ .ctx = state, .destroy = State.cleanup, .project = State.project, .resize = State.resize, .keyboard_owner = if (keyboard_profile != null) .{ .project = State.projectKey, .document = document } else null, .max_y = measured.max_y, .viewport = viewport, .vertical_flow = measured.vertical_flow } } };
}

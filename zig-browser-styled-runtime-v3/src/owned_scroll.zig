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
    max_y: u32 = 0,

    fn cleanup(ctx: *anyopaque) void {
        const self: *State = @ptrCast(@alignCast(ctx));
        const a = self.allocator;
        a.free(self.source);
        a.free(self.css);
        a.destroy(self);
    }

    fn project(ctx: *anyopaque, offset: u32) !journey.VisualRevision {
        const self: *State = @ptrCast(@alignCast(ctx));
        var measured: u32 = undefined;
        const visual = try self.render(offset, &measured);
        errdefer self.allocator.free(visual.frame_json);
        if (measured != self.max_y) return error.UnstableScrollGeometry;
        return visual;
    }

    fn render(self: *const State, offset: u32, max_y: *u32) !journey.VisualRevision {
        var sheet: frame.Sheet = .{ .document = self.path, .route = self.stylesheet_path, .bytes = self.css };
        var options = self.options;
        options.scroll_y = offset;
        var scratch: std.Io.Writer.Allocating = .init(self.allocator);
        defer scratch.deinit();
        var receipt: paint.Certification = .{};
        max_y.* = try paint.ownedScrollSnapshot(self.allocator, self.source, options, self.prefs, .{ .ctx = &sheet, .load = frame.Sheet.load }, &receipt, self.fonts, &scratch.writer);
        if (!sheet.read) return error.UnlistedOwnedStylesheet;
        return frame.fromSnapshot(self.allocator, &scratch, false, null);
    }
};

/// HTML and CSS response bytes are copied; the stylesheet route, any
/// preference referents, and trusted fonts are borrowed from the CLI host.
/// That host and its immutable inputs must outlive the Journey Session.
pub fn prepare(a: std.mem.Allocator, path: journey.Path, html: []const u8, css_path: []const u8, css: []const u8, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts) !journey.Prepared {
    const state = try a.create(State);
    errdefer a.destroy(state);
    const source = try a.dupe(u8, html);
    errdefer a.free(source);
    const held_sheet = try a.dupe(u8, css);
    errdefer a.free(held_sheet);
    var scoped = prefs;
    scoped.owned_root_scroll = true;
    state.* = .{ .allocator = a, .path = path, .source = source, .css = held_sheet, .stylesheet_path = css_path, .options = options, .prefs = scoped, .fonts = fonts };
    var measured: u32 = undefined;
    const visual = try state.render(0, &measured);
    state.max_y = measured;
    return .{ .frame_json = visual.frame_json, .links = visual.links, .authority = .{ .scroll = .{ .ctx = state, .destroy = State.cleanup, .project = State.project, .max_y = measured, .viewport = .{ .width = options.width, .height = options.height } } } };
}

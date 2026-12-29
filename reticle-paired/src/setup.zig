//! Brings a started browser to where it can show a page.

const std = @import("std");
const paired = @import("paired");

const Session = paired.session.Session;
const Side = paired.report.Side;
const NoParams = paired.session.NoParams;

pub const Version = struct { product: []const u8, optimize: ?[]const u8 };

/// Our engine says how it was built; Chrome does not.
pub fn version(s: *Session) !Version {
    const value = try expect(try s.call("Browser.getVersion", NoParams{}));
    return .{
        .product = paired.session.stringAt(value, &.{"product"}) orelse return error.BadReply,
        .optimize = paired.session.stringAt(value, &.{"optimizeMode"}),
    };
}

/// Opens the one tab that Chrome is asked about.
pub fn attach(s: *Session, side: Side) !void {
    if (side == .zig) return;
    const target = try expect(try s.call("Target.createTarget", .{ .url = "about:blank" }));
    const target_id = paired.session.stringAt(target, &.{"targetId"}) orelse return error.BadReply;
    const attached = try expect(try s.call("Target.attachToTarget", .{ .targetId = target_id, .flatten = true }));
    s.session_id = paired.session.stringAt(attached, &.{"sessionId"}) orelse return error.BadReply;
}

/// What the interaction pages need. `site` must outlive the session.
pub fn serve(s: *Session, side: Side, site: *paired.site.Site) !void {
    switch (side) {
        .chrome => {
            // Chrome omits whitespace-only text nodes unless asked for them.
            _ = try expect(try s.call("DOM.enable", .{ .includeWhitespace = "all" }));
            // Without it, focus events depend on whether the window has focus.
            _ = try expect(try s.call("Emulation.setFocusEmulationEnabled", .{ .enabled = true }));
            s.listener = site.listener();
            _ = try expect(try s.call("Fetch.enable", paired.site.Site.enable));
        },
        .zig => for (site.documents) |document| {
            _ = try expect(try s.call("Fixture.addDocument", document));
        },
    }
}

pub fn size(s: *Session) !void {
    _ = try expect(try s.call("Page.enable", NoParams{}));
    _ = try expect(try s.call("Emulation.setDeviceMetricsOverride", .{
        .width = paired.pages.viewport[0],
        .height = paired.pages.viewport[1],
        .deviceScaleFactor = 1,
        .mobile = false,
    }));
}

/// Whether two paths name one file, which need not exist yet.
pub fn isSameFile(arena: std.mem.Allocator, io: std.Io, a: []const u8, b: []const u8) !bool {
    return std.mem.eql(u8, try realPath(arena, io, a), try realPath(arena, io, b));
}

fn realPath(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![]const u8 {
    const cwd = std.Io.Dir.cwd();
    if (cwd.realPathFileAlloc(io, path, arena)) |whole| return whole else |err| if (err != error.FileNotFound) return err;
    const dir = cwd.realPathFileAlloc(io, std.fs.path.dirname(path) orelse ".", arena) catch |err| switch (err) {
        // It is made later.
        error.FileNotFound => return std.fs.path.resolve(arena, &.{path}),
        else => |e| return e,
    };
    return std.fs.path.join(arena, &.{ dir, std.fs.path.basename(path) });
}

fn expect(reply: paired.session.Reply) !std.json.Value {
    return switch (reply) {
        .result => |value| value,
        .failure => error.SetupRefused,
    };
}

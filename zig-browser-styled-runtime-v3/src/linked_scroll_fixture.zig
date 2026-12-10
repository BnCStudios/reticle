//! One immutable local linked probe. No script VM, live session, wheel,
//! navigation restore, focus transitions, external resource, or stdout until
//! actual root geometry and raster both succeed.
const std = @import("std");
const paint = @import("painter");
const transport = @import("transport");
const origin = @import("programmatic_origin.zig");

const LocalSheet = struct {
    io: std.Io,
    path: []const u8,
    document_path: []const u8,
    port: u16,
    storage: []u8,
    bytes: ?[]const u8 = null,
    uses: usize = 0,

    fn load(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
        const self: *LocalSheet = @ptrCast(@alignCast(ctx));
        var buffer: [513]u8 = undefined;
        // The linked fixture accepts one literal leading ./ as normal
        // same-directory syntax. A second slash is not a rooted path:
        // './' + '/theme.css' would resolve to a distinct URL, so refuse.
        const relative = if (std.mem.startsWith(u8, href, "./")) leaf: {
            const rest = href[2..];
            if (rest.len == 0 or rest[0] == '/') return error.InvalidStylesheetReference;
            break :leaf rest;
        } else href;
        const resolved = try transport.capturedStylesheetPath(self.document_path, null, relative, &buffer);
        if (!std.mem.eql(u8, resolved, self.path)) return error.UnlistedCaptureStylesheet;
        const bytes = self.bytes orelse try transport.fetchStylesheetAt(
            self.io,
            self.port,
            "/",
            resolved,
            self.storage[0..@min(self.storage.len, remaining)],
        );
        if (bytes.len > remaining) return error.StylesheetLimit;
        self.bytes = bytes;
        self.uses += 1;
        return bytes;
    }
};

fn unsigned(comptime T: type, value: []const u8) !T {
    if (value.len == 0) return error.InvalidViewportArgument;
    for (value) |d| if (!std.ascii.isDigit(d)) return error.InvalidViewportArgument;
    return std.fmt.parseInt(T, value, 10) catch error.InvalidViewportArgument;
}

fn digest(bytes: []const u8) [64]u8 {
    var raw: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &raw, .{});
    return std.fmt.bytesToHex(raw, .lower);
}

// linked-scroll-fixture PORT DOCUMENT_PATH STYLESHEET_PATH WIDTH HEIGHT OFFSET
// Paths are HTTP loopback paths, never exposed as filesystem paths.
pub fn run(init: std.process.Init, args: []const [:0]const u8) !void {
    if (args.len != 6) return error.InvalidViewportArgument;
    const port = try unsigned(u16, args[0]);
    if (port == 0 or std.mem.eql(u8, args[1], args[2])) return error.InvalidViewportArgument;
    try transport.validateCaptureStylesheetRoute(args[2]);
    const options: @TypeOf(paint.default_options) = .{
        .width = try unsigned(u32, args[3]),
        .height = try unsigned(u32, args[4]),
        .scroll_y = try unsigned(u32, args[5]),
        .outer = 0,
        .padding = 0,
        .gap = 0,
    };
    if (options.width == 0 or options.height == 0 or options.width > 2048 or options.height > 2048 or
        options.scroll_y > 16_777_216)
        return error.InvalidViewportArgument;
    const source_storage = try init.gpa.alloc(u8, 16 * 1024);
    defer init.gpa.free(source_storage);
    const response = try transport.fetchDocumentForInitialSnapshotAt(init.io, port, args[1], source_storage);
    // No state flags are accepted from the caller. This route cannot consume
    // any input stream, load another page, or transfer session state.
    // transport rejects fragment-bearing paths and non-success redirects.
    try origin.verify(.{
        .cause = .host_instant_root_probe,
        .scripts_disabled = true,
        .fragment_present = false,
        .refresh_header_present = response.refresh_present,
        .fresh_no_focused_target = true,
        .host_pointer_outside = true,
        .dispatched_user_input = false,
        .live_or_resumable_session = false,
    }, response.body);
    const css_storage = try init.gpa.alloc(u8, 16 * 1024);
    defer init.gpa.free(css_storage);
    var sheet: LocalSheet = .{ .io = init.io, .path = args[2], .document_path = args[1], .port = port, .storage = css_storage };
    var frame: std.Io.Writer.Allocating = .init(init.gpa);
    defer frame.deinit();
    const max_y = try paint.linkedProgrammaticFixture(init.gpa, response.body, options, .{
        .ctx = &sheet,
        .load = LocalSheet.load,
    }, &frame.writer);
    const css = sheet.bytes orelse return error.UnprovedLinkedScrollSheet;
    const expected_uses: usize = if (options.scroll_y == 0) 1 else 2;
    if (sheet.uses != expected_uses) return error.UnprovedLinkedScrollSheet;

    var buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try stdout.interface.writeAll("{\"state\":");
    try std.json.Stringify.value(.{
        .cause = "host_instant_root_probe",
        .offset_y = options.scroll_y,
        .max_y = max_y,
        .document_sha256 = digest(response.body),
        .stylesheet_sha256 = digest(css),
    }, .{}, &stdout.interface);
    try stdout.interface.writeAll(",\"frame\":");
    try stdout.interface.writeAll(frame.written());
    try stdout.interface.writeAll("}\n");
    try stdout.interface.flush();
}

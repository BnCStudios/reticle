//! The commands that open one page, take something from it and end.

const std = @import("std");
const engine_mod = @import("engine");
const host_mod = @import("host");
const render = @import("render");
const command = @import("command.zig");
const markdown = @import("markdown.zig");
const message = @import("message.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const Kind = enum { html, markdown };

/// A page with everything that it needs. It must not move.
const Opened = struct {
    io: Io,
    host: host_mod.Host,
    context: host_mod.Context,
    fonts: *engine_mod.InstalledFonts,
    page: *host_mod.Page,
    visit: host_mod.Visit,

    /// Says on `notes` why it cannot be done.
    fn init(self: *Opened, gpa: Allocator, io: Io, options: anytype, notes: *Io.Writer) !void {
        const url = host_mod.addressOf(gpa, io, options.url) catch |err| return refused(notes, options.url, err);
        defer gpa.free(url);
        self.io = io;
        self.host = try .init(gpa, io, .{});
        errdefer self.host.deinit();
        self.context = .init(gpa);
        errdefer self.context.deinit();
        self.fonts = try .create(gpa, io);
        errdefer self.fonts.destroy();
        self.page = try .create(&self.host, &self.context, .{ .width = options.width, .height = options.height, .fonts = &self.fonts.library });
        errdefer self.page.destroy();
        self.visit = self.page.goto(url, .{ .timeout_ms = options.@"timeout-ms" }) catch |err| return refused(notes, url, err);
        if (self.visit.status >= 400) try notes.print("zig-browser: the server answered {d}\n", .{self.visit.status});
        if (self.visit.end == .timeout) try notes.print("zig-browser: the page was still busy after {d} ms\n", .{options.@"timeout-ms"});
        if (self.page.navigation_error) |err| try notes.print("zig-browser: the page could not go on to another one: {t}\n", .{err});
    }

    fn refused(notes: *Io.Writer, url: []const u8, err: anyerror) anyerror {
        if (err == error.OutOfMemory or err == error.Canceled) return err;
        notes.print("zig-browser: {t}: {s}\n", .{ err, url[0..@min(url.len, 500)] }) catch {};
        return error.Reported;
    }

    fn deinit(self: *Opened) void {
        self.page.destroy();
        self.fonts.destroy();
        self.context.deinit();
        self.host.deinit();
    }

    /// What every answer in JSON begins with.
    fn begin(self: *Opened, json: *std.json.Stringify, arena: Allocator) !void {
        const engine = &self.page.engine;
        try json.beginObject();
        try json.objectField("url");
        try json.write(try message.printable(arena, engine.currentUrl()));
        try json.objectField("title");
        try json.write(try message.printable(arena, try engine.titleAlloc(arena)));
        try json.objectField("status");
        try json.write(self.visit.status);
        try json.objectField("settled");
        try json.write(self.visit.end == .settled);
    }
};

pub fn read(gpa: Allocator, io: Io, kind: Kind, options: command.Reading, notes: *Io.Writer) !void {
    var opened: Opened = undefined;
    try opened.init(gpa, io, options, notes);
    defer opened.deinit();
    const engine = &opened.page.engine;
    const text = switch (kind) {
        .html => try engine_mod.outerHtml(gpa, engine.dom(), engine.dom().root, .{ .max_output_bytes = std.math.maxInt(usize) }),
        .markdown => try markdown.of(gpa, engine),
    };
    defer gpa.free(text);

    var buffer: [32 * 1024]u8 = undefined;
    var out: Output = try .open(io, options.out);
    defer out.close();
    var writer = out.file.writerStreaming(io, &buffer);
    if (options.json) {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var json: std.json.Stringify = .{ .writer = &writer.interface };
        try opened.begin(&json, arena.allocator());
        try json.objectField(@tagName(kind));
        try json.write(if (std.unicode.utf8ValidateSlice(text)) text else try message.printable(arena.allocator(), text));
        try json.endObject();
        try writer.interface.writeByte('\n');
    } else {
        try writer.interface.writeAll(text);
        if (text.len > 0 and text[text.len - 1] != '\n') try writer.interface.writeByte('\n');
    }
    try writer.interface.flush();
}

pub fn picture(gpa: Allocator, io: Io, options: command.Picture, notes: *Io.Writer) !void {
    if (options.out == null and options.json) return reported(notes, "--json needs --out for the picture");
    if (options.out == null and try Io.File.stdout().isTty(io)) return reported(notes, "a picture is nothing for a terminal; use -o FILE");
    var opened: Opened = undefined;
    try opened.init(gpa, io, options, notes);
    defer opened.deinit();
    const engine = &opened.page.engine;
    const page = try engine.ensureLayout();
    var part: render.picture.Part = .{ .x = 0, .y = 0, .width = options.width, .height = options.height };
    if (options.@"full-page") {
        const content = page.tree.nodes.items[page.tree.root].geom.scroll_size;
        part.width = @max(part.width, whole(content.w));
        part.height = @max(part.height, whole(content.h));
    }
    const background = engine.state.options.background;
    const pixels = (if (options.@"full-page") render.picture.paintDocument(gpa, page, part, background) else render.picture.paint(gpa, page, part, background)) catch |err| {
        if (err != error.InvalidDimensions) return err;
        try notes.print("zig-browser: a picture of {d} x {d} is too large\n", .{ part.width, part.height });
        return error.Reported;
    };
    const png = png: {
        defer gpa.free(pixels);
        break :png try render.encodePng(gpa, part.width, part.height, pixels);
    };
    defer gpa.free(png);
    {
        var out: Output = try .open(io, options.out);
        defer out.close();
        try out.file.writeStreamingAll(io, png);
    }
    if (!options.json) return;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var buffer: [4096]u8 = undefined;
    var writer = Io.File.stdout().writerStreaming(io, &buffer);
    var json: std.json.Stringify = .{ .writer = &writer.interface };
    try opened.begin(&json, arena.allocator());
    try json.objectField("width");
    try json.write(part.width);
    try json.objectField("height");
    try json.write(part.height);
    try json.endObject();
    try writer.interface.writeByte('\n');
    try writer.interface.flush();
}

/// What is too large for a picture stays too large.
fn whole(px: f32) u32 {
    return if (px > 0) @intFromFloat(@ceil(@min(px, 1 << 24))) else 0;
}

fn reported(notes: *Io.Writer, comptime why: []const u8) !void {
    try notes.writeAll("zig-browser: " ++ why ++ "\n");
    return error.Usage;
}

const Output = struct {
    io: Io,
    file: Io.File,
    is_own: bool,

    fn open(io: Io, path: ?[]const u8) !Output {
        const name = path orelse return .{ .io = io, .file = .stdout(), .is_own = false };
        return .{ .io = io, .file = try Io.Dir.cwd().createFile(io, name, .{}), .is_own = true };
    }

    fn close(self: *const Output) void {
        if (self.is_own) self.file.close(self.io);
    }
};

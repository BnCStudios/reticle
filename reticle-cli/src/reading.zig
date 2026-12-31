//! The commands that open one page, take something from it and end.

const std = @import("std");
const engine_mod = @import("engine");
const host_mod = @import("host");
const pdf = @import("pdf");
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
        self.host = try .init(gpa, io, .{ .profile = options.profile });
        errdefer self.host.deinit();
        self.context = .init(gpa);
        errdefer self.context.deinit();
        self.fonts = try .create(gpa, io);
        errdefer self.fonts.destroy();
        self.page = try .create(&self.host, &self.context, .{ .width = options.width, .height = options.height, .fonts = &self.fonts.library });
        errdefer self.page.destroy();
        self.visit = self.page.goto(url, .{ .timeout_ms = options.@"timeout-ms" }) catch |err| return refused(notes, url, err);
        if (self.visit.status >= 400) try notes.print("reticle: the server answered {d}\n", .{self.visit.status});
        if (self.visit.end == .timeout) try notes.print("reticle: the page was still busy after {d} ms\n", .{options.@"timeout-ms"});
        if (self.page.navigation_error) |err| try notes.print("reticle: the page could not go on to another one: {t}\n", .{err});
    }

    fn refused(notes: *Io.Writer, url: []const u8, err: anyerror) anyerror {
        if (err == error.OutOfMemory or err == error.Canceled) return err;
        notes.print("reticle: {t}: {s}\n", .{ err, url[0..@min(url.len, 500)] }) catch {};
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

    /// Writes JSON to standard output, with `more` at its end.
    fn tell(self: *Opened, gpa: Allocator, more: anytype) !void {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var buffer: [4096]u8 = undefined;
        var writer = Io.File.stdout().writerStreaming(self.io, &buffer);
        var json: std.json.Stringify = .{ .writer = &writer.interface };
        try self.begin(&json, arena.allocator());
        inline for (@typeInfo(@TypeOf(more)).@"struct".field_names) |name| {
            try json.objectField(name);
            try json.write(@field(more, name));
        }
        try json.endObject();
        try writer.interface.writeByte('\n');
        try writer.interface.flush();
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
    var part: render.picture.Part = .{ .x = 0, .y = 0, .width = options.width, .height = options.height };
    if (options.@"full-page") {
        const page = try engine.ensureLayout();
        const content = page.tree.nodes.items[page.tree.root].geom.scroll_size;
        part.width = @max(part.width, whole(content.w));
        part.height = @max(part.height, whole(content.h));
    }
    const png = engine.renderPng(.{
        .allocator = gpa,
        .clip = @as(?render.picture.Part, if (options.@"full-page") part else null),
        .beyond_viewport = options.@"full-page",
    }) catch |err| {
        if (err != error.InvalidDimensions) return err;
        try notes.print("reticle: a picture of {d} x {d} is too large\n", .{ part.width, part.height });
        return error.Reported;
    };
    defer gpa.free(png);
    {
        var out: Output = try .open(io, options.out);
        defer out.close();
        try out.file.writeStreamingAll(io, png);
    }
    if (options.json) try opened.tell(gpa, .{ .width = part.width, .height = part.height });
}

pub fn paper(gpa: Allocator, io: Io, options: command.Paper, notes: *Io.Writer) !void {
    if (options.out == null and options.json) return reported(notes, "--json needs --out for the PDF");
    if (options.out == null and try Io.File.stdout().isTty(io)) return reported(notes, "a PDF is nothing for a terminal; use -o FILE");
    const upright: pdf.Paper = switch (options.format) {
        .a4 => .a4,
        .letter => .letter,
    };
    var sheet: pdf.Options = .{
        .paper = if (options.landscape) upright.turned() else upright,
        .margins = .{
            .top = points(options.@"margin-top" orelse options.margin),
            .right = points(options.@"margin-right" orelse options.margin),
            .bottom = points(options.@"margin-bottom" orelse options.margin),
            .left = points(options.@"margin-left" orelse options.margin),
        },
        .background = !options.@"no-background",
    };
    const window = sheet.window(options.scale) catch return reported(notes, "the margins leave no room on the paper, or the scale is outside the supported range");
    var opened: Opened = undefined;
    try opened.init(gpa, io, .{ .url = options.url, .width = window.width, .height = window.height, .@"timeout-ms" = options.@"timeout-ms", .profile = options.profile }, notes);
    defer opened.deinit();
    const engine = &opened.page.engine;
    sheet.title = try engine.titleAlloc(gpa);
    defer gpa.free(sheet.title);
    const result = printed: {
        var buffer: [64 * 1024]u8 = undefined;
        var out: Output = try .open(io, options.out);
        defer out.close();
        var writer = out.file.writerStreaming(io, &buffer);
        const result = try writePdf(gpa, engine, sheet, &writer.interface);
        try writer.interface.flush();
        break :printed result;
    };
    if (result.truncated) try notes.print("reticle: the page is too large, so something is missing after {d} pages\n", .{result.pages});
    if (options.json) try opened.tell(gpa, .{ .pages = result.pages, .complete = !result.truncated });
}

fn points(millimetres: f32) f32 {
    return millimetres * 72 / 25.4;
}

pub fn writePdf(gpa: Allocator, engine: *engine_mod.BrowserEngine, options: pdf.Options, out: *Io.Writer) !pdf.Result {
    var sheet = options;
    sheet.links = .{ .ctx = engine, .resolve = targetOf };
    return engine.printPdf(pdf, gpa, sheet, out);
}

/// Where a link leads.
fn targetOf(ctx: *anyopaque, arena: Allocator, href: []const u8) anyerror!?pdf.Target {
    const engine: *engine_mod.BrowserEngine = @ptrCast(@alignCast(ctx));
    const found = try engine.resolveUrl(href) orelse return null;
    defer engine.state.allocator.free(found);
    const url = try arena.dupe(u8, found);
    const own = engine.currentUrl();
    const start = std.mem.findScalar(u8, url, '#') orelse return .{ .address = url };
    const same = std.mem.eql(u8, url[0..start], own[0 .. std.mem.findScalar(u8, own, '#') orelse own.len]);
    return if (same) .{ .place = url[start + 1 ..] } else .{ .address = url };
}

/// What is too large for a picture stays too large.
fn whole(px: f32) u32 {
    return if (px > 0) @intFromFloat(@ceil(@min(px, 1 << 24))) else 0;
}

fn reported(notes: *Io.Writer, comptime why: []const u8) !void {
    try notes.writeAll("reticle: " ++ why ++ "\n");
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

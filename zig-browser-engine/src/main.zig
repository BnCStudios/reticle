const std = @import("std");
const engine_mod = @import("engine");

const max_html_file_bytes: usize = 4 * 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.next();

    var file_path: ?[]const u8 = null;
    var inline_html: ?[]const u8 = null;
    var url_arg: ?[]const u8 = null;
    var width: u32 = 800;
    var height: u32 = 600;
    var eval_js: ?[]const u8 = null;
    var tick_ms: u64 = 0;
    var out_png: ?[]const u8 = null;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--html")) {
            inline_html = args.next() orelse return error.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--url")) {
            url_arg = args.next() orelse return error.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--width")) {
            width = try std.fmt.parseInt(u32, args.next() orelse return error.MissingArgument, 10);
        } else if (std.mem.eql(u8, arg, "--height")) {
            height = try std.fmt.parseInt(u32, args.next() orelse return error.MissingArgument, 10);
        } else if (std.mem.eql(u8, arg, "--eval")) {
            eval_js = args.next() orelse return error.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--tick")) {
            tick_ms = try std.fmt.parseInt(u64, args.next() orelse return error.MissingArgument, 10);
        } else if (std.mem.eql(u8, arg, "--out")) {
            out_png = args.next() orelse return error.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try printUsage(io);
            return;
        } else if (!std.mem.startsWith(u8, arg, "-")) {
            file_path = arg;
        } else {
            return error.UnknownArgument;
        }
    }

    var owned_html: ?[]u8 = null;
    defer if (owned_html) |buf| gpa.free(buf);

    const html_src: []const u8 = if (inline_html) |h|
        h
    else if (file_path) |path| blk: {
        const data = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(max_html_file_bytes));
        owned_html = data;
        break :blk data;
    } else {
        try printUsage(io);
        return;
    };

    const page_url = url_arg orelse (file_path orelse "about:blank");

    const fonts = try engine_mod.InstalledFonts.create(gpa, io);
    defer fonts.destroy();
    var browser = try engine_mod.BrowserEngine.init(gpa, .{
        .viewport_width = width,
        .viewport_height = height,
        .fonts = &fonts.library,
        .clock = engine_mod.realClock(&io),
        .entropy = engine_mod.realEntropy(&io),
    });
    defer browser.deinit();

    try browser.navigateHtml(page_url, html_src);

    if (eval_js) |code| {
        _ = try browser.evalJs(code);
    }
    if (tick_ms > 0) {
        _ = try browser.tickTimers(tick_ms);
    }

    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;

    if (out_png) |png_path| {
        const png_bytes = try browser.renderPng(gpa);
        defer gpa.free(png_bytes);
        try std.Io.Dir.cwd().writeFile(io, .{
            .sub_path = png_path,
            .data = png_bytes,
        });
        try w.print("png={s} bytes={d}\n", .{ png_path, png_bytes.len });
    }

    const ring = browser.consoleRing();
    var ci: usize = 0;
    while (ci < ring.len()) : (ci += 1) {
        if (ring.get(ci)) |entry| {
            try w.print("[console.{s}] {s}\n", .{ entry.level.label(), entry.message });
        }
    }

    const page_title = try browser.titleAlloc(gpa);
    defer gpa.free(page_title);
    const summary = browser.domSummary();

    try w.print(
        "url={s} title=\"{s}\" nodes={d} elements={d} scripts={d} console={d} timers={d}\n",
        .{
            browser.currentUrl(),
            page_title,
            summary.node_count,
            summary.element_count,
            summary.script_count,
            summary.console_entries,
            summary.active_timers,
        },
    );
    try w.flush();
}

fn printUsage(io: std.Io) !void {
    var out_buf: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;
    try w.writeAll(
        "usage: zig-browser-engine [<html-file> | --html \"<html>\"] " ++
            "[--url <url>] [--width <px>] [--height <px>] [--eval \"<js>\"] [--tick <ms>] [--out <file.png>]\n",
    );
    try w.flush();
}

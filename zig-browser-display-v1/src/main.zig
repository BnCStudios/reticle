const std = @import("std");
const layout = @import("layout.zig");
const pipeline = @import("pipeline.zig");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    var demo: pipeline.Archetype = .article;
    var loopback_port: ?u16 = null;
    var loopback_path: []const u8 = "/";
    var width: f32 = 800;
    var height: f32 = 520;
    var scroll_y: f32 = 0;
    var ppm_path: ?[]const u8 = null;
    var svg_path: ?[]const u8 = null;

    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.next();

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--demo")) {
            const val = args.next() orelse return error.MissingArgument;
            if (std.mem.eql(u8, val, "article")) demo = .article else if (std.mem.eql(u8, val, "grid")) demo = .grid else if (std.mem.eql(u8, val, "form")) demo = .form else return error.InvalidDemo;
        } else if (std.mem.eql(u8, arg, "--loopback")) {
            const port_str = args.next() orelse return error.MissingArgument;
            loopback_port = try std.fmt.parseInt(u16, port_str, 10);
            loopback_path = args.next() orelse "/";
        } else if (std.mem.eql(u8, arg, "--width")) {
            width = try std.fmt.parseFloat(f32, args.next() orelse return error.MissingArgument);
        } else if (std.mem.eql(u8, arg, "--height")) {
            height = try std.fmt.parseFloat(f32, args.next() orelse return error.MissingArgument);
        } else if (std.mem.eql(u8, arg, "--scroll")) {
            scroll_y = try std.fmt.parseFloat(f32, args.next() orelse return error.MissingArgument);
        } else if (std.mem.eql(u8, arg, "--ppm")) {
            ppm_path = args.next() orelse return error.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--svg")) {
            svg_path = args.next() orelse return error.MissingArgument;
        }
    }

    const viewport: layout.Viewport = .{ .width = width, .height = height, .scroll_y = scroll_y };
    const res = if (loopback_port) |port|
        try pipeline.loadAndRenderLoopback(gpa, io, port, loopback_path, viewport, .{})
    else
        try pipeline.renderDemo(gpa, demo, viewport);
    defer pipeline.destroyResult(gpa, res);

    if (ppm_path) |p| {
        var file = try std.Io.Dir.cwd().createFile(io, p, .{});
        defer file.close(io);
        var buf: [8192]u8 = undefined;
        var fw = file.writer(io, &buf);
        try res.framebuffer.writePpm(&fw.interface);
        try fw.interface.flush();
    }

    if (svg_path) |p| {
        var file = try std.Io.Dir.cwd().createFile(io, p, .{});
        defer file.close(io);
        var buf: [8192]u8 = undefined;
        var fw = file.writer(io, &buf);
        try res.display_list.writeBurinSvg(&fw.interface);
        try fw.interface.flush();
    }

    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;

    try w.print(
        "title={s}\nstatus={d} redirects={d} ext_css={d}\nviewport={d:.0}x{d:.0} scroll_y={d:.0} content_h={d:.0}\nboxes={d} runs={d} paint_cmds={d} burin_instances={d} actions={d}\n",
        .{
            res.semantic.title(),
            res.final_status,
            res.redirects_followed,
            res.external_stylesheets_loaded,
            viewport.width,
            viewport.height,
            viewport.scroll_y,
            res.tree.content_height,
            res.tree.box_count,
            res.tree.run_count,
            res.display_list.command_count,
            res.display_list.burin_instance_count,
            res.semantic.action_count,
        },
    );

    try w.writeAll("pixel_digest=");
    for (res.pixel_digest) |b| try w.print("{x:0>2}", .{b});
    try w.writeAll("\n");

    var i: usize = 0;
    while (i < res.semantic.node_count) : (i += 1) {
        const n = &res.semantic.nodes[i];
        if (!n.interactive) continue;
        try w.print(
            "action[{d}] role={s} label=\"{s}\" href=\"{s}\" box=({d:.0},{d:.0},{d:.0},{d:.0})\n",
            .{
                n.action_id,
                @tagName(n.role),
                n.label(),
                n.href(),
                n.viewport_rect.x,
                n.viewport_rect.y,
                n.viewport_rect.width,
                n.viewport_rect.height,
            },
        );
    }
    try w.flush();
}

//! Our engine's process: reads messages from descriptor 3, answers on 4.

const std = @import("std");
const paired = @import("paired");
const engine_mod = @import("engine");
const serve = @import("serve.zig");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const input: std.Io.File = .{ .handle = 3, .flags = .{ .nonblocking = false } };
    const output: std.Io.File = .{ .handle = 4, .flags = .{ .nonblocking = false } };

    const fonts = try engine_mod.InstalledFonts.create(init.gpa, io);
    defer fonts.destroy();
    var server: serve.Server = try .init(init.gpa, paired.pages.viewport);
    defer server.deinit();
    server.engine.state.options.fonts = &fonts.library;
    var splitter: paired.frame.Splitter = .{ .gpa = init.gpa };
    defer splitter.deinit();

    var out_buf: [64 * 1024]u8 = undefined;
    var writer = output.writerStreaming(io, &out_buf);
    var in_buf: [64 * 1024]u8 = undefined;
    while (true) {
        const n = input.readStreaming(io, &.{&in_buf}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |e| return e,
        };
        try splitter.push(in_buf[0..n]);
        while (try splitter.next()) |message| try server.answer(message, &writer.interface);
        try writer.interface.flush();
    }
    if (splitter.hasPartial()) return error.TruncatedMessage;
}

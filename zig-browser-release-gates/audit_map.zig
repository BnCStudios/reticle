const std = @import("std");
const registry = @import("audit_registry.zig");

pub fn main(init: std.process.Init) !void {
    var buffer: [1024]u8 = undefined;
    var stream = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stream.interface;
    try out.writeAll("scope\tpackage\ttarget\n");
    for (registry.native) |entry| try out.print("native\t{s}\t{s}\n", .{ entry.package, entry.target });
    for (registry.separate) |entry| try out.print("separate prerequisites\t{s}\t{s}\n", .{ entry.package, entry.target });
    try out.flush();
}

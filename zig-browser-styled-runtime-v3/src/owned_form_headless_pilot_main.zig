//! Opt-in pure-Zig semantic command and native BGRA evidence executable.
//! The shipping zig-styled-browser executable remains separate.
const std = @import("std");
const pilot = @import("owned_form_pilot_actor.zig");
const driver = @import("owned_form_dual_driver.zig");

pub fn main(init: std.process.Init) !void {
    var source = try pilot.Fixture.load(init);
    defer source.deinit();
    var session = try source.attach();
    defer session.deinit();
    var bridge: driver.Bridge = .{ .session = &session, .nonce = source.nonce };
    var out: [8192]u8 = undefined;
    var input: [4097]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &out);
    var reader = std.Io.File.stdin().reader(init.io, &input);
    try pilot.record(&output.interface, &bridge, "semantic-api", "initial", null);
    while (try reader.interface.takeDelimiter('\n')) |line| {
        if (pilot.semanticLine(init.gpa, &bridge, line)) |_| {
            try pilot.record(&output.interface, &bridge, "semantic-api", "request", null);
        } else |err| {
            if (!pilot.recoverable(err)) return err;
            try pilot.record(&output.interface, &bridge, "semantic-api", "request", err);
        }
    }
}

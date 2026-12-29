//! The classes of events, and events that scripts make.

const std = @import("std");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const BrowserEngine = @import("engine").BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const open = recorded_mod.open;
const page = recorded_mod.page;
const recorded = @embedFile("event_classes.txt");
const replay = recorded_mod.replay;

test "scripts make events as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "nothing that an event has is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "a page that had no memory for its window can be left" {
    var fail_index: usize = 0;
    while (true) : (fail_index += 1 + fail_index / 8) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try BrowserEngine.init(failing.allocator(), .{});
        defer engine.deinit();
        failing.fail_index = failing.alloc_index + fail_index;
        engine.navigateHtml("https://site.example/", "<!doctype html><body>") catch {};
        failing.fail_index = std.math.maxInt(usize);
        try engine.navigateHtml("https://site.example/next", "<!doctype html><title>next</title>");
        try expectJs(&engine, "document.title + new Event('a').type", "nexta");
        if (!failing.has_induced_failure) break;
    }
}

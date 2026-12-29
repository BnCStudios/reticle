//! Expressions that Chrome answered, asked again here.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const page_url = input_support_mod.page_url;

pub const helpers = @embedFile("dom_api.js");
pub const page = "<!doctype html><html><head><title>t</title></head><body></body><script>" ++ helpers ++ "</script></html>";

pub fn open(limits: engine_mod.EngineLimits, html: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html);
    return engine;
}

/// Runs the expressions of `recorded`, each followed by what Chrome for Testing 158 made of it on
/// `page`, and returns how many gave something else.
pub fn replay(engine: *BrowserEngine, recorded: []const u8, every: usize) !usize {
    return replaySome(engine, recorded, every, every - 1);
}

/// `replay` for only the expression number `index`.
pub fn replayOne(engine: *BrowserEngine, recorded: []const u8, index: usize) !usize {
    return replaySome(engine, recorded, std.math.maxInt(usize), index);
}

fn replaySome(engine: *BrowserEngine, recorded: []const u8, every: usize, first: usize) !usize {
    // The page evaluates them, which a page without a policy may not.
    engine.state.js.setCodePolicy(.always);
    var wrong: usize = 0;
    var count: usize = 0;
    var lines = std.mem.splitScalar(u8, recorded, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "> ")) continue;
        const expected = lines.next().?;
        defer count += 1;
        if (count % every != first) continue;
        const call = try std.fmt.allocPrint(testing.allocator, "run({f})", .{std.json.fmt(line[2..], .{})});
        defer testing.allocator.free(call);
        const val = try engine.evalJs(call);
        const actual = if (val == .string) val.string.bytes else "no text";
        if (std.mem.eql(u8, expected, actual)) continue;
        std.debug.print("{s}\n  Chrome {s}\n  engine {s}\n", .{ line, expected, actual });
        wrong += 1;
    }
    return wrong;
}

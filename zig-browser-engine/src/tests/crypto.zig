//! `crypto` and `Math.random` with and without random bytes from the host.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const expectJs = input_support_mod.expectJs;
const testing = std.testing;

/// Gives 1, 2, 3 and so on, and fails when there is nothing `left`.
const Counter = struct {
    last: u8 = 0,
    left: usize = std.math.maxInt(usize),

    fn fill(ctx: *anyopaque, out: []u8) anyerror!void {
        const self: *Counter = @ptrCast(@alignCast(ctx));
        if (out.len > self.left) return error.EntropyUnavailable;
        self.left -= out.len;
        for (out) |*byte| {
            self.last +%= 1;
            byte.* = self.last;
        }
    }

    fn open(self: *Counter, url: []const u8, html: []const u8) !BrowserEngine {
        var engine = try BrowserEngine.init(testing.allocator, .{ .entropy = .{ .ctx = self, .fill = fill } });
        errdefer engine.deinit();
        try engine.navigateHtml(url, html);
        return engine;
    }
};

test "crypto answers as in Chrome" {
    var counter: Counter = .{};
    var engine = try counter.open("https://site.example/", recorded_mod.page);
    defer engine.deinit();
    try testing.expectEqual(0, try recorded_mod.replay(&engine, @embedFile("crypto.txt"), 1));
}

test "random numbers are those of the host" {
    var counter: Counter = .{ .left = 6 + 16 };
    var engine = try counter.open("https://site.example/", "<body>");
    defer engine.deinit();
    try expectJs(&engine, "const a = new Uint8Array(8); crypto.getRandomValues(a.subarray(1, 7)); a.join()", "0,1,2,3,4,5,6,0");
    try expectJs(&engine, "crypto.randomUUID()", "0708090a-0b0c-4d0e-8f10-111213141516");
    // It ran dry, and no number is made up.
    try expectJs(&engine, "try { crypto.getRandomValues(a) } catch (e) { a.join() + e.name }", "0,1,2,3,4,5,6,0OperationError");
    try expectJs(&engine, "try { crypto.randomUUID() } catch (e) { e.name }", "OperationError");
}

test "without random bytes from the host crypto gives none, and Math.random the same in every run" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    const page = "<body><script>const own = [Math.random(), Math.random()].join()</script>";
    try engine.navigateHtml("https://site.example/", page);
    try expectJs(&engine, "try { crypto.getRandomValues(new Uint8Array(1)) } catch (e) { e.name + (e instanceof DOMException) }", "OperationErrortrue");
    const first = try testing.allocator.dupe(u8, (try engine.evalJs("own")).string.bytes);
    defer testing.allocator.free(first);
    try engine.navigateHtml("https://site.example/", page);
    try expectJs(&engine, "own", first);

    var limits: engine_mod.EngineLimits = .{};
    limits.js.random_seed = 1;
    var other = try BrowserEngine.init(testing.allocator, .{ .limits = limits });
    defer other.deinit();
    try other.navigateHtml("https://site.example/", page);
    try testing.expect(!std.mem.eql(u8, first, (try other.evalJs("own")).string.bytes));
}

test "random identifiers are for secure pages only" {
    var counter: Counter = .{};
    for ([_]struct { []const u8, []const u8 }{
        .{ "https://site.example/", "true function function" },
        .{ "http://localhost:8080/", "true function function" },
        .{ "http://127.0.0.1/", "true function function" },
        .{ "file:///tmp/a.html", "true function function" },
        .{ "http://site.example/", "false undefined function" },
        .{ "http://localhost.site.example/", "false undefined function" },
    }) |case| {
        const url, const answer = case;
        var engine = try counter.open(url, "<body>");
        defer engine.deinit();
        try expectJs(&engine, "[isSecureContext, typeof crypto.randomUUID, typeof crypto.getRandomValues].join(' ')", answer);
    }
}

test "random bytes count as work" {
    var counter: Counter = .{};
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 500_000;
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .entropy = .{ .ctx = &counter, .fill = Counter.fill } });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<body>");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("const a = new Uint8Array(65536); for (;;) crypto.getRandomValues(a)"));
    const given = std.math.maxInt(usize) - counter.left;
    try testing.expect(given > 65536 and given < 64 << 20);
}

//! What an agent may do, whatever its scripts say. Each doubt is a refusal: a tool that is not listed
//! here, an argument that is not there, and a limit that makes no sense.

const std = @import("std");
const turret = @import("turret");

const Allocator = std.mem.Allocator;
const Guard = turret.engine.Guard;
const guards = turret.guards;

pub const Limits = struct {
    /// The tools that a script may call: a name such as `read.text`, or `read.*` for a namespace.
    allow: []const []const u8 = &.{ "tabs.*", "nav.*", "page.*", "read.*", "forms.*", "cookies.*" },
    /// Those that it may not call, also if `allow` has them.
    deny: []const []const u8 = &.{},
    /// How many pages the tools may ask for as long as the server lives.
    page_loads: u64 = 100_000,
    /// So many calls may come at once, and then as many each minute.
    calls_per_minute: u64 = 3_000,
    /// How deep the JSON of a message may be nested, at most 512.
    json_depth: usize = 32,
};

/// Which tools ask for a page. A script that clicks may do so, too, but that is up to the page.
const Loads = enum { never, always, with_url };
const loads_of: std.StaticStringMap(Loads) = .initComptime(.{
    .{ "tabs.open", .with_url },
    .{ "tabs.list", .never },
    .{ "tabs.switch", .never },
    .{ "tabs.close", .never },
    .{ "nav.goto", .with_url },
    .{ "nav.back", .always },
    .{ "nav.forward", .always },
    .{ "nav.reload", .always },
    .{ "nav.wait", .never },
    .{ "page.observe", .never },
    .{ "page.act", .never },
    .{ "page.scroll", .never },
    .{ "page.screenshot", .never },
    .{ "read.text", .never },
    .{ "read.html", .never },
    .{ "read.markdown", .never },
    .{ "read.evaluate", .never },
    .{ "forms.fill", .never },
    .{ "forms.select", .never },
    .{ "forms.submit", .always },
    .{ "cookies.list", .never },
});

pub fn isKnown(tool: []const u8) bool {
    return loads_of.has(tool);
}

pub const Policy = struct {
    limits: Limits,
    io: std.Io,
    loaded: u64 = 0,
    calls: guards.rate_window.TokenBucket,

    pub fn init(io: std.Io, limits: Limits) Policy {
        return .{ .limits = limits, .io = io, .calls = .{
            .capacity = limits.calls_per_minute,
            .refill_tokens = limits.calls_per_minute,
            .refill_ms = std.time.ms_per_min,
            .tokens = limits.calls_per_minute,
            .last_refill_ms = nowMs(io),
        } };
    }

    pub fn guard(self: *Policy) Guard {
        return .{ .context = self, .check = check };
    }

    fn check(context: *anyopaque, arena: Allocator, attempt: Guard.Attempt) anyerror!Guard.Verdict {
        const self: *Policy = @ptrCast(@alignCast(context));
        return self.decide(arena, attempt, nowMs(self.io));
    }

    /// Counts the call only if it is allowed.
    fn decide(self: *Policy, arena: Allocator, attempt: Guard.Attempt, now_ms: u64) !Guard.Verdict {
        const tool = guards.tool_call.checkTool(attempt.tool, .{ .allow = self.limits.allow, .deny = self.limits.deny });
        if (!tool.allowed()) return deny(arena, attempt, "ToolDenied", "the person who started this server does not allow it ({t})", .{tool});
        const loads = switch (loads_of.get(attempt.tool) orelse
            return deny(arena, attempt, "ToolDenied", "its limits are not known", .{})) {
            .never => false,
            .always => true,
            .with_url => switch (attempt.args.get("url") orelse .null) {
                .string => true,
                // A new tab is empty without one.
                .null => if (std.mem.eql(u8, attempt.tool, "tabs.open")) false else return error.UrlIsMissing,
                else => return error.UrlIsNotText,
            },
        };
        if (loads) {
            const spend = guards.spend_cap.check(1, self.loaded, self.limits.page_loads);
            if (!spend.allowed()) return deny(arena, attempt, "LoadsDenied", "this server may load {d} pages, and has loaded {d}", .{ self.limits.page_loads, self.loaded });
        }
        const rate = self.calls.take(now_ms, 1);
        if (!rate.allowed()) return if (rate.retry_after_ms) |wait|
            deny(arena, attempt, "RateDenied", "scripts may call {d} tools in a minute; go on in {d} ms", .{ self.limits.calls_per_minute, wait })
        else
            deny(arena, attempt, "RateDenied", "scripts may call {d} tools in a minute ({t})", .{ self.limits.calls_per_minute, rate.verdict });
        self.loaded += @intFromBool(loads);
        return .allow;
    }

    fn deny(arena: Allocator, attempt: Guard.Attempt, code: []const u8, comptime reason: []const u8, args: anytype) !Guard.Verdict {
        return .{ .deny = .{ .code = code, .message = try std.fmt.allocPrint(arena, "`{s}` was not called: " ++ reason, .{attempt.tool} ++ args) } };
    }

    pub const Refusal = struct { code: i32, message: []const u8 };

    /// Looks at a message before anything parses it. Null if it may pass.
    pub fn refuse(self: *const Policy, arena: Allocator, message: []const u8) !?Refusal {
        const parse_error = -32700;
        return switch (guards.json_depth.check(message, self.limits.json_depth)) {
            .allow => null,
            .too_deep => .{ .code = parse_error, .message = try std.fmt.allocPrint(arena, "the message is nested deeper than {d} levels", .{self.limits.json_depth}) },
            .unsupported_limit => .{ .code = -32603, .message = "this server has a limit for nested messages that it cannot check" },
            else => .{ .code = parse_error, .message = "the message is not valid JSON" },
        };
    }
};

fn nowMs(io: std.Io) u64 {
    return std.math.lossyCast(u64, std.Io.Clock.awake.now(io).toMilliseconds());
}

const testing = std.testing;

const Tester = struct {
    arena: std.heap.ArenaAllocator = .init(testing.allocator),
    policy: Policy,

    fn init(limits: Limits) Tester {
        var policy: Policy = .init(testing.io, limits);
        policy.calls.last_refill_ms = 0;
        return .{ .policy = policy };
    }

    fn decide(self: *Tester, now_ms: u64, tool: []const u8, url: ?turret.data.Data) !Guard.Verdict {
        const given = [_]turret.data.Data.Field{.{ .name = "url", .value = url orelse .null }};
        const args: turret.data.Data = .{ .record = given[0..@intFromBool(url != null)] };
        return self.policy.decide(self.arena.allocator(), .{ .tool = tool, .args = args }, now_ms);
    }

    /// `expected` is the code of the refusal, or null.
    fn expect(self: *Tester, now_ms: u64, tool: []const u8, url: ?turret.data.Data, expected: ?[]const u8) !void {
        errdefer std.debug.print("{s} at {d}\n", .{ tool, now_ms });
        switch (try self.decide(now_ms, tool, url)) {
            .allow => try testing.expectEqual(null, expected),
            .deny => |failure| try testing.expectEqualStrings(expected orelse "allowed", failure.code),
        }
    }
};

test "a refused call counts for nothing, and time brings calls back" {
    var t: Tester = .init(.{ .calls_per_minute = 2, .page_loads = 1, .deny = &.{"nav.back"} });
    defer t.arena.deinit();
    try t.expect(0, "nav.back", null, "ToolDenied");
    try t.expect(0, "nav.goto", .{ .string = "a" }, null);
    try t.expect(0, "nav.goto", .{ .string = "a" }, "LoadsDenied");
    try t.expect(0, "nav.reload", null, "LoadsDenied");
    // A tab without an address loads nothing.
    try t.expect(0, "tabs.open", .null, null);
    try t.expect(0, "read.text", null, "RateDenied");
    try t.expect(29_999, "read.text", null, "RateDenied");
    try t.expect(30_000, "read.text", null, null);
    // A clock that goes back.
    try t.expect(29_000, "read.text", null, "RateDenied");
    try testing.expectEqual(1, t.policy.loaded);
}

test "what is not clear is refused" {
    var t: Tester = .init(.{ .allow = &.{ "nav.*", "new.*", "tabs.*" } });
    defer t.arena.deinit();
    try t.expect(0, "read.text", null, "ToolDenied");
    try t.expect(0, "new.tool", null, "ToolDenied");
    try testing.expectError(error.UrlIsMissing, t.decide(0, "nav.goto", null));
    try testing.expectError(error.UrlIsMissing, t.decide(0, "nav.goto", .null));
    try testing.expectError(error.UrlIsNotText, t.decide(0, "tabs.open", .{ .int = 1 }));
    t.policy.limits.deny = &.{"cookies*"};
    try t.expect(0, "nav.back", null, "ToolDenied");
    for ([_]Limits{ .{ .page_loads = 0 }, .{ .calls_per_minute = 0 } }, [_][]const u8{ "LoadsDenied", "RateDenied" }) |limits, code| {
        var none: Tester = .init(limits);
        defer none.arena.deinit();
        try none.expect(0, "nav.back", null, code);
    }
    const a = t.arena.allocator();
    t.policy.limits.json_depth = 2;
    try testing.expectEqual(null, try t.policy.refuse(a, "{\"a\":[1]}"));
    try testing.expectEqualStrings("the message is nested deeper than 2 levels", (try t.policy.refuse(a, "{\"a\":[[]]}")).?.message);
    try testing.expectEqualStrings("the message is not valid JSON", (try t.policy.refuse(a, "{\"a\":[}")).?.message);
    t.policy.limits.json_depth = 513;
    try testing.expectEqual(-32603, (try t.policy.refuse(a, "{}")).?.code);
}

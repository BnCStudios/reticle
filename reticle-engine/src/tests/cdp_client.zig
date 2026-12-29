//! A client of the DevTools protocol for the tests.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

pub const Client = struct {
    engine: BrowserEngine,
    arena: std.heap.ArenaAllocator,

    pub fn init(options: engine_mod.engine.EngineOptions) !Client {
        return initWith(testing.allocator, options);
    }

    pub fn initWith(allocator: std.mem.Allocator, options: engine_mod.engine.EngineOptions) !Client {
        var engine: BrowserEngine = try .init(allocator, options);
        engine.state.devtools.frame_id = "F1";
        return .{ .engine = engine, .arena = .init(testing.allocator) };
    }

    pub fn deinit(c: *Client) void {
        c.engine.deinit();
        c.arena.deinit();
    }

    /// Sends `method {params}` and returns the answer without its number.
    pub fn send(c: *Client, message: []const u8) ![]const u8 {
        const a = c.arena.allocator();
        const cut = std.mem.indexOfScalar(u8, message, ' ') orelse message.len;
        const params = if (cut == message.len) "{}" else message[cut + 1 ..];
        const answer = try c.engine.devtoolsDispatch(a, try std.fmt.allocPrint(a, "{{\"id\":7,\"method\":\"{s}\",\"params\":{s}}}", .{ message[0..cut], params }));
        if (answer.len == 0) return "later";
        try testing.expect(std.mem.startsWith(u8, answer, "{\"id\":7,"));
        return answer["{\"id\":7,".len .. answer.len - 1];
    }

    pub fn expect(c: *Client, message: []const u8, answer: []const u8) !void {
        try testing.expectEqualStrings(answer, try c.send(message));
    }

    /// `part` is somewhere in the answer.
    pub fn expectPart(answer: []const u8, part: []const u8) !void {
        if (std.mem.indexOf(u8, answer, part) == null) try testing.expectEqualStrings(part, answer);
    }

    pub fn value(c: *Client, script: []const u8, expected: []const u8) !void {
        const a = c.arena.allocator();
        const answer = try c.send(try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":{f},\"returnByValue\":true}}", .{std.json.fmt(script, .{})}));
        const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, try std.fmt.allocPrint(a, "{{{s}}}", .{answer}), .{});
        try testing.expectEqualStrings(expected, parsed.object.get("result").?.object.get("result").?.object.get("value").?.string);
    }

    /// The events since the last call, one on each line, with their most telling parts.
    pub fn heard(c: *Client) ![]const u8 {
        const a = c.arena.allocator();
        var out: std.ArrayList(u8) = .empty;
        while (c.engine.popDevToolsEvent()) |event| {
            defer c.engine.state.allocator.free(event);
            const root = (try std.json.parseFromSliceLeaky(std.json.Value, a, event, .{})).object;
            if (root.get("id")) |id| {
                try out.print(a, "answer {d} {s}\n", .{ id.integer, std.mem.trimEnd(u8, event[std.mem.indexOfScalar(u8, event, ',').? + 1 ..], "\n") });
                continue;
            }
            const method = root.get("method").?.string;
            const params = switch (root.get("params").?) {
                .object => |object| object,
                else => |other| {
                    try out.print(a, "{s} with {t} for its parameters\n", .{ method, other });
                    continue;
                },
            };
            if (std.mem.startsWith(u8, method, "Network.") or std.mem.startsWith(u8, method, "DOM.")) continue;
            try out.appendSlice(a, method);
            if (params.get("frameId")) |frame| try testing.expectEqualStrings("F1", frame.string);
            if (params.get("name")) |name| try out.print(a, " {s} {s}", .{ params.get("loaderId").?.string, name.string });
            if (params.get("frame")) |frame| {
                try testing.expectEqualStrings("F1", frame.object.get("id").?.string);
                try out.print(a, " {s} {s}", .{ frame.object.get("loaderId").?.string, frame.object.get("url").?.string });
            }
            if (params.get("context")) |context| {
                try testing.expectEqualStrings("F1", context.object.get("auxData").?.object.get("frameId").?.string);
                try out.print(a, " {d} {s}", .{ context.object.get("id").?.integer, context.object.get("origin").?.string });
                const is_default = context.object.get("auxData").?.object.get("isDefault").?.bool;
                try testing.expectEqualStrings(if (is_default) "default" else "isolated", context.object.get("auxData").?.object.get("type").?.string);
                if (!is_default) try out.print(a, " world '{s}'", .{context.object.get("name").?.string});
            }
            try out.append(a, '\n');
        }
        return out.items;
    }

    pub fn expectHeard(c: *Client, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, try c.heard());
    }
};

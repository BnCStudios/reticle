//! Tests of the engine adapter and of the process boundary, on small
//! authored scripts.

const std = @import("std");
const test262 = @import("test262");
const engine = @import("engine");
const paths = @import("paths");
const files = @import("files.zig");
const pool = @import("pool.zig");
const chrome = @import("chrome.zig");
const spawn = @import("spawn.zig");

const wire = test262.wire;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const harness = [_]wire.Source{
    .{ .name = "assert.js", .text = "function assert(ok, message) { if (ok !== true) throw new Test262Error(message); }" },
    .{ .name = "sta.js", .text =
    \\function Test262Error(message) { this.message = message; }
    \\Test262Error.prototype.toString = function () { return "Test262Error: " + this.message; };
    },
};

fn request(text: []const u8) wire.Request {
    return .{ .harness = &harness, .test_file = .{ .name = "t.js", .text = text }, .strict = false };
}

fn expectThrown(response: wire.Response, stage: wire.Stage, name: []const u8) !wire.Thrown {
    const t = switch (response.result) {
        .thrown => |t| t,
        else => return error.NothingThrown,
    };
    try expectEqual(stage, t.stage);
    try expectEqualStrings(name, t.type);
    return t;
}

test "harness functions reach the test" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const ok = try engine.run(arena.allocator(), request("assert(1 + 1 === 2, 'sum');"));
    try expect(ok.result == .completed);
    const parse = try engine.run(arena.allocator(), request("assert(true, ''); var 1;"));
    _ = try expectThrown(parse, .parse, "SyntaxError");
}

test "a harness file that does not load is named" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var r = request("1;");
    r.harness = &.{ harness[0], .{ .name = "broken.js", .text = "var 1;" } };
    const t = try expectThrown(try engine.run(arena.allocator(), r), .harness, "SyntaxError");
    try expectEqualStrings("broken.js", t.file);
}

test "async files report through print" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const r = request("print('Test262:AsyncTestComplete');");
    const response = try engine.run(arena.allocator(), r);
    try expect(response.result == .completed);
    try expectEqual(1, response.prints.len);
    try expectEqualStrings("Test262:AsyncTestComplete", response.prints[0]);
}

test "a completion message is kept after many other prints" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const r = request("for (var i = 0; i < 40; i++) print('note'); print('Test262:AsyncTestComplete');");
    const response = try engine.run(arena.allocator(), r);
    try expectEqual(wire.max_prints + 1, response.prints.len);
    try expectEqualStrings("Test262:AsyncTestComplete", response.prints[wire.max_prints]);
}

test "type and message of an uncaught exception" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const t = try expectThrown(try engine.run(arena.allocator(), request("null.x;")), .runtime, "TypeError");
    try expect(t.message.len > 0);
    const text = try expectThrown(try engine.run(arena.allocator(), request("throw 'plain';")), .runtime, "string");
    try expectEqualStrings("plain", text.message);
}

test "microtasks run before the result is read" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const response = try engine.run(arena.allocator(), request("Promise.resolve(7).then(function (v) { print('got ' + v); });"));
    try expectEqual(1, response.prints.len);
    try expectEqualStrings("got 7", response.prints[0]);
}

test "$262.evalScript runs global code and throws SyntaxError" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const response = try engine.run(arena.allocator(), request(
        \\$262.evalScript("var made = 5;");
        \\assert(made === 5, "global");
        \\var caught = false;
        \\try { $262.evalScript("var 1;"); } catch (e) { caught = e instanceof SyntaxError; }
        \\assert(caught, "type");
    ));
    try expect(response.result == .completed);
}

test "only the strict variant is strict" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var r = request("010;");
    try expect((try engine.run(arena.allocator(), r)).result == .completed);
    r.strict = true;
    _ = try expectThrown(try engine.run(arena.allocator(), r), .parse, "SyntaxError");
}

test "an engine limit is not a JavaScript exception" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const deep = @as([1000]u8, @splat('(')) ++ "1" ++ @as([1000]u8, @splat(')')) ++ ";";
    const response = try engine.run(arena.allocator(), request(deep));
    try expect(response.result == .refused);
    try expectEqual(.parse, response.result.refused.stage);
    try expectEqualStrings("MaxDepthExceeded", response.result.refused.reason);
}

fn observe(arena: std.mem.Allocator, exe: []const u8, deadline_ms: u32, text: []const u8) !test262.judge.Observation {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena);
    return spawn.observe(arena, std.testing.io, .{
        .exe = exe,
        .request_path = try std.fmt.allocPrint(arena, "{s}/request.json", .{dir}),
        .deadline_ms = deadline_ms,
    }, request(text));
}

test "the engine process answers across the pipe" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const good = try observe(arena.allocator(), paths.zig, 60_000, "assert(true, '');");
    try expect(good.response.result == .completed);
    const bad = try observe(arena.allocator(), paths.zig, 60_000, "var 1;");
    _ = try expectThrown(bad.response, .parse, "SyntaxError");
}

test "the engine process shows which syntax it lacks" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const functions = &test262.syntax.families[test262.syntax.index("functions")];
    for (functions.probes) |text| {
        try expect(test262.syntax.parsed(try observe(arena.allocator(), paths.zig, 60_000, text)));
    }
    try expect(!test262.syntax.parsed(try observe(arena.allocator(), paths.zig, 60_000, "function f( {}")));
}

test "a crash, a hang and a flood each cost one observation" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const panic = try observe(a, paths.fixture, 60_000, "PANIC");
    try expectEqualStrings("signal ABRT: fixture panic", panic.crash);
    try expectEqualStrings("exit code 3", (try observe(a, paths.fixture, 60_000, "EXIT")).crash);
    try expect((try observe(a, paths.fixture, 60_000, "FLOOD")) == .crash);
    try expect((try observe(a, paths.fixture, 60_000, "GARBAGE")) == .crash);
    try expect((try observe(a, paths.fixture, 60_000, "")) == .crash);
    try expectEqualStrings("no result within 300 ms", (try observe(a, paths.fixture, 300, "HANG")).timeout);
}

test "Chrome gets its pipes on 3 and 4 and no session bus" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const probe = "read line <&3 || :; printf '%s' \"$DBUS_SESSION_BUS_ADDRESS\" >&4; echo lost";
    const result = try std.process.run(arena.allocator(), std.testing.io, .{ .argv = &.{ "/bin/sh", "-c", chrome.pipe_script, "/bin/sh", "-c", probe } });
    try expectEqualStrings("disabled:", result.stdout);
}

fn tmpPath(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, name: []const u8) ![]const u8 {
    return std.fs.path.join(arena, &.{ try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena), name });
}

test "a file that the working tree lacks is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmpPath(a, &tmp, "");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "here.js", .data = "hello\n" });
    const blob = "ce013625030ba8dba906f756967f9e9ca394464a";
    try expectEqualStrings("hello\n", try files.readVerified(a, std.testing.io, root, .{ .path = "here.js", .blob = blob }));
    try std.testing.expectError(error.MissingFile, files.readVerified(a, std.testing.io, root, .{ .path = "sparse.js", .blob = blob }));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "here.js", .data = "changed\n" });
    try std.testing.expectError(error.ModifiedFile, files.readVerified(a, std.testing.io, root, .{ .path = "here.js", .blob = blob }));
}

test "the scratch directory is gone after success and after failure" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmpPath(arena.allocator(), &tmp, "scratch");
    const Body = struct {
        path: []const u8,
        fails: bool,

        fn run(self: @This()) anyerror!void {
            var dir = try std.Io.Dir.cwd().openDir(std.testing.io, self.path, .{});
            defer dir.close(std.testing.io);
            try dir.writeFile(std.testing.io, .{ .sub_path = "left", .data = "x" });
            if (self.fails) return error.Planned;
        }
    };
    // Each call also proves that the one before it left nothing behind.
    try std.testing.expectError(error.Planned, files.withScratch(std.testing.io, path, Body{ .path = path, .fails = true }, Body.run));
    try files.withScratch(std.testing.io, path, Body{ .path = path, .fails = false }, Body.run);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(std.testing.io, "scratch", .{}));
}

test "workers have ended when a later one fails to start" {
    const Context = struct {
        stopping: std.atomic.Value(bool) = .init(false),
        ended: std.atomic.Value(usize) = .init(0),
        fail_at: usize,

        pub fn spawn(self: *@This(), index: usize) std.Thread.SpawnError!std.Thread {
            if (index == self.fail_at) return error.SystemResources;
            return .spawn(.{}, work, .{self});
        }

        pub fn stop(self: *@This()) void {
            self.stopping.store(true, .release);
        }

        fn work(self: *@This()) void {
            while (self.fail_at < 3 and !self.stopping.load(.acquire)) std.atomic.spinLoopHint();
            std.testing.io.sleep(.fromMilliseconds(50), .awake) catch {};
            _ = self.ended.fetchAdd(1, .acq_rel);
        }
    };
    var threads: [3]std.Thread = undefined;
    var failing: Context = .{ .fail_at = 2 };
    try std.testing.expectError(error.SystemResources, pool.run(&threads, &failing));
    try expectEqual(2, failing.ended.load(.acquire));
    var fine: Context = .{ .fail_at = 3 };
    try pool.run(&threads, &fine);
    try expectEqual(3, fine.ended.load(.acquire));
    try expect(!fine.stopping.load(.acquire));
}

//! The memory a match takes to go back, and checking a literal without compiling it.

const std = @import("std");
const js = @import("../root.zig");

const regexp = js.regexp;
const testing = std.testing;

test "a match goes back over a long text" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 5_000_000 });
    defer eng.deinit();
    const res = try eng.eval(
        \\const text = "ab".repeat(50000);
        \\[/^(?:a|b)*$/.test(text), /^(?:a|b)*$/.test(text + "c"), /^(?:(a)|(b))*?$/.exec(text)[2],
        \\ text.replace(/(?:a|b)+/, "").length].join()
    );
    try testing.expectEqualStrings("true,false,b,0", res.string.bytes);
}

test "what goes past the memory of a match is an error that script catches" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 50_000_000 });
    defer eng.deinit();
    const res = try eng.eval(
        \\const text = "a".repeat(4000000), sticky = /(?:a|b)*$/y;
        \\sticky.lastIndex = 1;
        \\let caught;
        \\try { sticky.test(text); } catch (e) { caught = e; }
        \\[caught instanceof RangeError, caught.message, sticky.lastIndex, /(?:a|b)*$/.test(text.slice(0, 1000))].join()
    );
    try testing.expectEqualStrings("true,Maximum call stack size exceeded,1,true", res.string.bytes);
}

test "a match cannot take more than what is left of the heap" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 5_000_000, .heap = .{ .max_heap_bytes = 4 * 1024 * 1024 } });
    defer eng.deinit();
    const long = "try { /^(?:a|b)*$/.test('a'.repeat(200000)); } catch (e) {} 1";
    try testing.expectError(error.HeapLimitExceeded, eng.eval(long));
    // It is given back at once.
    const res = try eng.eval("let n = 0; for (let i = 0; i < 100; i++) if (/^(?:a|b)*$/.test('a'.repeat(5000))) n++; String(n)");
    try testing.expectEqualStrings("100", res.string.bytes);
}

test "groups that a loop sets count as well" {
    var compiled = try regexp.compile(testing.allocator, "^(?:(a)|b)*$", "");
    defer compiled.deinit(testing.allocator);
    const text: [100]u8 = @splat('a');
    try testing.expectError(error.RegExpMemoryExceeded, regexp.exec(testing.allocator, &compiled, &text, 0, .{ .max_backtrack_bytes = 7000 }));
    const found = try regexp.exec(testing.allocator, &compiled, &text, 0, .{ .max_backtrack_bytes = 20_000 });
    try testing.expectEqual(100, found.?.end);
}

/// Never grows memory where it is, and knows the most that there was at one time.
const Moving = struct {
    held: usize = 0,
    most: usize = 0,

    const Alignment = std.mem.Alignment;

    fn allocator(self: *Moving) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = std.mem.Allocator.noResize, .remap = std.mem.Allocator.noRemap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Moving = @ptrCast(@alignCast(ctx));
        self.held += len;
        self.most = @max(self.most, self.held);
        return testing.allocator.rawAlloc(len, alignment, ret_addr);
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, ret_addr: usize) void {
        const self: *Moving = @ptrCast(@alignCast(ctx));
        self.held -= memory.len;
        testing.allocator.rawFree(memory, alignment, ret_addr);
    }
};

test "the memory of a match is limited also while it moves" {
    var compiled = try regexp.compile(testing.allocator, "^(?:(a)|b)*$", "");
    defer compiled.deinit(testing.allocator);
    const text: [50_000]u8 = @splat('a');
    var max: usize = 1 << 12;
    while (max <= 1 << 20) : (max += max / 7) {
        var moving: Moving = .{};
        try testing.expectError(error.RegExpMemoryExceeded, regexp.exec(moving.allocator(), &compiled, &text, 0, .{ .max_backtrack_bytes = max }));
        // The registers are not part of it.
        try testing.expect(moving.most <= max + 100 and moving.most > max / 2);
        try testing.expectEqual(0, moving.held);
    }
}

test "checking the syntax finds the errors that compiling does" {
    for ([_][2][]const u8{
        .{ "[z-a]", "" },                .{ "(", "" },                  .{ "a", "gg" },
        .{ "\\p{Nope}", "u" },           .{ "[\\p{sc=Nope}]", "u" },    .{ "\\p{Lu", "u" },
        .{ "[^\\q{ab}]", "v" },          .{ "[^\\p{RGI_Emoji}]", "v" }, .{ "\\P{RGI_Emoji}", "v" },
        .{ "[^\\q{ab}&&\\q{cd}]", "v" }, .{ "[a&&&b]", "v" },           .{ "[\\d-z]", "u" },
        .{ "(?<a>.)(?<a>.)", "" },       .{ "\\k<b>(?<a>.)", "" },      .{ "(?<\u{2022}>.)", "" },
        .{ "[(]", "v" },
    }) |case| {
        inline for (.{ check(case), compile(case) }) |result| testing.expect(result == error.InvalidPattern or result == error.InvalidFlags) catch |err| {
            std.debug.print("in: /{s}/{s}\n", .{ case[0], case[1] });
            return err;
        };
    }
    for ([_][2][]const u8{
        .{ "[a-z]\\d[^\\w]", "gi" },        .{ "[\\p{L}--[a-z]]", "iv" },     .{ "[^\\q{a|b}&&\\p{Lu}]", "v" },
        .{ "[^\\p{RGI_Emoji}&&\\d]", "v" }, .{ "\\p{RGI_Emoji}+", "v" },      .{ "\\P{scx=Grek}", "iu" },
        .{ "[]|[^]", "" },                  .{ "(?<a>.)|(?<a>.)\\k<a>", "" }, .{ "\\p{Lu}", "" },
    }) |case| {
        try check(case);
        try compile(case);
    }
}

fn check(case: [2][]const u8) regexp.CompileError!void {
    try regexp.checkSyntax(testing.allocator, case[0], case[1]);
}

fn compile(case: [2][]const u8) regexp.CompileError!void {
    var result = try regexp.compile(testing.allocator, case[0], case[1]);
    result.deinit(testing.allocator);
}

test "a literal takes a table only when it is reached" {
    const pattern = "\\p{L}\\P{Lu}[\\p{Lo}_]";
    var checking: testing.FailingAllocator = .init(testing.allocator, .{});
    try regexp.checkSyntax(checking.allocator(), pattern, "iu");
    var compiling: testing.FailingAllocator = .init(testing.allocator, .{});
    var result = try regexp.compile(compiling.allocator(), pattern, "iu");
    result.deinit(compiling.allocator());
    try testing.expect(checking.allocated_bytes < 8 * 1024 and compiling.allocated_bytes > 8 * checking.allocated_bytes);
}

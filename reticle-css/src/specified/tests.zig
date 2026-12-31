//! What Chrome 158.0.8127.107 reads back after it was set. The rows of the test data have tabs in
//! between: a property, the value that is set and the text that comes back, which is empty for an
//! invalid value; and in blocks.txt a style attribute and its `cssText`.

const std = @import("std");
const block = @import("css").block;
const testing = std.testing;

test "every property writes its values like Chrome" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var wrong: usize = 0;
    var count: usize = 0;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("testdata/values.txt"), '\n');
    while (lines.next()) |line| {
        defer _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        var fields = std.mem.splitScalar(u8, line, '\t');
        const name = fields.next().?;
        const value = fields.next().?;
        const expected = fields.next().?;
        count += 1;
        const items = try block.set(a, &.{}, name, value, false) orelse &.{};
        const got = try block.get(a, items, name);
        if (!std.mem.eql(u8, expected, got)) {
            std.debug.print("{s}: {s}\n  Chrome: {s}\n  here:   {s}\n", .{ name, value, expected, got });
            wrong += 1;
        }
        // The text means the same when it is set again.
        if (got.len > 0) {
            const again = try block.get(a, try block.set(a, &.{}, name, got, false) orelse &.{}, name);
            if (!std.mem.eql(u8, got, again)) {
                std.debug.print("{s}: {s} becomes {s}\n", .{ name, got, again });
                wrong += 1;
            }
        }
    }
    try testing.expect(count > 1000);
    try testing.expectEqual(0, wrong);
}

test "a block has the text that Chrome gives it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var wrong: usize = 0;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("testdata/blocks.txt"), '\n');
    while (lines.next()) |line| {
        defer _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        const tab = std.mem.findScalar(u8, line, '\t').?;
        const got = try block.serialize(a, try block.parse(a, line[0..tab]));
        if (!std.mem.eql(u8, line[tab + 1 ..], got)) {
            std.debug.print("{s}\n  Chrome: {s}\n  here:   {s}\n", .{ line[0..tab], line[tab + 1 ..], got });
            wrong += 1;
        }
    }
    try testing.expectEqual(0, wrong);
}

test "a block changes one property at a time" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // From, property, value and what it becomes, or null when nothing changes. All from Chrome.
    for ([_]struct { []const u8, []const u8, ?[]const u8, ?[]const u8 }{
        .{ "", "color", "red", "color: red;" },
        .{ "color: red", "COLOR", "Red", null },
        .{ "color: red", "color", "rot", null },
        .{ "color: red", "color", "blue !important", null },
        .{ "color: red; top: 1px", "color", "blue", "color: blue; top: 1px;" },
        .{ "color: red !important", "color", "red", "color: red;" },
        .{ "margin: 1px", "margin-top", "2px", "margin: 2px 1px 1px;" },
        .{ "margin-left: 1px; color: red", "margin", "2px", "margin: 2px; color: red;" },
        .{ "--a: 1", "--A", "2", "--a: 1; --A: 2;" },
        .{ "--a: 1", "--a", " 2 ", "--a: 2;" },
        .{ "", "--", "2", null },
        .{ "", "bogus", "2", null },
        .{ "color: red; top: 1px", "color", null, "top: 1px;" },
        .{ "color: red", "top", null, null },
        .{ "margin: 1px; color: red", "margin", null, "color: red;" },
        .{ "margin: 1px", "margin-top", null, "margin-right: 1px; margin-bottom: 1px; margin-left: 1px;" },
        .{ "margin: var(--m)", "margin-top", "1px", "margin-top: 1px; margin-right: ; margin-bottom: ; margin-left: ;" },
        .{ "margin: var(--m)", "margin-top", null, "margin-right: ; margin-bottom: ; margin-left: ;" },
        .{ "margin-left:1px;margin-inline-start:2px", "margin-left", "3px", "margin-inline-start: 2px; margin-left: 3px;" },
        .{ "margin-left:1px;margin-inline-start:2px;color:red", "margin-inline-start", "3px", "margin-left: 1px; margin-inline-start: 3px; color: red;" },
        .{ "margin-inline-start:2px;margin-left:1px;color:red", "margin-inline-start", "3px", "margin-left: 1px; color: red; margin-inline-start: 3px;" },
        .{ "margin-left:1px;margin-block-start:2px;color:red", "margin-left", "3px", "margin-block-start: 2px; color: red; margin-left: 3px;" },
        .{ "margin-left:1px;margin-inline-start:2px;color:red", "margin-left", "1px", "margin-inline-start: 2px; color: red; margin-left: 1px;" },
        .{ "margin-left:1px;padding-inline-start:2px;color:red", "margin-left", "3px", "margin-left: 3px; padding-inline-start: 2px; color: red;" },
        .{ "margin:1px;margin-inline-start:2px;color:red", "margin", "3px", "margin-inline-start: 2px; color: red; margin: 3px;" },
        .{ "margin:1px;margin-block:2px;color:red", "margin-left", "3px", "margin: 1px 1px 1px 3px; margin-block: 2px; color: red;" },
        .{ "width:1px;block-size:2px;color:red", "width", "3px", "block-size: 2px; color: red; width: 3px;" },
        .{ "border-left:1px solid;border-inline-style:dotted;color:red", "border-left-width", "3px", "border-left: 3px solid; border-inline-style: dotted; color: red;" },
        .{ "margin-inline-start:2px;margin-inline-end:4px;margin-left:1px", "margin-inline", "7px", "margin-left: 1px; margin-inline: 7px;" },
    }) |case| {
        const from, const name, const value, const expected = case;
        errdefer std.debug.print("{s} | {s}: {?s}\n", .{ from, name, value });
        const items = try block.parse(a, from);
        const changed = if (value) |v| try block.set(a, items, name, v, false) else try block.remove(a, items, name);
        if (expected == null) try testing.expectEqual(null, changed) else try testing.expectEqualStrings(expected.?, try block.serialize(a, changed.?));
        // A copy keeps nothing of the old memory.
        if (changed) |new| {
            const copied = try block.copy(testing.allocator, new);
            defer {
                var len: usize = 0;
                for (copied) |item| len += item.name.len + item.value.len + item.pending.len;
                testing.allocator.free(copied[0].name.ptr[0..len]);
                testing.allocator.free(copied);
            }
            for (new, copied) |old, own| {
                try testing.expect(old.name.ptr != own.name.ptr);
                try testing.expectEqualDeep(old, own);
            }
        }
    }
}

test "a shorthand of which a part is gone can still be said to the cascade" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const whole = try block.parse(a, "margin: var(--m); color: red");
    try testing.expect(!try block.needsEffective(a, whole));
    try testing.expectEqualStrings(try block.serialize(a, whole), try block.effective(a, whole));
    const removed = (try block.remove(a, whole, "margin-top")).?;
    try testing.expect(try block.needsEffective(a, removed));
    try testing.expectEqualStrings("margin: var(--m); margin-top: revert-layer; color: red;", try block.effective(a, removed));
    const set = (try block.set(a, whole, "margin-top", "1px", true)).?;
    try testing.expectEqualStrings("margin: var(--m); margin-top: 1px !important; color: red;", try block.effective(a, set));
}

test "a shorthand that something counts between is not one for the cascade" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const divided = (try block.set(a, try block.parse(a, "margin: 1px; margin-block: 2px"), "margin-top", "3px", false)).?;
    try testing.expectEqualStrings("margin: 3px 1px 1px; margin-block: 2px;", try block.serialize(a, divided));
    try testing.expect(try block.needsEffective(a, divided));
    try testing.expectEqualStrings("margin-right: 1px; margin-bottom: 1px; margin-left: 1px; margin-block: 2px; margin-top: 3px;", try block.effective(a, divided));
    try testing.expect(!try block.needsEffective(a, try block.parse(a, "margin: 1px; margin-block: 2px")));
}

test "no text takes long or breaks a block" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pieces = [_][]const u8{
        "(",     "[",         "{",        "calc(",  "var(--a,",  "min(1px,", "rgb(", "url(", "linear-gradient(red,", "/",
        "1px ",  "none,",     "a ",       "\\",     "\"",        "'",        "/*",   ";",    "!important",           "red,",
        "0 0 ,", "repeat(2,", "[a] 1px ", "1px / ", "blur(1px)", "-",        "\x00", "\xff", "color:red;",           "--a:b;",
    };
    for (pieces) |piece| for ([_][]const u8{
        "",           "background",          "font",      "grid-template-columns", "grid",          "transform", "filter",  "transition",
        "box-shadow", "animation",           "color",     "margin",                "--x",           "mask",      "content", "will-change",
        "width",      "grid-template-areas", "clip-path", "font-family",           "border-radius",
    }) |name| {
        defer _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        const text = try std.mem.concat(a, u8, &.{ name, if (name.len > 0) ":" else "", try repeated(a, piece, 3000) });
        const items = try block.parse(a, text);
        const written = try block.serialize(a, items);
        const again = try block.serialize(a, try block.parse(a, written));
        try testing.expectEqualStrings(written, again);
    };
}

fn repeated(a: std.mem.Allocator, piece: []const u8, count: usize) ![]u8 {
    const out = try a.alloc(u8, piece.len * count);
    for (0..count) |i| @memcpy(out[i * piece.len ..][0..piece.len], piece);
    return out;
}

test "a block without enough memory is an error and leaks nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var arena: std.heap.ArenaAllocator = .init(allocator);
            defer arena.deinit();
            const a = arena.allocator();
            const items = try block.parse(a, "border: 1px solid; background: url(a.png) red; --x: a b; margin: var(--x)");
            const changed = (try block.set(a, items, "font", "12px/2 serif", true)).?;
            const removed = (try block.remove(a, changed, "margin-left")).?;
            try testing.expect((try block.effective(a, removed)).len > 100);
        }
    }.run, .{});
}

test "all in a declaration block" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const items = try block.parse(a, "color: red; --x: 1; direction: rtl; ALL: initial");
    try testing.expectEqualStrings("initial", try block.get(a, items, "color"));
    try testing.expectEqualStrings("initial", try block.get(a, items, "all"));
    try testing.expectEqualStrings("initial", try block.get(a, items, "margin-inline-start"));
    try testing.expectEqualStrings("rtl", try block.get(a, items, "direction"));
    try testing.expectEqualStrings("--x: 1; direction: rtl; all: initial;", try block.serialize(a, items));
    try testing.expectEqualStrings("--x: 1; direction: rtl; all: initial;", try block.effective(a, items));
    try testing.expectEqualStrings("--x: 1; direction: rtl;", try block.serialize(a, (try block.remove(a, items, "all")).?));
    for ([_][]const u8{ "0", "", "initial 1", "var(x)" }) |value| {
        try testing.expectEqual(0, (try block.parse(a, try std.mem.concat(a, u8, &.{ "all:", value }))).len);
        try testing.expectEqual(null, try block.set(a, items, "all", value, false));
    }

    const set = (try block.set(a, try block.parse(a, "margin-left: 1px !important; color: red"), "all", "UNSET", true)).?;
    try testing.expectEqualStrings("all: unset !important;", try block.serialize(a, set));
    try testing.expect(block.isImportant(set, "all"));
    // With something else for one of them it can not be written, but means the same.
    const mixed = (try block.set(a, set, "color", "blue", false)).?;
    try testing.expectEqualStrings("", try block.get(a, mixed, "all"));
    const again = try block.parse(a, try block.effective(a, mixed));
    try testing.expectEqual(mixed.len, again.len);
    try testing.expectEqualStrings("blue", try block.get(a, again, "color"));
    try testing.expectEqualStrings("unset", try block.get(a, again, "width"));

    const pending = try block.parse(a, "all: var(--reset, initial)");
    try testing.expectEqualStrings("var(--reset, initial)", try block.get(a, pending, "all"));
    try testing.expectEqualStrings("", try block.get(a, pending, "color"));
    try testing.expectEqualStrings("all: var(--reset, initial);", try block.serialize(a, pending));
    const part = (try block.set(a, pending, "color", "blue", false)).?;
    try testing.expectEqualStrings("all: var(--reset, initial); color: blue;", try block.effective(a, part));
}

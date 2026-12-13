//! Ordinary script fixtures; no Test262 profile, patches or helper code.
const std = @import("std");
const vm = @import("vm.zig");

fn expectTrue(source: []const u8) !void {
    const state = try std.testing.allocator.create(vm.State);
    defer std.testing.allocator.destroy(state);
    state.* = .{};
    const value = try state.run(source, null);
    try std.testing.expect(value == .boolean and value.boolean);
}

test "UntaggedTemplate cooked text and delimiters keep source punctuation literal" {
    try expectTrue(
        \\const value = `{ // ) /* ] \` \${x} \\${3} $ }`;
        \\value === '{ // ) /* ] ` ${x} \\3 $ }' && `` === '' &&
        \\`\x41\u0042\u{43}\0A` === 'ABC\x00A';
    );
}

test "UntaggedTemplate raw CR and CRLF normalize but escapes and Unicode separators do not" {
    try expectTrue(
        "`a\rb\r\nc\nd\\re\\\r\nf\u{2028}g\u{2029}` === 'a\\nb\\nc\\nd\\ref\\u2028g\\u2029';",
    );
}

test "UntaggedTemplate canonical code units join across either seam" {
    try expectTrue(
        \\const bee = `\ud83d${'\udc1d'}`;
        \\const twin = `${'\ud83d'}\udc1d`;
        \\bee === '🐝' && twin === bee && bee.length === 2 && `\ud800${'!'}` === '\ud800!';
    );
}

test "UntaggedTemplate nested literals preserve objects, comments, and computed members" {
    try expectTrue(
        \\const k = 'id';
        \\const row = {id: '42'};
        \\const text = `${({tag:'x}'}).tag /* } */}(${`row:${row[`${k}`]}`})`;
        \\text === 'x}(row:42)' && `${text}`.slice(2) === '(row:42)';
    );
}

test "UntaggedTemplate conversion happens between substitutions with the string hint" {
    try expectTrue(
        \\let order = '';
        \\const label = {
        \\  toString() { order += 's'; return 'day'; },
        \\  valueOf() { order += 'v'; return 99; }
        \\};
        \\function next() { order += 'e'; return order; }
        \\const text = `${label}:${next()}:${label}`;
        \\order === 'ses' && text === 'day:se:day';
    );
}

test "UntaggedTemplate comma expressions, skipped branches, and ordinary primitive conversion" {
    try expectTrue(
        \\let calls = 0;
        \\function count() { calls++; return calls; }
        \\const unused = false && `${count()}`;
        \\const result = `${count(),count()}${true}${null}${undefined}${23n}`;
        \\!unused && calls === 2 && result === '2truenullundefined23';
    );
}

test "UntaggedTemplate loop and function replays restore each interpolation boundary" {
    try expectTrue(
        \\function format(i) { return `[${i}:${i + 1}]`; }
        \\let text = '';
        \\for (let i = 0; i < 3; i++) { text += `${format(i)}`; }
        \\text === '[0:1][1:2][2:3]';
    );
}

test "UntaggedTemplate substitutions are not capped by native call argument count" {
    try expectTrue(
        \\`${1}${2}${3}${4}${5}${6}${7}${8}${9}${10}${11}${12}` === '123456789101112';
    );
}

test "UntaggedTemplate parser DOM receives an interpolated lookup and attribute" {
    const Trace = struct {
        reads: usize = 0,
        writes: usize = 0,

        fn root(_: *anyopaque) ?u16 {
            return 0;
        }
        fn byId(ctx: *anyopaque, key: []const u8) ?u16 {
            const t: *@This() = @ptrCast(@alignCast(ctx));
            t.reads += 1;
            return if (std.mem.eql(u8, key, "row-3")) 7 else null;
        }
        fn byTag(_: *anyopaque, _: []const u8, _: u32) ?u16 {
            return null;
        }
        fn count(_: *anyopaque, _: []const u8) usize {
            return 0;
        }
        fn attribute(_: *anyopaque, node: u16, key: []const u8) anyerror!?[]const u8 {
            if (node != 7 or !std.mem.eql(u8, key, "id")) return error.UnexpectedAttribute;
            return "row-3";
        }
        fn set(ctx: *anyopaque, node: u16, key: []const u8, value: []const u8) anyerror!void {
            const t: *@This() = @ptrCast(@alignCast(ctx));
            if (node != 7 or !std.mem.eql(u8, key, "aria-label") or
                !std.mem.eql(u8, value, "Open row-3 (4)")) return error.UnexpectedAttribute;
            t.writes += 1;
        }
        fn noMutation(_: *anyopaque, _: u16) anyerror!void {
            return error.UnexpectedMutation;
        }
    };
    var trace: Trace = .{};
    const dom: vm.ParserDom = .{
        .ctx = &trace,
        .root = Trace.root,
        .by_id = Trace.byId,
        .by_tag = Trace.byTag,
        .count = Trace.count,
        .attribute = Trace.attribute,
        .set_attribute = Trace.set,
        .remove = Trace.noMutation,
        .append_to_document = Trace.noMutation,
    };
    const state = try std.testing.allocator.create(vm.State);
    defer std.testing.allocator.destroy(state);
    state.* = .{};
    _ = try state.run(
        \\const i = 3;
        \\const row = document.getElementById(`row-${i}`);
        \\row.setAttribute(`aria-${'label'}`, `Open ${row.id} (${i+1})`);
    , .{ .ctx = &trace, .parser_dom = dom });
    try std.testing.expectEqual(@as(usize, 1), trace.reads);
    try std.testing.expectEqual(@as(usize, 1), trace.writes);
}

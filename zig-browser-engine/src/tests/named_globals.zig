//! Elements with an `id` or a `name` as global variables.

const std = @import("std");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const open = recorded_mod.open;
const page = recorded_mod.page;
const recorded = @embedFile("named_globals.txt");
const replay = recorded_mod.replay;

test "elements are global variables as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "nothing that global variables of elements give is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "elements of the markup are global variables, also for functions that ran before" {
    var engine = try open(.{}, "<!doctype html><script>var get = () => typeof late; var seen = [get()]</script><p id=late></p><script>seen.push(get(), late.localName); late.id = 'x'; seen.push(get())</script>");
    defer engine.deinit();
    try expectJs(&engine, "seen.join()", "object,object,p,undefined");
    try expectJs(&engine, "x.setAttribute('id', 'late'); get() + typeof x", "objectundefined");
    try expectJs(&engine, "late.removeAttribute('id'); get()", "undefined");
}

test "elements of a document that came in pieces are global variables" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try engine.navigateHtmlStreamed("https://a.example/", &.{ "<p id=fir", "st></p><form name=second></form>" });
    try expectJs(&engine, "first.localName + second.localName + typeof third", "pformundefined");
}

test "a name that no element has costs no walk, and another counts as work" {
    var engine = try open(.{ .js = .{} }, "<!doctype html><body id=top><script>for (var i = 0; i < 2000; i++) document.body.appendChild(document.createElement('p')); var last = document.body.lastChild; last.id = 'last_one'; var rounds = 0</script></body>");
    defer engine.deinit();
    try expectJs(&engine, "for (var i = 0; i < 9000; i++) if (window.nothing) rounds++; String(rounds)", "0");
    try expectJs(&engine, "for (var i = 0; i < 9000; i++) if (last_one === last) rounds++; String(rounds)", "9000");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (var i = 0; i < 9000; i++) { last.setAttribute('title', i); last_one }"));
    try expectJs(&engine, "String(last_one === last)", "true");
}

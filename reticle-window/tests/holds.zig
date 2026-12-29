//! What a held button or key may still do when the page changes under it.
const std = @import("std");
const session_mod = @import("session");
const Fixture = @import("fixture.zig").Fixture;
const keys = session_mod.keys;
const testing = std.testing;

const style = "<style>button,a,input{display:block;width:200px;height:30px;background:#ccc}</style>";
/// "Keep file" turns into "Delete file" after 100 ms. `x` types nothing here,
/// but its listener changes the page as well.
const page = style ++
    \\<button id="b" type="button">Keep file</button><input id="q"><p id="other">0</p><script>
    \\var b = document.getElementById("b");
    \\["pointerdown", "mousedown", "pointerup", "mouseup", "click", "keydown", "keyup"].forEach(function (type) {
    \\  b.addEventListener(type, function (ev) { console.log(b.textContent + " " + type + (ev.repeat ? " again" : "")); });
    \\});
    \\document.addEventListener("keydown", function (ev) { if (ev.key === "x") document.getElementById("other").textContent += "x"; });
    \\setTimeout(function () { b.textContent = "Delete file"; }, 100);
    \\</script>
;
const files = [_]@import("server.zig").File{.{ .target = "/", .bytes = page }};

const space: keys.Key = .{ .vk = ' ', .character = .fromUtf16(' ') };
const enter: keys.Key = .{ .vk = 13 };
const letter: keys.Key = .{ .vk = 'X', .character = .fromUtf16('x') };

fn nudge(press: keys.Press) keys.Event {
    return .{ .move = .{ .at = .{ .x = press.at.x + 1, .y = press.at.y } } };
}

test "a release does nothing on a page that changed under the button, whatever came in between" {
    const between = [_][]const keys.Event{
        &.{},
        &.{.{ .move = .{ .at = .{ .x = 9, .y = 9 } } }},
        &.{ .{ .move = .{ .at = .{ .x = 9, .y = 9 } } }, .{ .move = .{ .at = .{ .x = 10, .y = 9 } } } },
        &.{.{ .wheel = .{ .at = .{ .x = 9, .y = 9 }, .notches = -1 } }},
        &.{ .{ .key_down = letter }, .{ .key_up = letter } },
        &.{ .{ .pointer_down = .{ .button = .right, .at = .{ .x = 300, .y = 300 } } }, .{ .pointer_up = .{ .button = .right, .at = .{ .x = 300, .y = 300 } } } },
    };
    for (between, 0..) |events, case| {
        errdefer std.debug.print("case {d}\n", .{case});
        var fixture: Fixture = try .serve(&files, "/");
        defer fixture.close();
        const press = try fixture.press("b");
        try fixture.now(.{ .pointer_down = press });
        try fixture.expectConsole("Keep file pointerdown\nKeep file mousedown\n");
        try fixture.pass(100);
        for (events) |event| try fixture.now(event);
        fixture.session.engine.clearConsole();
        try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .pointer_up = press });
        try fixture.expectConsole("");
        // It is forgotten, and a new press works.
        try fixture.expect("not_pressed", try fixture.session.stamp(), .{ .pointer_up = press });
        try fixture.click("b");
        try fixture.expectConsole("Delete file pointerdown\nDelete file mousedown\nDelete file pointerup\nDelete file mouseup\nDelete file click\n");
    }
}

test "Space does nothing on a page that changed while it was held, whatever came in between" {
    const between = [_][]const keys.Event{
        &.{},
        &.{.{ .move = .{ .at = .{ .x = 400, .y = 300 } } }},
        &.{ .{ .key_down = letter }, .{ .key_up = letter } },
        &.{ .{ .key_down = .{ .vk = 0x10 } }, .{ .move = .{ .at = .{ .x = 9, .y = 9 } } }, .{ .key_up = .{ .vk = 0x10 } } },
    };
    for (between, 0..) |events, case| {
        errdefer std.debug.print("case {d}\n", .{case});
        var fixture: Fixture = try .serve(&files, "/");
        defer fixture.close();
        try fixture.tap(9, "", .{});
        try fixture.focused("b");
        fixture.session.engine.clearConsole();
        try fixture.now(.{ .key_down = space });
        try fixture.now(.{ .text = space.character });
        try fixture.expectConsole("Keep file keydown\n");
        try fixture.pass(100);
        for (events) |event| try fixture.now(event);
        fixture.session.engine.clearConsole();
        try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_up = space });
        try fixture.expectConsole("");
        try fixture.tap(' ', " ", .{});
        try fixture.expectConsole("Delete file keydown\nDelete file keyup\nDelete file click\n");
    }
}

test "a held key does not repeat onto a page that changed under it" {
    for ([_]keys.Key{ space, enter }) |key| {
        errdefer std.debug.print("key {d}\n", .{key.vk});
        var fixture: Fixture = try .serve(&files, "/");
        defer fixture.close();
        try fixture.tap(9, "", .{});
        try fixture.now(.{ .key_down = key });
        try fixture.now(.{ .key_down = key });
        try fixture.pass(100);
        fixture.session.engine.clearConsole();
        for (0..2) |_| {
            try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_down = key });
            if (key.vk == ' ') try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .text = key.character });
        }
        try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_up = key });
        try fixture.expectConsole("");
    }
}

test "repeats of a key whose press was refused are refused too" {
    for ([_]keys.Key{ space, enter }) |key| {
        errdefer std.debug.print("key {d}\n", .{key.vk});
        var fixture: Fixture = try .serve(&files, "/");
        defer fixture.close();
        try fixture.tap(9, "", .{});
        fixture.session.engine.clearConsole();
        const seen = try fixture.session.stamp();
        try fixture.pass(100);
        // Pressed for "Keep file", and still down when "Delete file" is on screen.
        try fixture.expect("stale_frame", seen, .{ .key_down = key });
        try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_down = key });
        try fixture.expect("not_pressed", try fixture.session.stamp(), .{ .key_up = key });
        try fixture.expectConsole("");
        try fixture.now(.{ .key_down = key });
    }
}

test "Space and Enter on a control do not follow a change that another key made" {
    var fixture: Fixture = try .serve(&files, "/");
    defer fixture.close();
    try fixture.tap(9, "", .{});
    try fixture.now(.{ .key_down = space });
    try fixture.now(.{ .key_down = letter });
    try fixture.now(.{ .key_up = letter });
    fixture.session.engine.clearConsole();
    try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_up = space });
    try fixture.expectConsole("");
    try fixture.now(.{ .key_down = enter });
    try fixture.now(.{ .key_down = letter });
    try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_down = enter });
}

test "keys that overlap in fast typing are all released" {
    var fixture: Fixture = try .serve(&files, "/");
    defer fixture.close();
    try fixture.click("q");
    const shift: keys.Key = .{ .vk = 0x10 };
    const typed = [_]keys.Key{ space, letter, .{ .vk = 'A', .character = .fromUtf16('A') } };
    try fixture.now(.{ .key_down = shift });
    for (typed) |key| {
        try fixture.now(.{ .key_down = key });
        try fixture.now(.{ .text = key.character });
    }
    for (typed) |key| try fixture.now(.{ .key_up = key });
    try fixture.now(.{ .key_up = shift });
    const doc = fixture.session.engine.dom();
    try testing.expectEqualStrings(" xA", doc.get(doc.getElementById("q").?).?.form_state.value.?);
}

test "a gesture follows the changes it makes itself" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = style ++
        \\<button id="b" type="button">0</button><script>
        \\var b = document.getElementById("b");
        \\["pointerdown", "pointermove", "keydown"].forEach(function (type) { b.addEventListener(type, function () { b.textContent += " " + type; }); });
        \\b.addEventListener("click", function () { console.log(b.textContent); });
        \\</script>
    }}, "/");
    defer fixture.close();
    const press = try fixture.press("b");
    const seen = try fixture.session.stamp();
    try fixture.expect(null, seen, .{ .pointer_down = press });
    // Made before the changed frame was on screen, and after.
    try fixture.expect(null, seen, nudge(press));
    try fixture.now(nudge(press));
    try fixture.expect(null, seen, .{ .pointer_up = press });
    try fixture.expectConsole("0 pointerdown pointermove pointermove\n");
    try fixture.now(.{ .key_down = space });
    try fixture.now(.{ .key_down = space });
    try fixture.now(.{ .key_up = space });
    try fixture.expectConsole("0 pointerdown pointermove pointermove keydown keydown\n");
}

test "a held button lets no move through from a frame that somebody else replaced" {
    var fixture: Fixture = try .serve(&files, "/");
    defer fixture.close();
    const press = try fixture.press("b");
    const seen = try fixture.session.stamp();
    try fixture.expect(null, seen, .{ .pointer_down = press });
    try fixture.expect(null, seen, nudge(press));
    try fixture.pass(100);
    try fixture.expect("stale_frame", seen, nudge(press));
}

test "a page that changed under a button is not told that the button is down" {
    var fixture: Fixture = try .serve(&.{.{ .target = "/", .bytes = style ++
        \\<button id="b" type="button">Keep</button><script>
        \\var b = document.getElementById("b");
        \\b.addEventListener("pointermove", function (ev) { console.log(b.textContent + " " + ev.buttons); });
        \\setTimeout(function () { b.textContent = "Delete"; }, 100);
        \\</script>
    }}, "/");
    defer fixture.close();
    const press = try fixture.press("b");
    try fixture.now(.{ .pointer_down = press });
    try fixture.now(nudge(press));
    try fixture.pass(100);
    try fixture.now(nudge(press));
    try fixture.expectConsole("Keep 1\nDelete 0\n");
}

test "a press does nothing on the page that it opened itself" {
    const next = "<style>button{display:block;width:200px;height:30px;background:#ccc}</style><button id=\"b\" type=\"button\">Next</button><script>" ++
        "var b = document.getElementById('b'); ['pointerup', 'mouseup', 'click', 'keydown'].forEach(function (type) { b.addEventListener(type, function () { console.log(type); }); });</script>";
    const start = style ++ "<button id=\"b\" type=\"button\">Start</button><script>" ++
        "var b = document.getElementById('b'); ['pointerdown', 'keydown'].forEach(function (type) { b.addEventListener(type, function (ev) { if (ev.key !== 'Tab') location.href = '/next#b'; }); });</script>";
    const two = [_]@import("server.zig").File{ .{ .target = "/", .bytes = start }, .{ .target = "/next", .bytes = next } };
    {
        var fixture: Fixture = try .serve(&two, "/");
        defer fixture.close();
        const press = try fixture.press("b");
        try fixture.now(.{ .pointer_down = press });
        try fixture.arrive();
        try fixture.expectPath("/next#b");
        try fixture.now(nudge(press));
        try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .pointer_up = press });
        try fixture.expectConsole("");
    }
    var fixture: Fixture = try .serve(&two, "/");
    defer fixture.close();
    try fixture.tap(9, "", .{});
    try fixture.focused("b");
    try fixture.now(.{ .key_down = space });
    try fixture.arrive();
    try fixture.expectPath("/next#b");
    try fixture.focused("b");
    try fixture.expect("stale_frame", try fixture.session.stamp(), .{ .key_down = space });
    fixture.session.engine.clearConsole();
    _ = try fixture.session.window(try fixture.session.stamp(), .{ .key_up = space });
    try fixture.expectConsole("");
}

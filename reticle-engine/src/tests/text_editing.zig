//! Editing in text fields step by step, against what Chrome for Testing 158 did with the same input.
//! `text_editing.txt` and `control_editing.txt`, which is about the types of `input` that are more than
//! text, have one page after the other, each with its steps:
//!   step|value, when it is another one|selection start, end and direction|events
//! `kd`, `kp` and `ku` are key events, `sc` is `selectionchange`, `bi` and `in` are `beforeinput`
//! and `input`. `!` after an event says that it cannot be cancelled, and before a name that the
//! step threw that error. `away` says that the field does not have the focus.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const Way = input_support_mod.Way;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const page_url = input_support_mod.page_url;

const recorded = @embedFile("text_editing.txt") ++ @embedFile("control_editing.txt");

const style = "<!doctype html><html><head><style>body{margin:0}input,textarea{position:absolute;left:20px;top:20px;font:16px monospace;border:0;padding:0;margin:0}</style></head><body>";
const recorder =
    \\<script>
    \\var L = [], f = document.getElementById("f");
    \\var e = document.getElementById("e"), g = document.getElementById("g"), h = document.getElementById("h");
    \\var short = { keydown: "kd", keypress: "kp", keyup: "ku", selectionchange: "sc", beforeinput: "bi", input: "in" };
    \\["keydown", "keypress", "beforeinput", "input", "select", "selectionchange", "copy", "cut", "paste", "change", "keyup", "search"].forEach(function (type) {
    \\  document.addEventListener(type, function (e) {
    \\    var at = e.target === document ? "doc" : "#" + (e.target.id || e.target.tagName);
    \\    L.push((short[type] || type) + (e.inputType ? ":" + e.inputType + ":" + JSON.stringify(e.data) : "") + (at === "#f" ? "" : "@" + at) + (e.cancelable ? "" : "!"));
    \\  }, true);
    \\});
    \\function state() {
    \\  var text = JSON.stringify(f.value) + "|" + f.selectionStart + "," + f.selectionEnd + "," + (f.selectionDirection || "-")[0] + (document.activeElement === f ? "" : " away") + "|" + L.join(" ");
    \\  L = [];
    \\  return text;
    \\}
    \\</script>
;

fn takeState(engine: *BrowserEngine) ![]u8 {
    const val = try engine.evalJs("state()");
    return testing.allocator.dupe(u8, val.string.bytes);
}

fn runScript(engine: *BrowserEngine, source: []const u8) !void {
    const code = try std.fmt.allocPrint(testing.allocator, "try {{ {s} }} catch (e) {{ L.push('!' + e.name); }}", .{source});
    defer testing.allocator.free(code);
    _ = try engine.evalJs(code);
}

fn point(text: []const u8) ![3]f32 {
    var out: [3]f32 = @splat(0);
    var parts = std.mem.splitScalar(u8, text, ',');
    for (&out) |*number| number.* = try std.fmt.parseFloat(f32, parts.next() orelse break);
    return out;
}

fn once(engine: *BrowserEngine, in: engine_mod.input.MouseInput) !void {
    _ = try engine.dispatchMouseInput(in, .human);
}

fn mouse(engine: *BrowserEngine, name: []const u8, at: [3]f32) !void {
    const Name = enum { down, move, up, click, dbl, tri };
    const modifiers: engine_mod.input.Modifiers = .{ .shift = at[2] == 8 };
    const one: engine_mod.input.MouseInput = .{ .kind = .pressed, .x = at[0], .y = at[1], .modifiers = modifiers };
    var in = one;
    const count: u32 = switch (std.meta.stringToEnum(Name, name).?) {
        .down => return once(engine, in),
        .move => {
            in.kind = .moved;
            in.buttons = 1;
            return once(engine, in);
        },
        .up => {
            in.kind = .released;
            return once(engine, in);
        },
        .click => 1,
        .dbl => 2,
        .tri => 3,
    };
    for (1..count + 1) |n| for ([_]@TypeOf(in.kind){ .pressed, .released }) |kind| {
        in.kind = kind;
        in.click_count = @intCast(n);
        try once(engine, in);
    };
}

fn perform(engine: *BrowserEngine, origin: engine_mod.input.Origin, step: []const u8) !void {
    if (std.mem.startsWith(u8, step, "js:")) return runScript(engine, step[3..]);
    if (std.mem.startsWith(u8, step, "text:")) {
        _ = try engine.insertText(step[5..]);
        return;
    }
    if (std.mem.indexOfScalar(u8, step, '@')) |at| return mouse(engine, step[0..at], try point(step[at + 1 ..]));
    var down = engine_mod.input.keyDownFor(step) orelse return error.UnknownKey;
    _ = try engine.dispatchKeyInput(down, origin);
    down.kind = .key_up;
    down.text = "";
    _ = try engine.dispatchKeyInput(down, origin);
}

test "text fields are edited as in Chrome, by people and agents" {
    var failures: usize = 0;
    for ([_]engine_mod.input.Origin{ .human, .agent }) |origin| {
        var engine = try initEngine();
        defer engine.deinit();
        var name: []const u8 = "";
        var value: []u8 = try testing.allocator.dupe(u8, "");
        defer testing.allocator.free(value);
        var steps: usize = 0;
        var lines = std.mem.tokenizeScalar(u8, recorded, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "## ")) {
                const bar = std.mem.indexOfScalar(u8, line, '|').?;
                name = line[3..bar];
                const html = try std.mem.concat(testing.allocator, u8, &.{ style, line[bar + 1 ..], recorder, "</body></html>" });
                defer testing.allocator.free(html);
                try engine.navigateHtml(page_url, html);
                testing.allocator.free(value);
                value = &.{};
                continue;
            }
            const bar = std.mem.indexOfScalar(u8, line, '|').?;
            const step = line[0..bar];
            if (!std.mem.eql(u8, step, "start")) try perform(&engine, origin, step);
            const now = try takeState(&engine);
            defer testing.allocator.free(now);
            const text = std.mem.indexOfScalar(u8, now, '|').?;
            const shown = if (std.mem.eql(u8, now[0..text], value)) now[text..] else now;
            if (!std.mem.eql(u8, line[bar + 1 ..], shown)) {
                std.debug.print("{t}, {s}, {s}\n  Chrome {s}\n  engine {s}\n", .{ origin, name, step, line[bar + 1 ..], now });
                failures += 1;
            }
            testing.allocator.free(value);
            value = &.{};
            value = try testing.allocator.dupe(u8, now[0..text]);
            steps += 1;
        }
        try testing.expect(steps > 400);
    }
    try testing.expectEqual(@as(usize, 0), failures);
}

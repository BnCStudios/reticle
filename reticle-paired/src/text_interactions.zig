//! Interactions that edit text: the caret, selections, the clipboard and undo. Each page logs the
//! value and the selection after every key and button. The `input-text-visible-` pages also compare
//! glyphs.

const std = @import("std");
const interactions = @import("interactions.zig");

const Act = interactions.Act;
const Interaction = interactions.Interaction;
const Point = interactions.Point;
const Step = interactions.Step;
const click = interactions.click;
const field = interactions.field;
const go = interactions.go;
const page = interactions.page;
const press = interactions.press;
const row1 = interactions.row1;
const row1_end = interactions.row1_end;
const row2 = interactions.row2;
const style1 = interactions.style1;
const typing = interactions.typing;

/// The first pixels of the first row, where the text starts whatever the font.
pub const row1_start: Point = .{ 20, 35 };

fn typed(comptime text: []const u8) [text.len * 2]Step {
    var out: [text.len * 2]Step = undefined;
    for (text, 0..) |c, i| out[i * 2 ..][0..2].* = interactions.key(switch (c) {
        '\n' => "Enter",
        ' ' => "Space",
        else => &.{c},
    }, false);
    return out;
}

const named = [_]struct { []const u8, u8 }{
    .{ "Backspace", 8 },
    .{ "End", 35 },
    .{ "Home", 36 },
    .{ "ArrowLeft", 37 },
    .{ "ArrowUp", 38 },
    .{ "ArrowRight", 39 },
    .{ "ArrowDown", 40 },
    .{ "Delete", 46 },
};

/// One key with the modifiers before it, as in "Control+Shift+ArrowLeft".
fn chord(comptime name: []const u8) [2]Step {
    @setEvalBranchQuota(20_000);
    if (name.len == 1) return typed(name);
    comptime var modifiers: u8 = 0;
    comptime var key: []const u8 = name;
    inline while (comptime std.mem.indexOfScalar(u8, key, '+')) |end| {
        modifiers |= if (std.mem.eql(u8, key[0..end], "Control")) 2 else if (std.mem.eql(u8, key[0..end], "Shift")) 8 else @compileError(name);
        key = key[end + 1 ..];
    }
    const code: u8 = if (key.len == 1) std.ascii.toUpper(key[0]) else for (named) |entry| {
        if (std.mem.eql(u8, entry[0], key)) break entry[1];
    } else @compileError("no key for " ++ key);
    var down: interactions.Key = .{
        .type = "rawKeyDown",
        .key = key,
        .code = if (key.len == 1) "Key" ++ [_]u8{code} else key,
        .windowsVirtualKeyCode = code,
        .modifiers = modifiers,
    };
    const pressed: Step = .{ .input = .{ .key = down } };
    down.type = "keyUp";
    return .{ pressed, .{ .input = .{ .key = down } } };
}

pub fn chords(comptime names: []const []const u8) [names.len * 2]Step {
    var out: [names.len * 2]Step = undefined;
    for (names, 0..) |name, i| out[i * 2 ..][0..2].* = chord(name);
    return out;
}

/// The same keys for an agent, on the field.
fn presses(comptime names: []const []const u8) [names.len]Act {
    var out: [names.len]Act = undefined;
    for (names, 0..) |name, i| out[i] = press("name", name);
    return out;
}

fn button(comptime kind: []const u8, comptime at: Point, comptime count: u8, comptime held: bool) Step {
    return .{ .input = .{ .mouse = .{
        .type = kind,
        .x = at[0],
        .y = at[1],
        .button = "left",
        .buttons = @intFromBool(held),
        .clickCount = count,
    } } };
}

fn clicks(comptime at: Point, comptime count: u8) [count * 2]Step {
    var out: [count * 2]Step = undefined;
    for (0..count) |i| {
        out[i * 2] = button("mousePressed", at, i + 1, true);
        out[i * 2 + 1] = button("mouseReleased", at, i + 1, false);
    }
    return out;
}

/// Also logs edits, the clipboard, and the field after every key and button.
pub const watch =
    \\function line(text) { sessionStorage.setItem("log", sessionStorage.getItem("log") + "  " + text + "\n"); }
    \\function state() { var f = el("name"); line(JSON.stringify(f.value) + " " + f.selectionStart + "-" + f.selectionEnd + " " + f.selectionDirection); }
    \\["beforeinput", "input"].forEach(function (type) { document.addEventListener(type, function (e) { line(e.inputType + " " + JSON.stringify(e.data)); state(); }); });
    \\["copy", "cut", "paste", "select"].forEach(function (type) { document.addEventListener(type, function (e) { note(e); state(); }); });
    \\document.addEventListener("keyup", state);
    \\
;

/// A click between characters is not at the same place in every font, so only pages where the mouse
/// goes to the ends of the text log where it put the caret.
const watch_mouse = watch ++
    \\document.addEventListener("mouseup", state);
    \\
;

pub fn textarea(comptime text: []const u8) []const u8 {
    return "<textarea id=\"name\" style=\"" ++ style1 ++ "\">" ++ text ++ "</textarea>";
}

/// Puts the caret into the field and presses the keys, as a person and as an agent.
pub fn keysOn(comptime id: []const u8, comptime body: []const u8, comptime script: []const u8, comptime names: []const []const u8) Interaction {
    return .{
        .id = id,
        .html = page(body, watch ++ script),
        .steps = &(click(row1) ++ chords(names)),
        .form = true,
        .agent = &([_]Act{.{ .id = "name", .action = .click }} ++ presses(names)),
    };
}

fn keys(comptime id: []const u8, comptime body: []const u8, comptime script: []const u8, comptime names: []const []const u8) Interaction {
    return keysOn("input-text-" ++ id, body, script, names);
}

const visible = "<style>#name { color: rgb(255, 255, 255); font: 14px/18px sans-serif; }</style>";
/// Controls do not take over the font of the page.
const page_font = "<style>body { font: italic bold 20px/40px serif; text-align: right; } #name { color: rgb(255, 255, 255); }</style>";
const one_click = "an agent clicks once and does not drag";

fn byMouse(comptime id: []const u8, comptime body: []const u8, comptime steps: []const Step) Interaction {
    return .{ .id = "input-text-" ++ id, .html = page(body, watch_mouse), .steps = steps, .form = true, .no_agent = one_click };
}

pub const all = [_]Interaction{
    .{
        .id = "input-text-caret",
        .html = page(field(""), watch),
        .steps = &(click(row1) ++ typed("one two") ++ chords(&.{ "ArrowLeft", "ArrowLeft" }) ++ typed("x") ++ chord("Home") ++ typed("y") ++
            chord("Control+ArrowRight") ++ typed("z") ++ chord("End") ++ typed("w") ++ chord("Control+ArrowLeft") ++ typed("v") ++ chord("ArrowUp") ++ chord("ArrowRight") ++ typed("u")),
        .form = true,
        .agent = &([_]Act{typing("name", "one two")} ++ presses(&.{ "ArrowLeft", "ArrowLeft", "x", "Home", "y", "Control+ArrowRight", "z", "End", "w", "Control+ArrowLeft", "v", "ArrowUp", "ArrowRight", "u" })),
    },
    keys("shift-selection", field(" value=\"abc def ghi\""), "", &.{
        "End",       "Shift+ArrowLeft", "Shift+ArrowLeft",          "Backspace",       "Control+Shift+ArrowLeft", "Shift+ArrowRight", "ArrowLeft",
        "Shift+End", "Shift+Home",      "Control+Shift+ArrowRight", "Shift+ArrowLeft", "Delete",                  "Shift+End",        "ArrowRight",
    }),
    keys("word-delete", field(" value=\"one two, three  it's 3.14\""), "", &.{ "Home", "Control+Delete", "Control+Delete", "End", "Control+Backspace", "Control+Backspace", "Control+Backspace", "ArrowLeft", "Control+Delete" }),
    keys("undo", field(""), "", &.{ "a", "b", "Backspace", "c", "ArrowLeft", "d", "Control+z", "Control+z", "Control+z", "Control+z", "Control+Shift+Z", "Control+y", "e", "Control+y" }),
    keys("clipboard", field(" value=\"hello\""), "", &.{ "End", "Control+c", "Home", "Shift+ArrowRight", "Shift+ArrowRight", "Control+c", "End", "Control+v", "Shift+Home", "Control+x", "Control+x", "Control+v", "Control+v", "Control+z" }),
    keys("clipboard-own-text", field(" value=\"hello\""),
        \\el("name").addEventListener("copy", function (e) { e.clipboardData.setData("text/plain", "mine"); e.preventDefault(); });
        \\el("name").addEventListener("paste", function (e) { line(JSON.stringify(e.clipboardData.getData("text/plain"))); });
    , &.{ "Control+a", "Control+c", "ArrowRight", "Control+v" }),
    keys("clipboard-prevented", field(" value=\"hello\""),
        \\["cut", "paste"].forEach(function (type) { el("name").addEventListener(type, function (e) { e.preventDefault(); }); });
    , &.{ "Control+a", "Control+x", "Control+v", "End" }),
    keys("password", field(" type=\"password\" value=\"ab cd\""), "", &.{ "Home", "Control+ArrowRight", "Control+a", "Control+c", "Control+x", "ArrowLeft", "Shift+Control+ArrowRight", "Backspace" }),
    keys("readonly", field(" readonly value=\"ab cd\""), "", &.{ "Home", "ArrowRight", "Shift+ArrowRight", "Control+x", "Control+v", "Control+Backspace", "Delete", "x", "End" }),
    keys("characters", field(" value=\"a\u{1f468}\u{200d}\u{1f469}\u{200d}\u{1f467}b\u{1f1eb}\u{1f1f7}\u{1f1e9}\u{1f1ea}e\u{301}\""), "", &.{ "Home", "ArrowRight", "ArrowRight", "ArrowRight", "ArrowRight", "ArrowRight", "ArrowRight", "ArrowLeft", "Backspace", "End", "Backspace", "Home", "ArrowRight", "Delete", "Delete" }),
    keys("beforeinput-prevented", field(" value=\"one two\""),
        \\el("name").addEventListener("beforeinput", function (e) { if (e.inputType !== "insertText") e.preventDefault(); });
    , &.{ "End", "x", "Control+Backspace", "Backspace", "Control+z", "Shift+ArrowLeft", "Control+x", "ArrowRight" }),
    keys("maxlength", field(" maxlength=\"5\" value=\"abc\""), "", &.{ "End", "d", "e", "f", "Shift+ArrowLeft", "Shift+ArrowLeft", "g", "h", "i" }),
    keys("textarea-lines", textarea("aa\naaaa\n\na"), "", &.{
        "Control+Home", "End",       "ArrowDown",       "ArrowDown", "ArrowDown", "ArrowUp",   "ArrowUp",     "ArrowUp",   "ArrowUp",
        "ArrowDown",    "ArrowLeft", "Shift+ArrowDown", "Delete",    "Home",      "Backspace", "Control+End", "ArrowDown", "Shift+ArrowUp",
        "Shift+Home",   "x",
    }),
    .{
        .id = "input-text-textarea-break",
        .html = page(textarea("abcd"), watch),
        .steps = &(click(row1) ++ chords(&.{ "Home", "ArrowRight" }) ++ typed("\n1\n") ++ chords(&.{ "Backspace", "Backspace", "Backspace", "Control+z", "Control+z" })),
        .form = true,
        .agent = &([_]Act{.{ .id = "name", .action = .click }} ++ presses(&.{ "Home", "ArrowRight", "Enter", "1", "Enter", "Backspace", "Backspace", "Backspace", "Control+z", "Control+z" })),
    },
    .{
        .id = "input-text-select-paint",
        .html = page("<style>#name { line-height: 30px; }</style>" ++ field(" value=\"" ++ @as([100]u8, @splat(' ')) ++ "\""), watch),
        .steps = &(click(row1) ++ chord("Control+a")),
        .form = true,
        .agent = &([_]Act{ .{ .id = "name", .action = .click }, press("name", "Control+a") }),
    },
    .{
        .id = "input-text-selection-api",
        .html = page(field(" value=\"hello\"") ++ go, watch ++
            \\el("name").addEventListener("selectionchange", function (e) { note(e); state(); });
            \\function attempt(run) { try { run(); state(); } catch (e) { line(e.name); } }
            \\el("go").addEventListener("click", function () {
            \\  var f = el("name");
            \\  attempt(function () { f.setSelectionRange(1, 3, "backward"); });
            \\  attempt(function () { f.selectionStart = 2; });
            \\  attempt(function () { f.selectionEnd = 1; });
            \\  attempt(function () { f.setSelectionRange(-1, 2); });
            \\  attempt(function () { f.setSelectionRange(1, 4); });
            \\  attempt(function () { f.setRangeText("XYZ", 2, 3); });
            \\  attempt(function () { f.setRangeText("q", 0, 1, "end"); });
            \\  attempt(function () { f.setRangeText("r", 0, 99, "select"); });
            \\  attempt(function () { f.setRangeText("s", 1, 0); });
            \\  attempt(function () { f.value = "42"; });
            \\  attempt(function () { f.setAttribute("type", "number"); f.setSelectionRange(0, 1); });
            \\});
        ),
        .steps = &click(row2),
        .form = true,
        .agent = &.{.{ .id = "go", .action = .click }},
    },
    keys("split-pair", field(" value=\"\u{1f600}ab\""),
        \\el("name").addEventListener("click", function () { el("name").setSelectionRange(1, 3); });
    , &.{ "x", "Backspace" }),
    keys("visible-default", page_font ++ field(" value=\"Default\""), "", &.{ "End", "x" }),
    keys("visible-default-lines", page_font ++ textarea("Default"), "", &.{ "End", "x" }),
    keys("visible-selection", visible ++ field(" value=\"Waving 12\""), "", &.{ "End", "Shift+ArrowLeft", "Shift+ArrowLeft", "Shift+ArrowLeft", "Shift+ArrowLeft" }),
    keys("visible-scrolled", visible ++ "<style>#name { font-size: 16px; }</style>" ++ field(" value=\"A field shows its end here\""), "", &.{ "End", "Backspace" }),
    keys("visible-lines", visible ++ textarea("The office of A\tb is far"), "", &.{ "Control+Home", "ArrowDown", "Shift+ArrowDown" }),
    byMouse("double-click", field(" value=\"alpha\""), &(clicks(row1_start, 2) ++ typed("x"))),
    byMouse("double-click-end", field(" value=\"up it.\""), &(clicks(row1_end, 2) ++ typed("x"))),
    byMouse("triple-click", field(" value=\"up it\""), &(clicks(row1_start, 3) ++ typed("x"))),
    byMouse("drag", field(" value=\"up it\""), &([_]Step{ button("mousePressed", row1_start, 1, true), button("mouseMoved", row1, 0, true), button("mouseMoved", row1_end, 0, true), button("mouseReleased", row1_end, 1, false) } ++ typed("x"))),
    byMouse("drag-outside", field(" value=\"up it\"") ++ go, &([_]Step{ button("mousePressed", row1_start, 1, true), button("mouseMoved", .{ 97, 75 }, 0, true), button("mouseReleased", .{ 97, 75 }, 1, false) } ++ typed("x"))),
    byMouse("click-selected", field(" value=\"up it\""), &(clicks(row1_start, 3) ++ clicks(row1_end, 1) ++ clicks(row1_start, 1) ++ typed("x"))),
};

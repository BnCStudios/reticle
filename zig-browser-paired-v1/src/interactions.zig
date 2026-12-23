//! Authored interaction pages, the input each one receives and the document it
//! must end on. Controls have fixed positions, so both browsers get the same
//! coordinates. Text and carets are transparent, so fonts and caret blinking
//! cannot influence the pixel comparison.

const std = @import("std");
const judge = @import("judge.zig");

/// Never resolved: both browsers are handed the documents by the runner.
pub const origin = "https://paired.example";

pub const Mouse = struct {
    type: []const u8,
    x: f64,
    y: f64,
    button: []const u8 = "none",
    buttons: u8 = 0,
    clickCount: u8 = 0,
    deltaX: ?f64 = null,
    deltaY: ?f64 = null,
};

pub const Key = struct {
    type: []const u8,
    key: []const u8,
    code: []const u8,
    text: ?[]const u8 = null,
    windowsVirtualKeyCode: u8,
    modifiers: u8 = 0,
};

pub const Step = struct {
    input: union(enum) { mouse: Mouse, key: Key },
    /// The input leaves the page, so the next one waits for `Interaction.lands`.
    leaves: bool = false,
};

/// The same task for the engine's agent actions.
pub const Act = struct {
    id: []const u8,
    action: union(enum) { click, type: []const u8, press: []const u8 },
};

pub const Interaction = struct {
    id: []const u8,
    html: []const u8,
    steps: []const Step,
    /// Path, query and fragment of the final document, when it is another one.
    lands: ?[]const u8 = null,
    /// True in the page once everything the input started has finished.
    done: []const u8 = "true",
    /// The final document has form controls.
    form: bool = false,
    agent: ?[]const Act = null,
    /// Why there is no `agent`.
    no_agent: []const u8 = "",

    pub fn slices(self: *const Interaction) []const judge.Slice {
        const all_slices = [_]judge.Slice{ .events, .focus, .url, .dom, .pixels, .form };
        return if (self.form) &all_slices else all_slices[0 .. all_slices.len - 1];
    }

    pub fn path(self: *const Interaction, arena: std.mem.Allocator) ![]const u8 {
        return std.fmt.allocPrint(arena, "/{s}", .{self.id});
    }
};

pub const Document = struct { url: []const u8, html: []const u8 };

/// Every document the pages load or lead to. URLs include the query, because
/// the v2 engine looks documents up by their exact URL.
pub fn documents(arena: std.mem.Allocator) ![]const Document {
    var out: std.ArrayList(Document) = .empty;
    for (&all) |*item| {
        try out.append(arena, .{ .url = try std.mem.concat(arena, u8, &.{ origin, "/", item.id }), .html = item.html });
        const lands = item.lands orelse continue;
        if (!std.mem.startsWith(u8, lands, "/landed")) continue;
        const url = try std.mem.concat(arena, u8, &.{ origin, lands });
        const known = for (out.items) |d| {
            if (std.mem.eql(u8, d.url, url)) break true;
        } else false;
        if (!known) try out.append(arena, .{ .url = url, .html = landed });
    }
    return out.items;
}

pub fn find(id: []const u8) ?*const Interaction {
    for (&all) |*item| if (std.mem.eql(u8, item.id, id)) return item;
    return null;
}

// Input ----------------------------------------------------------------------

const Point = [2]f64;

fn mouse(comptime kind: []const u8, comptime at: Point, comptime down: bool) Step {
    const moved = std.mem.eql(u8, kind, "mouseMoved");
    return .{ .input = .{ .mouse = .{
        .type = kind,
        .x = at[0],
        .y = at[1],
        .button = if (moved) "none" else "left",
        .buttons = @intFromBool(down),
        .clickCount = @intFromBool(!moved),
    } } };
}

fn click(comptime at: Point) [3]Step {
    return .{ mouse("mouseMoved", at, false), mouse("mousePressed", at, true), mouse("mouseReleased", at, false) };
}

fn wheel(comptime at: Point, comptime delta_y: f64) [1]Step {
    return .{.{ .input = .{ .mouse = .{ .type = "mouseWheel", .x = at[0], .y = at[1], .deltaX = 0, .deltaY = delta_y } } }};
}

fn key(comptime name: []const u8, comptime shift: bool) [2]Step {
    const Named = struct { []const u8, []const u8, ?[]const u8, u8 };
    const named: Named = if (std.mem.eql(u8, name, "Tab"))
        .{ "Tab", "Tab", null, 9 }
    else if (std.mem.eql(u8, name, "Enter"))
        .{ "Enter", "Enter", "\r", 13 }
    else if (std.mem.eql(u8, name, "Space"))
        .{ " ", "Space", " ", 32 }
    else if (std.ascii.isLower(name[0]))
        .{ name, "Key" ++ [_]u8{std.ascii.toUpper(name[0])}, name, std.ascii.toUpper(name[0]) }
    else if (std.ascii.isDigit(name[0]))
        .{ name, "Digit" ++ name, name, name[0] }
    else
        @compileError("no key for " ++ name);
    var down: Key = .{
        // A key without text never produces a character.
        .type = if (named[2] == null) "rawKeyDown" else "keyDown",
        .key = named[0],
        .code = named[1],
        .text = named[2],
        .windowsVirtualKeyCode = named[3],
        .modifiers = if (shift) 8 else 0,
    };
    const pressed: Step = .{ .input = .{ .key = down } };
    down.type = "keyUp";
    down.text = null;
    return .{ pressed, .{ .input = .{ .key = down } } };
}

fn typed(comptime text: []const u8) [text.len * 2]Step {
    var out: [text.len * 2]Step = undefined;
    for (text, 0..) |c, i| out[i * 2 ..][0..2].* = key(if (c == '\n') "Enter" else &.{c}, false);
    return out;
}

/// Marks the step that leaves the page.
fn leaving(comptime steps: anytype, comptime index: usize) [steps.len]Step {
    var out: [steps.len]Step = steps;
    out[index].leaves = true;
    return out;
}

// Pages ----------------------------------------------------------------------

/// Centers of the elements in the three rows.
const row1: Point = .{ 60, 35 };
const row2: Point = .{ 60, 75 };
const row3: Point = .{ 60, 115 };

const style1 = "left: 20px; top: 20px; width: 80px; height: 30px";
const style2 = "left: 20px; top: 60px; width: 80px; height: 30px";
const style3 = "left: 20px; top: 100px; width: 80px; height: 30px";

const head =
    \\<!doctype html>
    \\<html><head><style>
    \\html, body { margin: 0; }
    \\button, input, textarea { appearance: none; box-sizing: border-box; margin: 0; border: 0; border-radius: 0; padding: 0; resize: none; }
    \\button, input, textarea, a, label, div { position: absolute; display: block; outline: none; color: transparent; caret-color: transparent; background-color: rgb(60, 110, 200); }
    \\:checked { background-color: rgb(40, 160, 90); }
    \\.done { background-color: rgb(140, 60, 160); }
    \\</style></head>
    \\<body>
;

/// Keeps the log in sessionStorage so that it survives leaving the page.
/// Bubbling events are noted at the document, after every page listener, so the
/// noted cancellation is the final one. Fields an event lacks are left out.
const recorder =
    \\<script>
    \\function el(id) { return document.getElementById(id); }
    \\function note(e) {
    \\  var t = e.target;
    \\  var line = e.type + " " + (t && t.id ? "#" + t.id : t && t.tagName ? t.tagName.toLowerCase() : "document");
    \\  if (!e.isTrusted) line += " untrusted";
    \\  if (e.button !== undefined) line += " button=" + e.button;
    \\  if (e.buttons !== undefined) line += " buttons=" + e.buttons;
    \\  if (e.key !== undefined) line += " key=" + JSON.stringify(e.key);
    \\  if (e.code !== undefined) line += " code=" + e.code;
    \\  if (e.defaultPrevented) line += " prevented";
    \\  sessionStorage.setItem("log", (sessionStorage.getItem("log") || "") + line + "\n");
    \\}
    \\["pointermove", "mousemove", "pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick", "auxclick", "wheel",
    \\ "keydown", "keypress", "keyup", "beforeinput", "input", "change", "submit", "reset", "focusin", "focusout"].forEach(function (type) {
    \\  document.addEventListener(type, note);
    \\});
    \\var named = document.querySelectorAll("[id]");
    \\for (var i = 0; i < named.length; i++) {
    \\  named[i].addEventListener("focus", note);
    \\  named[i].addEventListener("blur", note);
    \\}
;

const tail =
    \\
    \\</script></body></html>
;

fn page(comptime body: []const u8, comptime script: []const u8) []const u8 {
    return head ++ "\n" ++ body ++ "\n" ++ recorder ++ "\n" ++ script ++ tail;
}

const landed = page("<div id=\"landed\" style=\"" ++ style2 ++ "\"></div>", "");

/// Only on the pages about moving focus: a browser that does not style it would
/// otherwise hide every other pixel result behind the same difference.
const show_focus = "<style>:focus { background-color: rgb(230, 140, 40); }</style>";

const start = "<button id=\"start\" type=\"button\" style=\"" ++ style1 ++ "\"></button>";
const go = "<button id=\"go\" type=\"button\" style=\"" ++ style2 ++ "\"></button>";
const box = "<input id=\"box\" type=\"checkbox\" value=\"1\" style=\"" ++ style2 ++ "\">";
const mark_go = "el(\"go\").addEventListener(\"click\", function () { el(\"go\").classList.add(\"done\"); });";
const radios = "<input id=\"one\" type=\"radio\" name=\"r\" value=\"1\" checked style=\"" ++ style1 ++ "\">" ++
    "<input id=\"two\" type=\"radio\" name=\"r\" value=\"2\" style=\"" ++ style2 ++ "\">";
const form = "<form id=\"form\" action=\"/landed\"><input id=\"q\" name=\"q\" style=\"" ++ style1 ++ "\">" ++
    "<button id=\"send\" name=\"send\" value=\"1\" style=\"" ++ style2 ++ "\"></button></form>";
const link = "<a id=\"link\" href=\"/landed\" style=\"" ++ style2 ++ "\"></a>";

fn cancel(comptime id: []const u8, comptime event: []const u8) []const u8 {
    return "el(\"" ++ id ++ "\").addEventListener(\"" ++ event ++ "\", function (e) { e.preventDefault(); });";
}

const click_go = [_]Act{.{ .id = "go", .action = .click }};
const click_box = [_]Act{.{ .id = "box", .action = .click }};

/// Clicks the first control and tabs to the second, so that keyboard pages
/// need no focus call that a person could not make.
const reach_second = click(row1) ++ key("Tab", false);

fn agentPress(comptime id: []const u8, comptime name: []const u8) [3]Act {
    return .{
        .{ .id = "start", .action = .click },
        .{ .id = "start", .action = .{ .press = "Tab" } },
        .{ .id = id, .action = .{ .press = name } },
    };
}

/// 1000 px of content, in the flow or out of it.
fn tall(comptime position: []const u8) []const u8 {
    const block = "position: " ++ position ++ "; left: 0; ";
    return "<div id=\"top\" style=\"" ++ block ++ "top: 0; width: 320px; height: 200px\"></div>\n" ++
        "<div id=\"middle\" class=\"done\" style=\"" ++ block ++ (if (std.mem.eql(u8, position, "absolute")) "top: 200px" else "top: 0") ++ "; width: 320px; height: 200px\"></div>\n" ++
        "<div id=\"there\" style=\"" ++ block ++ (if (std.mem.eql(u8, position, "absolute")) "top: 400px" else "top: 0") ++ "; width: 200px; height: 600px\"></div>";
}
const no_wheel = "agent actions have no wheel";
const watch_scroll = "var scrolled = false;\ndocument.addEventListener(\"scrollend\", function () { scrolled = true; });";

pub const all = [_]Interaction{
    .{ .id = "input-button-click", .html = page(go, mark_go), .steps = &click(row2), .agent = &click_go },
    .{
        .id = "input-nested-click",
        .html = page(
            "<div id=\"panel\" style=\"left: 10px; top: 10px; width: 120px; height: 120px\"><button id=\"go\" type=\"button\" style=\"left: 10px; top: 50px; width: 80px; height: 30px\">" ++
                "<span id=\"leaf\" style=\"position: absolute; left: 20px; top: 5px; width: 40px; height: 20px; background-color: rgb(40, 160, 90)\"></span></button></div>",
            "el(\"panel\").addEventListener(\"click\", function (e) { el(\"panel\").setAttribute(\"data-from\", e.target.id); el(\"panel\").classList.add(\"done\"); });",
        ),
        .steps = &click(row2),
        .agent = &click_go,
    },
    .{
        .id = "input-mousedown-prevented",
        .html = page(show_focus ++ start ++ go, cancel("go", "mousedown") ++ "\n" ++ mark_go),
        .steps = &(click(row1) ++ click(row2)),
        .agent = &([_]Act{.{ .id = "start", .action = .click }} ++ click_go),
    },
    .{
        .id = "input-pointerdown-prevented",
        .html = page(show_focus ++ start ++ go, cancel("go", "pointerdown") ++ "\n" ++ mark_go),
        .steps = &(click(row1) ++ click(row2)),
        .agent = &([_]Act{.{ .id = "start", .action = .click }} ++ click_go),
    },
    .{
        .id = "input-type-text",
        .html = page("<input id=\"name\" style=\"" ++ style1 ++ "\">" ++ go, mark_go),
        .steps = &(click(row1) ++ typed("ab1") ++ click(row2)),
        .form = true,
        .agent = &([_]Act{.{ .id = "name", .action = .{ .type = "ab1" } }} ++ click_go),
    },
    .{
        .id = "input-type-textarea",
        .html = page("<textarea id=\"text\" style=\"" ++ style1 ++ "\"></textarea>" ++ go, mark_go),
        .steps = &(click(row1) ++ typed("a\nb") ++ click(row2)),
        .form = true,
        .agent = &([_]Act{.{ .id = "text", .action = .{ .type = "a\nb" } }} ++ click_go),
    },
    .{
        .id = "input-tab",
        .html = page(show_focus ++ start ++ "<button id=\"off\" disabled style=\"left: 120px; top: 20px; width: 80px; height: 30px\"></button>" ++ go ++
            "<input id=\"last\" style=\"" ++ style3 ++ "\">", ""),
        .steps = &(key("Tab", false) ++ key("Tab", false) ++ key("Tab", false)),
        .form = true,
        .no_agent = "an agent presses keys on a control, so it cannot tab into an untouched page",
    },
    .{
        .id = "input-shift-tab",
        .html = page(show_focus ++ start ++ go ++ "<input id=\"last\" style=\"" ++ style3 ++ "\">", ""),
        .steps = &(click(row3) ++ key("Tab", true) ++ key("Tab", true)),
        .form = true,
        .no_agent = "agent keys have no modifiers",
    },
    .{ .id = "input-button-space", .html = page(start ++ go, mark_go), .steps = &(reach_second ++ key("Space", false)), .agent = &agentPress("go", "Space") },
    .{ .id = "input-button-enter", .html = page(start ++ go, mark_go), .steps = &(reach_second ++ key("Enter", false)), .agent = &agentPress("go", "Enter") },
    .{ .id = "input-link-space", .html = page(start ++ link, ""), .steps = &(reach_second ++ key("Space", false)), .agent = &agentPress("link", "Space") },
    .{
        .id = "input-link-enter",
        .html = page(start ++ link, ""),
        .steps = &leaving(reach_second ++ key("Enter", false), reach_second.len),
        .lands = "/landed",
        .agent = &agentPress("link", "Enter"),
    },
    .{ .id = "input-checkbox-space", .html = page(start ++ box, ""), .steps = &(reach_second ++ key("Space", false)), .form = true, .agent = &agentPress("box", "Space") },
    .{ .id = "input-checkbox-enter", .html = page(start ++ box, ""), .steps = &(reach_second ++ key("Enter", false)), .form = true, .agent = &agentPress("box", "Enter") },
    .{ .id = "input-checkbox-click", .html = page(box, ""), .steps = &(click(row2) ++ click(row2) ++ click(row2)), .form = true, .agent = &(click_box ++ click_box ++ click_box) },
    // The only control without a value of its own; elsewhere it would hide the state.
    .{ .id = "input-checkbox-default-value", .html = page("<input id=\"box\" type=\"checkbox\" style=\"" ++ style2 ++ "\">", ""), .steps = &click(row2), .form = true, .agent = &click_box },
    .{ .id = "input-checkbox-prevented", .html = page(box, cancel("box", "click")), .steps = &click(row2), .form = true, .agent = &click_box },
    .{ .id = "input-radio-click", .html = page(radios, ""), .steps = &click(row2), .form = true, .agent = &.{.{ .id = "two", .action = .click }} },
    .{ .id = "input-radio-prevented", .html = page(radios, cancel("two", "click")), .steps = &click(row2), .form = true, .agent = &.{.{ .id = "two", .action = .click }} },
    .{ .id = "input-label-click", .html = page("<label id=\"tag\" for=\"box\" style=\"" ++ style1 ++ "\"></label>" ++ box, ""), .steps = &click(row1), .form = true, .no_agent = "a label is not a control, so an agent cannot act on it" },
    .{ .id = "input-disabled-click", .html = page(start ++ "<button id=\"go\" type=\"button\" disabled style=\"" ++ style2 ++ "\"></button>", mark_go), .steps = &(click(row1) ++ click(row2)), .no_agent = "an agent is refused a disabled control before any event" },
    .{
        .id = "input-submit-click",
        .html = page(form, ""),
        .steps = &leaving(click(row1) ++ typed("ab") ++ click(row2), 9),
        .lands = "/landed?q=ab&send=1",
        .agent = &.{ .{ .id = "q", .action = .{ .type = "ab" } }, .{ .id = "send", .action = .click } },
    },
    .{
        .id = "input-submit-enter",
        .html = page(form, ""),
        .steps = &leaving(click(row1) ++ typed("ab") ++ key("Enter", false), 7),
        .lands = "/landed?q=ab&send=1",
        .agent = &.{ .{ .id = "q", .action = .{ .type = "ab" } }, .{ .id = "q", .action = .{ .press = "Enter" } } },
    },
    .{
        .id = "input-submit-prevented",
        .html = page(form, cancel("form", "submit")),
        .steps = &(click(row1) ++ typed("ab") ++ click(row2)),
        .form = true,
        .agent = &.{ .{ .id = "q", .action = .{ .type = "ab" } }, .{ .id = "send", .action = .click } },
    },
    .{ .id = "input-link-click", .html = page(link, ""), .steps = &leaving(click(row2), 2), .lands = "/landed", .agent = &.{.{ .id = "link", .action = .click }} },
    .{ .id = "input-link-prevented", .html = page(link, cancel("link", "click")), .steps = &click(row2), .agent = &.{.{ .id = "link", .action = .click }} },
    .{
        .id = "input-link-fragment",
        .html = page(tall("relative") ++ "\n<a id=\"link\" href=\"#there\" style=\"" ++ style2 ++ "\"></a>", ""),
        .steps = &leaving(click(row2), 2),
        .lands = "/input-link-fragment#there",
        .agent = &.{.{ .id = "link", .action = .click }},
    },
    .{ .id = "input-wheel-scroll", .html = page(tall("relative"), watch_scroll), .steps = &wheel(row2, 120), .done = "scrolled", .no_agent = no_wheel },
    .{ .id = "input-wheel-absolute", .html = page(tall("absolute"), watch_scroll), .steps = &wheel(row2, 120), .done = "scrolled", .no_agent = no_wheel },
    .{ .id = "input-wheel-prevented", .html = page(tall("relative"), cancel("top", "wheel")), .steps = &wheel(row2, 120), .no_agent = no_wheel },
    .{ .id = "input-covered-click", .html = page(go ++ "<div id=\"cover\" class=\"done\" style=\"left: 10px; top: 50px; width: 120px; height: 60px\"></div>", mark_go), .steps = &click(row2), .no_agent = "an agent is refused a covered control before any event" },
    .{
        .id = "input-remove-self",
        .html = page("<div id=\"panel\" style=\"left: 10px; top: 10px; width: 120px; height: 120px\">" ++ "<button id=\"go\" type=\"button\" style=\"left: 10px; top: 50px; width: 80px; height: 30px\"></button></div>", "el(\"go\").addEventListener(\"click\", function () { el(\"panel\").removeChild(el(\"go\")); });"),
        .steps = &click(row2),
        .agent = &click_go,
    },
};

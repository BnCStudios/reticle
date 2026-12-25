//! Interactions with what form controls do besides holding text: the steps and buttons of number and
//! search fields, values that a type changes and messages about invalid values; and the
//! events that scripts listen to and dispatch.

const interactions = @import("interactions.zig");
const text = @import("text_interactions.zig");

const Interaction = interactions.Interaction;
const Point = interactions.Point;
const chords = text.chords;
const click = interactions.click;
const field = interactions.field;
const go = interactions.go;
const page = interactions.page;
const row1_start = text.row1_start;
const row2 = interactions.row2;
const watch = text.watch;

fn keys(comptime id: []const u8, comptime body: []const u8, comptime script: []const u8, comptime names: []const []const u8) Interaction {
    return text.keysOn("input-control-" ++ id, body, script, names);
}

/// Runs a script when the button in the second row is clicked, and logs what it adds to `out`.
fn onClick(comptime id: []const u8, comptime body: []const u8, comptime script: []const u8) Interaction {
    return .{
        .id = "input-control-" ++ id,
        .html = page(body ++ go, watch ++ "el(\"go\").addEventListener(\"click\", function () { var f = el(\"name\");\n" ++ script ++ "\n});"),
        .steps = &click(row2),
        .form = true,
        .agent = &.{.{ .id = "go", .action = .click }},
    };
}

const no_part = "an agent acts on a field and not on the buttons in it";
/// The arrows of a number field in the first row, and the cross of a search field.
const up: Point = .{ 92, 31 };
const down: Point = .{ 92, 39 };
const cross: Point = .{ 91, 35 };

pub const all = [_]Interaction{
    keys("number-steps", field(" type=\"number\" min=\"0\" max=\"10\" step=\"3\" value=\"5\""), "", &.{ "ArrowUp", "ArrowUp", "ArrowUp", "ArrowDown", "ArrowDown", "ArrowDown", "ArrowDown", "ArrowDown", "ArrowUp" }),
    keys("number-fractions", field(" type=\"number\" step=\"0.1\" value=\"0.1\""), "", &.{ "ArrowUp", "ArrowUp", "ArrowUp", "ArrowDown" }),
    keys("number-characters", field(" type=\"number\""), "", &.{ "a", "1", "e", "e", "-", "2", "x", "Backspace", "Backspace", "." }),
    .{
        .id = "input-control-number-buttons",
        .html = page(field(" type=\"number\" value=\"7\""), watch),
        .steps = &(click(up) ++ click(up) ++ click(down) ++ chords(&.{"5"})),
        .form = true,
        .no_agent = no_part,
    },
    .{
        .id = "input-control-search-clear",
        .html = page(field(" type=\"search\" value=\"abc\""), watch ++ "document.addEventListener(\"search\", function (e) { note(e); state(); });"),
        .steps = &(click(row1_start) ++ click(cross) ++ chords(&.{"x"})),
        .form = true,
        .no_agent = no_part,
    },
    onClick("type-change", field(" value=\" 7 a \""),
        \\["number", "text", "search", "color", "range", "checkbox", "text"].forEach(function (type) {
        \\  f.type = type; line(type + " " + JSON.stringify(f.value) + " " + f.getAttribute("value"));
        \\  if (type === "search") f.value = "8";
        \\});
    ),
    onClick("messages", "<div id=\"box\" style=\"display: none\"></div>",
        \\['type=email value=a', 'type=email value=a@b..c', 'type=url value=a', 'type=number min=5 value=3', 'type=number step=3 min=1 value=5',
        \\ 'required', 'required type=checkbox', 'required readonly', 'pattern=[0-9]+ value=a', 'minlength=3 value=a'].forEach(function (attributes) {
        \\  el("box").innerHTML = "<input id=probe " + attributes + ">"; line(attributes + ": " + el("probe").validationMessage);
        \\});
    ),
    onClick("scroll", "<textarea id=\"name\" style=\"left: 20px; top: 20px; width: 80px; height: 30px; font: 16px/20px monospace; white-space: pre\"></textarea>",
        \\f.addEventListener("scroll", function (e) { note(e); line("" + e.bubbles); });
        \\f.value = "a\nb\nc\nd\ne\nf"; line(f.scrollTop + " " + f.scrollLeft);
        \\f.scrollTop = 33; line("" + f.scrollTop); f.scrollTop = 1e6; line("" + f.scrollTop); f.scrollTop = -4; line("" + f.scrollTop);
        \\f.scrollTop = "12"; f.value = "a"; line("" + f.scrollTop);
    ),
    onClick("line-feed", text.textarea("\n\nab"),
        \\line(JSON.stringify([f.value, f.defaultValue, f.textContent, f.innerHTML]));
        \\f.textContent = "\nq"; line(JSON.stringify([f.value, f.outerHTML.indexOf("\nq")]));
    ),
    onClick("listeners", "",
        \\var log = [], b = el("go"); function add(e) { log.push(e.type + (this === b)); }
        \\b.addEventListener("x", add, { once: true }); b.addEventListener("x", add); b.addEventListener("x", add, true);
        \\b.addEventListener("x", { handleEvent: function () { log.push("object" + (this === b)); } }, { once: true });
        \\b.addEventListener("x", function (e) { e.preventDefault(); log.push(e.defaultPrevented); }, { passive: true });
        \\log.push(b.dispatchEvent(new Event("x", { cancelable: true }))); b.removeEventListener("x", add, true);
        \\log.push(b.dispatchEvent(new Event("x"))); line(log.join());
    ),
    onClick("composed", "<div id=\"box\"></div>",
        \\var root = el("box").attachShadow({ mode: "open" }), log = []; root.innerHTML = "<i id=in></i>";
        \\[root.getElementById("in"), root, el("box"), document].forEach(function (node, i) {
        \\  ["x", "focusin"].forEach(function (type) { node.addEventListener(type, function (e) { log.push(i + ":" + e.target.id + ":" + e.eventPhase + ":" + e.composedPath().length); }); });
        \\});
        \\[[false, false], [true, false], [false, true], [true, true]].forEach(function (flags) {
        \\  root.getElementById("in").dispatchEvent(new Event("x", { bubbles: flags[0], composed: flags[1] })); line(log.join()); log = [];
        \\});
    ),
};

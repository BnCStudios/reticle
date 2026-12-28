//! What text fields show, and the clipboard.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const Origin = engine_mod.input.Origin;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const page_url = input_support_mod.page_url;

const page =
    \\<!doctype html><html><head><style>
    \\body { margin: 0; background: #ffffff }
    \\input, textarea { position: absolute; left: 20px; border: 0; padding: 0; margin: 0; width: 200px; font: 16px/20px monospace; color: #ff0000; caret-color: #00ff00; background: #ffffff }
    \\#f { top: 20px; height: 20px } #t { top: 60px; height: 40px }
    \\</style></head><body><input id="f"><textarea id="t"></textarea>
    \\<script>function el(id) { return document.getElementById(id); }</script></body></html>
;

const Box = struct {
    left: usize = std.math.maxInt(usize),
    top: usize = std.math.maxInt(usize),
    right: usize = 0,
    bottom: usize = 0,
    pixels: usize = 0,

    /// Where a colour is on the page, in rows `from` up to `to`.
    fn of(engine: *BrowserEngine, colour: [3]u8, from: usize, to: usize) !Box {
        const pixels = try engine.renderRgba(testing.allocator);
        defer testing.allocator.free(pixels);
        const width = @as(usize, 320);
        var box: Box = .{};
        for (from..to) |y| for (0..width) |x| {
            if (!std.mem.eql(u8, pixels[(y * width + x) * 4 ..][0..3], &colour)) continue;
            box = .{ .left = @min(box.left, x), .top = @min(box.top, y), .right = @max(box.right, x + 1), .bottom = @max(box.bottom, y + 1), .pixels = box.pixels + 1 };
        };
        return box;
    }
};

const caret = [3]u8{ 0, 255, 0 };
const text = [3]u8{ 255, 0, 0 };
const selection = [3]u8{ 51, 103, 209 };

fn press(engine: *BrowserEngine, chord: []const u8, origin: Origin) !void {
    var in = engine_mod.input.keyDownFor(chord).?;
    _ = try engine.dispatchKeyInput(in, origin);
    in.kind = .key_up;
    in.text = "";
    _ = try engine.dispatchKeyInput(in, origin);
}

fn run(engine: *BrowserEngine, script: []const u8) !void {
    _ = try engine.evalJs(script);
}

test "the caret, the selection and new text are painted" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try testing.expectEqual(0, (try Box.of(&engine, caret, 0, 120)).pixels);
    try run(&engine, "el('f').focus()");
    const empty = try Box.of(&engine, caret, 0, 120);
    try testing.expectEqual(20, empty.left);
    try testing.expectEqual(21, empty.right);
    try testing.expect(empty.top >= 20 and empty.bottom <= 40);

    try engine.typeText("lll");
    const after = try Box.of(&engine, caret, 0, 120);
    const typed = try Box.of(&engine, text, 0, 60);
    try testing.expect(typed.pixels > 0 and after.left > empty.left + 6);
    try press(&engine, "ArrowLeft", .human);
    const before_last = try Box.of(&engine, caret, 0, 120);
    try testing.expect(before_last.left < after.left and before_last.left > empty.left);

    // A selection takes the place of the caret and ends where its last character does.
    try press(&engine, "Shift+Home", .human);
    try testing.expectEqual(0, (try Box.of(&engine, caret, 0, 120)).pixels);
    const selected = try Box.of(&engine, selection, 0, 60);
    try testing.expectEqual(20, selected.left);
    try testing.expect(selected.right <= before_last.left + 1 and selected.right + 1 >= before_last.left);

    // Neither shows without the focus, and a read-only field has a selection only.
    try run(&engine, "el('f').blur()");
    try testing.expectEqual(0, (try Box.of(&engine, selection, 0, 60)).pixels);
    try run(&engine, "el('f').readOnly = true; el('f').setAttribute('readonly', ''); el('f').focus(); el('f').setSelectionRange(0, 0)");
    try testing.expectEqual(0, (try Box.of(&engine, caret, 0, 120)).pixels);
    try run(&engine, "el('f').select()");
    try testing.expect((try Box.of(&engine, selection, 0, 60)).pixels > 0);
}

test "a text area shows its value and scrolls to the caret" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine, "el('t').focus()");
    try engine.typeText("l\n");
    const second = try Box.of(&engine, caret, 0, 200);
    try testing.expect(second.top >= 80 and second.bottom <= 100);
    try testing.expect((try Box.of(&engine, text, 60, 80)).pixels > 0);

    // The third line pushes the first one out, and nothing is painted outside of the field.
    try engine.typeText("\n");
    const third = try Box.of(&engine, caret, 0, 200);
    try testing.expect(third.top >= 80 and third.bottom <= 100);
    try testing.expectEqual(0, (try Box.of(&engine, text, 0, 200)).pixels);
    try press(&engine, "Control+Home", .human);
    const first = try Box.of(&engine, caret, 0, 200);
    try testing.expect(first.top >= 60 and first.bottom <= 80);
    try testing.expect((try Box.of(&engine, text, 60, 80)).pixels > 0);

    // A line feed at the start of a value is a line too.
    try run(&engine, "el('t').value = '\\nl'");
    try testing.expectEqual(0, (try Box.of(&engine, text, 60, 80)).pixels);
    try testing.expect((try Box.of(&engine, text, 80, 100)).pixels > 0);
}

test "long text in a field of one line scrolls with the caret and back when the focus leaves" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine, "el('f').value = 'l' + ' '.repeat(100)");
    try testing.expect((try Box.of(&engine, text, 0, 60)).pixels > 0);
    try run(&engine, "el('f').focus()");
    try testing.expectEqual(0, (try Box.of(&engine, text, 0, 60)).pixels);
    const end = try Box.of(&engine, caret, 0, 60);
    try testing.expect(end.pixels > 0 and end.left >= 200 and end.right <= 220);
    try run(&engine, "el('f').blur()");
    try testing.expect((try Box.of(&engine, text, 0, 60)).pixels > 0);
}

test "a press selects from where it was to where the pointer goes" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine, "el('f').value = 'one two'");
    for ([_]struct { x: f32, kind: @FieldType(engine_mod.input.MouseInput, "kind"), selected: []const u8 }{
        .{ .x = 20, .kind = .pressed, .selected = "0-0" },
        .{ .x = 210, .kind = .moved, .selected = "0-7" },
        .{ .x = 5, .kind = .moved, .selected = "0-0" },
        .{ .x = 300, .kind = .moved, .selected = "0-7" },
        .{ .x = 300, .kind = .released, .selected = "0-7" },
        .{ .x = 20, .kind = .moved, .selected = "0-7" },
    }) |step| {
        _ = try engine.dispatchMouseInput(.{ .kind = step.kind, .x = step.x, .y = 30, .click_count = if (step.kind == .moved) 0 else 1 }, .human);
        try expectJs(&engine, "el('f').selectionStart + '-' + el('f').selectionEnd", step.selected);
    }
    // One script moves the caret before the character is in.
    try run(&engine, "el('f').addEventListener('beforeinput', function () { el('f').setSelectionRange(3, 4); })");
    try engine.typeText("-");
    try expectJs(&engine, "el('f').value + el('f').selectionStart", "one-two4");
}

test "select fires for each change by a script, and once a mouse button is up again" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine,
        \\var log = [];
        \\["mousedown", "mouseup", "click", "dblclick", "select", "selectionchange"].forEach(function (type) { document.addEventListener(type, function () { log.push(type); }); });
        \\function take() { var text = log.join(' '); log = []; return text; }
        \\el('f').value = 'up it'; el('f').focus();
    );
    try run(&engine, "take(); el('f').setSelectionRange(1, 2); el('f').setSelectionRange(1, 2); el('f').setSelectionRange(2, 3); el('f').select(); log.push('done')");
    try expectJs(&engine, "take()", "done selectionchange select select select");
    try run(&engine, "el('f').addEventListener('keydown', function () { el('f').setSelectionRange(0, 0); el('f').setSelectionRange(1, 2); })");
    try press(&engine, "Escape", .human);
    try expectJs(&engine, "take()", "select select selectionchange");
    for ([_]u32{ 1, 2 }) |count| for ([_]@FieldType(engine_mod.input.MouseInput, "kind"){ .pressed, .released }) |kind| {
        _ = try engine.dispatchMouseInput(.{ .kind = kind, .x = 21, .y = 30, .click_count = count }, .human);
    };
    try expectJs(&engine, "take()", "mousedown mouseup click mousedown mouseup click dblclick select selectionchange");
}

const Shelf = struct {
    held: std.EnumArray(Origin, []const u8) = .initFill(""),
    buffer: [64]u8 = undefined,
    fails: bool = false,

    fn read(ctx: *anyopaque, allocator: std.mem.Allocator, origin: Origin) anyerror!?[]u8 {
        const self: *Shelf = @ptrCast(@alignCast(ctx));
        if (self.fails) return null;
        return try allocator.dupe(u8, self.held.get(origin));
    }

    fn write(ctx: *anyopaque, copied: []const u8, origin: Origin) anyerror!void {
        const self: *Shelf = @ptrCast(@alignCast(ctx));
        if (self.fails) return error.ClipboardUnavailable;
        self.held.set(origin, try std.fmt.bufPrint(&self.buffer, "{s}", .{copied}));
    }
};

test "copying and pasting go through the clipboard of the embedder" {
    var shelf: Shelf = .{};
    shelf.held.set(.human, "from outside");
    var engine = try BrowserEngine.init(testing.allocator, .{
        .viewport_width = 320,
        .viewport_height = 240,
        .clipboard = .{ .ctx = &shelf, .read = Shelf.read, .write = Shelf.write },
    });
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine, "el('f').focus()");
    try press(&engine, "Control+V", .human);
    try expectJs(&engine, "el('f').value", "from outside");
    try press(&engine, "Control+Shift+ArrowLeft", .human);
    try press(&engine, "Control+C", .agent);
    try testing.expectEqualStrings("outside", shelf.held.get(.agent));
    try testing.expectEqualStrings("from outside", shelf.held.get(.human));
    shelf.fails = true;
    try press(&engine, "Control+V", .human);
    try expectJs(&engine, "el('f').value", "from outside");

    // What the clipboard does not take stays in the field.
    try run(&engine, "var told = []; el('f').addEventListener('input', function () { told.push('input'); }); el('f').select()");
    try press(&engine, "Control+X", .human);
    try press(&engine, "Control+C", .human);
    try expectJs(&engine, "el('f').value + el('f').selectionStart + el('f').selectionEnd + told", "from outside012");
    shelf.fails = false;
    try press(&engine, "Control+X", .human);
    try expectJs(&engine, "el('f').value + told", "input");
    try testing.expectEqualStrings("from outside", shelf.held.get(.human));
}

test "a selection that starts or ends inside a surrogate pair is edited as in Chrome" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    const pair = "\u{1f600}";
    for ([_]struct { value: []const u8, range: []const u8, backspace: []const u8, cut: []const u8 }{
        .{ .value = pair ++ "ab", .range = "1, 3", .backspace = pair ++ "b2", .cut = pair ++ "b2" },
        .{ .value = pair ++ "ab", .range = "1, 2", .backspace = "ab0", .cut = pair ++ "ab1" },
        .{ .value = "ab" ++ pair, .range = "1, 3", .backspace = "a1", .cut = "a1" },
        .{ .value = "ab" ++ pair, .range = "3, 4", .backspace = "ab2", .cut = "ab" ++ pair ++ "3" },
        .{ .value = "a" ++ pair ++ pair ++ "b", .range = "2, 4", .backspace = "a" ++ pair ++ "b3", .cut = "a" ++ pair ++ "b3" },
    }) |case| for ([_][2][]const u8{ .{ "Backspace", case.backspace }, .{ "Control+X", case.cut } }) |wanted| {
        errdefer std.debug.print("{s} {s} {s}\n", .{ case.value, case.range, wanted[0] });
        const script = try std.fmt.allocPrint(testing.allocator, "el('f').value = '{s}'; el('f').focus(); el('f').setSelectionRange({s})", .{ case.value, case.range });
        defer testing.allocator.free(script);
        try run(&engine, script);
        try press(&engine, wanted[0], .human);
        try expectJs(&engine, "el('f').value + el('f').selectionStart", wanted[1]);
    };
}

test "setRangeText counts line breaks as they were given, as Chrome does" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine,
        \\function put(id, value, from, to, text, a, b, mode) {
        \\  var f = el(id); f.value = value; f.setSelectionRange(from, to); f.setRangeText(text, a, b, mode);
        \\  return JSON.stringify([f.value, f.selectionStart, f.selectionEnd]);
        \\}
    );
    try expectJs(&engine, "put('f', 'hello', 1, 3, 'a\\r\\nb', 0, 0, 'select')", "[\"abhello\",0,4]");
    try expectJs(&engine, "put('f', 'hello', 1, 3, 'a\\r\\nb', 0, 0, 'preserve')", "[\"abhello\",5,7]");
    try expectJs(&engine, "put('f', 'hello', 2, 5, '\\r\\n\\r\\n', 1, 3, 'preserve')", "[\"hlo\",1,3]");
    try expectJs(&engine, "put('t', 'hello', 1, 3, 'a\\r\\nb', 0, 0, 'end')", "[\"a\\nbhello\",4,4]");
    try expectJs(&engine, "put('t', 'a\\nb', 0, 3, 'x\\r', 1, 1, 'select')", "[\"ax\\nb\",1,3]");
}

test "the types of clipboard data follow what a listener puts there" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine,
        \\var kept, seen = [];
        \\function note(e) { seen.push('[' + e.clipboardData.types.join() + ']' + e.clipboardData.getData('text/plain')); }
        \\el('f').addEventListener('copy', function (e) {
        \\  kept = e.clipboardData; note(e);
        \\  kept.setData('text/plain', 'abc'); note(e);
        \\  kept.setData('text/plain', ''); note(e);
        \\  kept.clearData('text/plain'); note(e);
        \\  kept.setData('text/plain;charset=utf-8', 'q'); note(e);
        \\  kept.setData('text/plainly', 'r'); note(e);
        \\  kept.clearData(); note(e);
        \\});
        \\el('f').addEventListener('paste', note);
        \\el('f').value = 'hello'; el('f').select();
    );
    try press(&engine, "Control+C", .human);
    try expectJs(&engine, "seen.splice(0).join(' ') + kept.types.length", "[] [text/plain]abc [text/plain] [] [text/plain]q [text/plain]q []0");
    try press(&engine, "Control+V", .human);
    try expectJs(&engine, "seen.join()", "[text/plain]hello");
}

test "without an embedder's clipboard a person and an agent have one each" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine, "el('f').value = 'secret'; el('f').select()");
    try press(&engine, "Control+C", .human);
    try press(&engine, "Delete", .human);
    try press(&engine, "Control+V", .agent);
    try expectJs(&engine, "el('f').value", "");
    try press(&engine, "Control+V", .human);
    try expectJs(&engine, "el('f').value", "secret");
}

test "a script reaches the clipboard only during its event" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine,
        \\var kept, seen = [];
        \\el('f').addEventListener('copy', function (e) { e.clipboardData.setData('text/plain', 'mine'); e.preventDefault(); });
        \\el('f').addEventListener('paste', function (e) { kept = e.clipboardData; seen.push(kept.getData('text'), kept.getData('text/html'), kept.types.join()); kept.setData('text/plain', 'no'); });
        \\el('f').value = 'abc'; el('f').select();
    );
    try press(&engine, "Control+C", .human);
    try press(&engine, "Control+V", .human);
    try expectJs(&engine, "seen.join('|') + '|' + kept.getData('text/plain') + '|' + el('f').value", "mine||text/plain||mine");
}

test "the clipboard data of an event is not what its property holds" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    try run(&engine,
        \\var seen = [];
        \\el('f').addEventListener('copy', function (e) { e.clipboardData.setData('text/plain', 'mine'); e.preventDefault(); });
        \\el('f').addEventListener('paste', function (e) {
        \\  var kept = e.clipboardData, forged = Object.create(kept);
        \\  e.clipboardData = null;
        \\  Object.defineProperty(e, 'clipboardData', { value: forged });
        \\  try { seen.push(forged.getData('text')) } catch (error) { seen.push(error.name) }
        \\  try { seen.push(forged.types.length) } catch (error) { seen.push(error.name) }
        \\  seen.push(kept.getData('text'));
        \\});
        \\el('f').addEventListener('paste', function (e) { seen.push(Object.getPrototypeOf(e.clipboardData).getData('text')) });
        \\el('f').value = 'abc'; el('f').select();
    );
    try press(&engine, "Control+C", .human);
    try press(&engine, "Control+V", .human);
    try expectJs(&engine, "seen.join('|') + '|' + el('f').value", "TypeError|TypeError|mine|mine|mine");
}

test "resetting a form from a script brings the default back and does not start again" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><form id="form"><input id="f" value="abc"></form><script>
        \\var form = document.getElementById('form'), f = document.getElementById('f'), resets = 0, stop = false;
        \\form.addEventListener('reset', function (e) { resets++; form.reset(); if (stop) e.preventDefault(); });
        \\</script></body></html>
    );
    try run(&engine, "f.value = 'x'; form.reset()");
    try expectJs(&engine, "resets + f.value + f.selectionStart", "1abc3");
    try run(&engine, "f.value = 'x'; stop = true; form.reset()");
    try expectJs(&engine, "resets + f.value", "2x");
}

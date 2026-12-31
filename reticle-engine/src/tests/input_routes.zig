const std = @import("std");
const engine_mod = @import("engine");
const dom_runtime_mod = @import("dom_runtime");
const devtools_mod = @import("devtools");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const PageHashes = input_support_mod.PageHashes;
const cdpClick = input_support_mod.cdpClick;
const cdpKey = input_support_mod.cdpKey;
const clickId = input_support_mod.clickId;
const click_action = input_support_mod.click_action;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const nodeById = input_support_mod.nodeById;
const observeAndAct = input_support_mod.observeAndAct;
const page_url = input_support_mod.page_url;

const route_page =
    \\<!doctype html><html><head><title>Profile</title><style>
    \\  body { margin: 0; background: #ffffff; }
    \\  #name { display: block; width: 200px; height: 30px; }
    \\  #agree { display: block; width: 20px; height: 20px; }
    \\  #save { display: block; width: 120px; height: 30px; background: #0044cc; color: #ffffff; }
    \\  #save.done { background: #00aa00; }
    \\  #status { height: 30px; }
    \\</style></head><body>
    \\<input id="name"><input id="agree" type="checkbox"><button id="save" type="button">Save</button><div id="status">idle</div>
    \\<script>
    \\  var field = document.getElementById("name");
    \\  var save = document.getElementById("save");
    \\  var keys = 0;
    \\  field.addEventListener("input", function(ev) { if (ev.isTrusted) keys++; });
    \\  save.addEventListener("click", function(ev) {
    \\    save.classList.add("done");
    \\    document.getElementById("status").textContent = "saved " + field.value + " " + keys + " " + ev.isTrusted;
    \\  });
    \\</script></body></html>
;

test "pointer, keyboard, and agent leave the same page with identical DOM and pixels" {
    var pointer = try initEngine();
    defer pointer.deinit();
    try pointer.navigateHtml(page_url, route_page);
    const untouched = try PageHashes.take(&pointer);
    try cdpClick(&pointer, "name");
    for ("Ada") |c| try cdpKey(&pointer, &.{c}, &.{c}, 0);
    try cdpClick(&pointer, "agree");
    try cdpClick(&pointer, "save");
    const expected = try PageHashes.take(&pointer);
    try testing.expect(!std.mem.eql(u8, &untouched.dom, &expected.dom));
    try testing.expect(!std.mem.eql(u8, &untouched.pixels, &expected.pixels));
    try expectJs(&pointer, "document.getElementById('status').textContent", "saved Ada 3 true");
    try testing.expect(dom_runtime_mod.forms.isChecked(pointer.dom(), nodeById(&pointer, "agree")));

    // The native API is the same path as the protocol.
    var native = try initEngine();
    defer native.deinit();
    try native.navigateHtml(page_url, route_page);
    _ = try clickId(&native, "name");
    try native.typeText("Ada");
    _ = try clickId(&native, "agree");
    _ = try clickId(&native, "save");
    try PageHashes.expectEqual(expected, try PageHashes.take(&native));

    var keyboard = try initEngine();
    defer keyboard.deinit();
    try keyboard.navigateHtml(page_url, route_page);
    try cdpKey(&keyboard, "Tab", "", 0);
    for ("Ada") |c| try cdpKey(&keyboard, &.{c}, &.{c}, 0);
    try cdpKey(&keyboard, "Tab", "", 0);
    try cdpKey(&keyboard, " ", " ", 0);
    try cdpKey(&keyboard, "Tab", "", 0);
    try cdpKey(&keyboard, "Enter", "\\r", 0);
    try PageHashes.expectEqual(expected, try PageHashes.take(&keyboard));

    var agent = try initEngine();
    defer agent.deinit();
    try agent.navigateHtml(page_url, route_page);
    try observeAndAct(&agent, "name", "\"action\":\"type\",\"text\":\"Ada\"");
    try observeAndAct(&agent, "agree", click_action);
    try observeAndAct(&agent, "save", click_action);
    try PageHashes.expectEqual(expected, try PageHashes.take(&agent));

    try testing.expect(pointer.humanGestureCount() > 0);
    try testing.expect(keyboard.humanGestureCount() > 0);
    try testing.expectEqual(@as(u64, 0), agent.humanGestureCount());
}

test "allocation failures during input and agent actions leak nothing" {
    const Scenario = struct {
        fn run(engine: *BrowserEngine, alloc: std.mem.Allocator) !void {
            const go = engine.dom().getElementById("go").?;
            const name = engine.dom().getElementById("name").?;
            const observed = try engine_mod.agent.observeJson(engine, alloc, 0);
            alloc.free(observed);
            var id_buf: [32]u8 = undefined;
            const doc_id = try std.fmt.bufPrint(&id_buf, "doc-{d}", .{engine.documentId()});
            const clicked = try engine_mod.agent.act(engine, .{
                .document_id = doc_id,
                .revision = try engine.documentRevision(),
                .node = go,
                .action = .click,
            });
            try testing.expect(clicked == .performed);
            _ = try engine.focusNode(name);
            try engine.typeText("a");
            const tab = devtools_mod.input.keyDownFor("Tab").?;
            _ = try engine.dispatchKeyInput(tab, .human);
        }
    };
    const html = "<!doctype html><html><body><input id=\"name\"><button id=\"go\" type=\"button\">Go</button></body></html>";

    var fail_at: usize = 0;
    while (true) : (fail_at += 7) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        {
            const alloc = failing.allocator();
            var engine = try BrowserEngine.init(alloc, .{ .viewport_width = 160, .viewport_height = 80 });
            defer engine.deinit();
            try engine.navigateHtml(page_url, html);
            failing.fail_index = failing.alloc_index + fail_at;
            Scenario.run(&engine, alloc) catch |err| try testing.expectEqual(error.OutOfMemory, err);
        }
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        if (!failing.has_induced_failure) break;
    }
}

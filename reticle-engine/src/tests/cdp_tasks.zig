//! Whole tasks in the messages that Playwright and Puppeteer send for them.

const std = @import("std");
const Client = @import("cdp_client.zig").Client;

const testing = std.testing;

const page =
    \\<!doctype html><title>T</title><style>body { margin: 0; background: #fff } input, button { display: block; box-sizing: border-box; width: 100px; height: 30px; margin: 0 }
    \\#mark { width: 50px; height: 20px; margin: 60px 0 0 20px; background: #0a0 } #low { height: 5000px; background: #00f }</style>
    \\<input id=c oninput="log.push(event.inputType + ':' + event.data)"><button id=b onclick="document.title = 'clicked ' + document.getElementById('c').value">Go</button>
    \\<div id=mark></div><div id=low></div><script>var log = []</script>
;

fn open(c: *Client) !void {
    try c.expect("Page.navigate {\"url\":\"https://site.example/\",\"frameId\":\"F1\",\"referrerPolicy\":\"unsafeUrl\"}", "later");
    var wanted = c.engine.takeUnloadedNavigation().?;
    defer wanted.deinit(testing.allocator);
    try c.engine.navigateHtml(wanted.url, page);
    try c.expectHeard("answer 7 \"result\":{\"frameId\":\"F1\",\"loaderId\":\"loader-2\",\"isDownload\":false}}\n");
}

test "Playwright: open a page, fill a field and click" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try open(&c);
    // Its scripts live in an object that every later call gets.
    try c.expect("Runtime.evaluate {\"expression\":\"(() => { class InjectedScript { fill(node, text) { node.focus(); node.select(); return 'needsinput'; } } return new InjectedScript(); })()\",\"contextId\":2}", "\"result\":{\"result\":{\"type\":\"object\",\"className\":\"InjectedScript\",\"description\":\"InjectedScript\",\"objectId\":\"obj-1\"}}");
    const call = "Runtime.callFunctionOn {\"objectId\":\"obj-1\",\"userGesture\":true,\"awaitPromise\":true,\"functionDeclaration\":";
    try c.expect(call ++ "\"(injected, selector) => document.querySelector(selector)\",\"returnByValue\":false,\"arguments\":[{\"objectId\":\"obj-1\"},{\"value\":\"#c\"}]}", "\"result\":{\"result\":{\"type\":\"object\",\"subtype\":\"node\",\"className\":\"HTMLInputElement\",\"description\":\"input#c\",\"objectId\":\"obj-2\"}}");
    try c.expect(call ++ "\"async (injected, node, text) => injected.fill(node, text)\",\"returnByValue\":true,\"arguments\":[{\"objectId\":\"obj-1\"},{\"objectId\":\"obj-2\"},{\"value\":\"Paris\"}]}", "\"result\":{\"result\":{\"type\":\"string\",\"value\":\"needsinput\"}}");
    try c.expect("Input.insertText {\"text\":\"Paris\"}", "\"result\":{}");
    try c.value("log.join() + ' ' + document.getElementById('c').value", "insertText:Paris Paris");

    _ = try c.send("Runtime.evaluate {\"expression\":\"document.getElementById('b')\"}");
    try c.expect("DOM.scrollIntoViewIfNeeded {\"objectId\":\"obj-3\"}", "\"result\":{}");
    try c.expect("DOM.getContentQuads {\"objectId\":\"obj-3\"}", "\"result\":{\"quads\":[[0,30,100,30,100,60,0,60]]}");
    for ([_][]const u8{
        "{\"type\":\"mouseMoved\",\"button\":\"none\",\"buttons\":0,\"x\":50,\"y\":45,\"modifiers\":0,\"force\":0}",
        "{\"type\":\"mousePressed\",\"button\":\"left\",\"buttons\":1,\"x\":50,\"y\":45,\"modifiers\":0,\"clickCount\":1,\"force\":0.5}",
        "{\"type\":\"mouseReleased\",\"button\":\"left\",\"buttons\":0,\"x\":50,\"y\":45,\"modifiers\":0,\"clickCount\":1}",
    }) |event| try c.expect(try std.fmt.allocPrint(c.arena.allocator(), "Input.dispatchMouseEvent {s}", .{event}), "\"result\":{}");
    try c.value("document.title", "clicked Paris");
}

test "Puppeteer: type and press keys" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try open(&c);
    _ = try c.send("Runtime.evaluate {\"expression\":\"document.getElementById('c')\"}");
    try c.expect("Runtime.callFunctionOn {\"functionDeclaration\":\"element => {\\n return element.focus();\\n}\\n//# sourceURL=pptr:evaluate\\n\",\"executionContextId\":2,\"arguments\":[{\"objectId\":\"obj-1\"}],\"returnByValue\":true,\"awaitPromise\":true,\"userGesture\":true}", "\"result\":{\"result\":{\"type\":\"undefined\"}}");
    for ([_][]const u8{
        "{\"type\":\"keyDown\",\"modifiers\":0,\"windowsVirtualKeyCode\":65,\"code\":\"KeyA\",\"key\":\"a\",\"text\":\"a\",\"unmodifiedText\":\"a\",\"autoRepeat\":false,\"location\":0,\"isKeypad\":false}",
        "{\"type\":\"keyUp\",\"modifiers\":0,\"key\":\"a\",\"windowsVirtualKeyCode\":65,\"code\":\"KeyA\",\"location\":0,\"isKeypad\":false}",
        "{\"type\":\"keyDown\",\"modifiers\":0,\"windowsVirtualKeyCode\":66,\"code\":\"KeyB\",\"key\":\"b\",\"text\":\"b\",\"unmodifiedText\":\"b\",\"autoRepeat\":false,\"location\":0,\"isKeypad\":false}",
        "{\"type\":\"keyUp\",\"modifiers\":0,\"key\":\"b\",\"windowsVirtualKeyCode\":66,\"code\":\"KeyB\",\"location\":0,\"isKeypad\":false}",
        "{\"type\":\"rawKeyDown\",\"modifiers\":0,\"windowsVirtualKeyCode\":8,\"code\":\"Backspace\",\"key\":\"Backspace\",\"text\":\"\",\"unmodifiedText\":\"\",\"autoRepeat\":false,\"location\":0,\"isKeypad\":false}",
        "{\"type\":\"keyUp\",\"modifiers\":0,\"key\":\"Backspace\",\"windowsVirtualKeyCode\":8,\"code\":\"Backspace\",\"location\":0,\"isKeypad\":false}",
    }) |event| try c.expect(try std.fmt.allocPrint(c.arena.allocator(), "Input.dispatchKeyEvent {s}", .{event}), "\"result\":{}");
    try c.value("log.join() + ' ' + document.getElementById('c').value", "insertText:a,insertText:b,deleteContentBackward:null a");
}

const Picture = struct {
    width: u32,
    height: u32,
    bytes: []const u8,

    fn take(c: *Client, params: []const u8) !Picture {
        const a = c.arena.allocator();
        const answer = try c.send(try std.fmt.allocPrint(a, "Page.captureScreenshot {s}", .{params}));
        const start = "\"result\":{\"data\":\"";
        if (!std.mem.startsWith(u8, answer, start)) try testing.expectEqualStrings(start, answer);
        const text = answer[start.len .. answer.len - 2];
        const png = try a.alloc(u8, try std.base64.standard.Decoder.calcSizeForSlice(text));
        try std.base64.standard.Decoder.decode(png, text);
        const image = try @import("media").png.decode(a, png, .{ .max_height = 16384 }, .straight);
        return .{ .width = image.width, .height = image.height, .bytes = image.pixels };
    }

    fn expect(p: Picture, x: usize, y: usize, color: [3]u8) !void {
        const at = (y * p.width + x) * 4;
        try testing.expectEqualSlices(u8, &(color ++ [1]u8{255}), p.bytes[at..][0..4]);
    }
};

const green: [3]u8 = .{ 0, 0xaa, 0 };
const blue: [3]u8 = .{ 0, 0, 0xff };
const white: [3]u8 = .{ 0xff, 0xff, 0xff };

test "pictures of the window, of an element and of the whole page" {
    var c: Client = try .init(.{ .viewport_width = 400, .viewport_height = 300 });
    defer c.deinit();
    try open(&c);
    try c.expect("Page.getLayoutMetrics", "\"result\":{\"layoutViewport\":{\"pageX\":0,\"pageY\":0,\"clientWidth\":400,\"clientHeight\":300},\"visualViewport\":{\"offsetX\":0,\"offsetY\":0,\"pageX\":0,\"pageY\":0,\"clientWidth\":400,\"clientHeight\":300,\"scale\":1,\"zoom\":1},\"contentSize\":{\"x\":0,\"y\":0,\"width\":400,\"height\":5140},\"cssLayoutViewport\":{\"pageX\":0,\"pageY\":0,\"clientWidth\":400,\"clientHeight\":300},\"cssVisualViewport\":{\"offsetX\":0,\"offsetY\":0,\"pageX\":0,\"pageY\":0,\"clientWidth\":400,\"clientHeight\":300,\"scale\":1,\"zoom\":1},\"cssContentSize\":{\"x\":0,\"y\":0,\"width\":400,\"height\":5140}}");

    const window: Picture = try .take(&c, "{\"format\":\"png\",\"optimizeForSpeed\":false,\"fromSurface\":true,\"captureBeyondViewport\":false}");
    try testing.expectEqual([2]u32{ 400, 300 }, [2]u32{ window.width, window.height });
    try window.expect(20, 120, green);
    try window.expect(19, 120, white);

    // The same places of the document, wherever the window is.
    const scrolled = [_]f32{ 0, 100, 1000 };
    var before: ?Picture = null;
    for (scrolled) |down| {
        _ = try c.engine.scroll(0, down);
        const mark: Picture = try .take(&c, "{\"format\":\"png\",\"clip\":{\"x\":20,\"y\":120,\"width\":50,\"height\":21,\"scale\":1},\"captureBeyondViewport\":true}");
        try testing.expectEqual([2]u32{ 50, 21 }, [2]u32{ mark.width, mark.height });
        try mark.expect(0, 0, green);
        try mark.expect(49, 19, green);
        try mark.expect(49, 20, blue);
        if (before) |earlier| try testing.expectEqualSlices(u8, earlier.bytes, mark.bytes);
        before = mark;
    }
    try c.value("'' + scrollY", "1100");
    // What the window does not show is not in a picture of it.
    const inside: Picture = try .take(&c, "{\"clip\":{\"x\":0,\"y\":1390,\"width\":10,\"height\":20,\"scale\":1}}");
    try inside.expect(0, 9, blue);
    try inside.expect(0, 10, white);

    // More than a window can be high.
    const whole: Picture = try .take(&c, "{\"clip\":{\"x\":0,\"y\":0,\"width\":400,\"height\":5140,\"scale\":1},\"captureBeyondViewport\":true}");
    try testing.expectEqual([2]u32{ 400, 5140 }, [2]u32{ whole.width, whole.height });
    try whole.expect(20, 120, green);
    try whole.expect(0, 139, white);
    for ([_]usize{ 140, 4095, 4096, 5139 }) |y| try whole.expect(399, y, blue);
    // The window is as it was.
    const after: Picture = try .take(&c, "{}");
    for ([_]usize{ 0, 299 }) |y| try after.expect(5, y, blue);

    const invalid = "\"error\":{\"code\":-32602,\"message\":\"clip: x, y, width, height and a scale of 1 are required\"}";
    try c.expect("Page.captureScreenshot {\"clip\":{\"x\":0,\"y\":0,\"width\":10,\"height\":10,\"scale\":2}}", invalid);
    try c.expect("Page.captureScreenshot {\"clip\":{\"x\":0,\"y\":0,\"width\":0,\"height\":10}}", invalid);
    try c.expect("Page.captureScreenshot {\"clip\":{\"x\":0,\"y\":0,\"width\":1e6,\"height\":1e6},\"captureBeyondViewport\":true}", "\"error\":{\"code\":-32000,\"message\":\"The picture is too large\"}");
    try c.expect("Page.captureScreenshot {\"format\":\"jpeg\",\"quality\":80}", "\"error\":{\"code\":-32000,\"message\":\"Only pictures in the format png can be made\"}");
}

test "the centred editor shares its inline neighbour's baseline" {
    var c: Client = try .init(.{ .viewport_width = 200, .viewport_height = 150 });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "<!doctype html><style>body{margin:0}input{margin:0;padding:0;box-sizing:border-box;width:50px;height:48px;font-size:20px;border:1px solid blue}span{display:inline-block;width:5px;height:60px}</style><input type=number value=1><span></span>");
    // The empty inline block sets the baseline at 60. The 25px line of
    // the fallback font starts 12px down and has its baseline at 18.
    const picture: Picture = try .take(&c, "{}");
    try picture.expect(5, 29, white);
    try picture.expect(5, 30, blue);
    try picture.expect(5, 77, blue);
    try picture.expect(5, 78, white);
}

test "the centred editor does not borrow height from the next line" {
    var c: Client = try .init(.{ .viewport_width = 200, .viewport_height = 150 });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "<!doctype html><style>body{margin:0}input{margin:0;padding:0;box-sizing:border-box;width:50px;height:24px;font-size:20px;border:1px solid blue}span{display:inline-block;width:5px;height:60px}b{display:inline-block;width:100%;height:30px;background:red}</style><input type=number value=1><span></span><br><b></b>");
    const picture: Picture = try .take(&c, "{}");
    try picture.expect(1, 57, blue);
    try picture.expect(1, 58, white);
    try picture.expect(1, 65, .{ 255, 0, 0 });
}

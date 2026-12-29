//! Scripts of a client: what it gets for their values, handles, promises and errors.

const std = @import("std");
const Client = @import("cdp_client.zig").Client;

const testing = std.testing;

/// Evaluates each script and compares the answer.
fn expectAnswers(c: *Client, options: []const u8, cases: []const [2][]const u8) !void {
    const a = c.arena.allocator();
    for (cases) |case| {
        const message = try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":{f}{s}}}", .{ std.json.fmt(case[0], .{}), options });
        const answer = try c.send(message);
        // The number of a handle says nothing.
        const cut = std.mem.indexOf(u8, answer, ",\"objectId\":\"obj-");
        const shown = if (cut) |at| try std.fmt.allocPrint(a, "{s},#{s}", .{ answer[0..at], answer[std.mem.indexOfScalarPos(u8, answer, at + ",\"objectId\":\"".len, '"').? + 1 ..] }) else answer;
        const expected = if (std.mem.startsWith(u8, case[1], "{")) try std.fmt.allocPrint(a, "\"result\":{{\"result\":{s}}}", .{case[1]}) else case[1];
        testing.expectEqualStrings(expected, shown) catch |err| {
            std.debug.print("for {s}\n", .{case[0]});
            return err;
        };
    }
}

test "values as handles" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "<!doctype html><p id=late class='a b'>x</p><input id=c>");
    try expectAnswers(&c, "", &.{
        .{ "undefined", "{\"type\":\"undefined\"}" },
        .{ "null", "{\"type\":\"object\",\"subtype\":\"null\",\"value\":null}" },
        .{ "true", "{\"type\":\"boolean\",\"value\":true}" },
        .{ "0.1 + 0.2", "{\"type\":\"number\",\"value\":0.30000000000000004,\"description\":\"0.30000000000000004\"}" },
        .{ "1e21", "{\"type\":\"number\",\"value\":1e+21,\"description\":\"1e+21\"}" },
        .{ "-0", "{\"type\":\"number\",\"unserializableValue\":\"-0\",\"description\":\"-0\"}" },
        .{ "0/0", "{\"type\":\"number\",\"unserializableValue\":\"NaN\",\"description\":\"NaN\"}" },
        .{ "-1/0", "{\"type\":\"number\",\"unserializableValue\":\"-Infinity\",\"description\":\"-Infinity\"}" },
        .{ "12n", "{\"type\":\"bigint\",\"unserializableValue\":\"12n\",\"description\":\"12n\"}" },
        .{ "'a\"\\n'", "{\"type\":\"string\",\"value\":\"a\\\"\\n\"}" },
        .{ "Symbol('s')", "{\"type\":\"symbol\",\"description\":\"Symbol(s)\",#}" },
        .{ "({})", "{\"type\":\"object\",\"className\":\"Object\",\"description\":\"Object\",#}" },
        .{ "Object.create(null)", "{\"type\":\"object\",\"className\":\"Object\",\"description\":\"Object\",#}" },
        .{ "class Own {}; new Own", "{\"type\":\"object\",\"className\":\"Own\",\"description\":\"Own\",#}" },
        .{ "[1, 2]", "{\"type\":\"object\",\"subtype\":\"array\",\"className\":\"Array\",\"description\":\"Array(2)\",#}" },
        .{ "new Uint8Array(3)", "{\"type\":\"object\",\"subtype\":\"typedarray\",\"className\":\"Uint8Array\",\"description\":\"Uint8Array(3)\",#}" },
        .{ "new Map([[1, 2]])", "{\"type\":\"object\",\"subtype\":\"map\",\"className\":\"Map\",\"description\":\"Map(1)\",#}" },
        .{ "/a+/gi", "{\"type\":\"object\",\"subtype\":\"regexp\",\"className\":\"RegExp\",\"description\":\"/a+/gi\",#}" },
        .{ "Promise.resolve(1)", "{\"type\":\"object\",\"subtype\":\"promise\",\"className\":\"Promise\",\"description\":\"Promise\",#}" },
        .{ "(a) => a + 1", "{\"type\":\"function\",\"className\":\"Function\",\"description\":\"(a) => a + 1\",#}" },
        .{ "Math.max", "{\"type\":\"function\",\"className\":\"Function\",\"description\":\"function max() { [native code] }\",#}" },
        .{ "new RangeError('far')", "{\"type\":\"object\",\"subtype\":\"error\",\"className\":\"RangeError\",\"description\":\"RangeError: far\",#}" },
        .{ "document", "{\"type\":\"object\",\"subtype\":\"node\",\"className\":\"HTMLDocument\",\"description\":\"#document\",#}" },
        .{ "document.querySelector('p')", "{\"type\":\"object\",\"subtype\":\"node\",\"className\":\"HTMLParagraphElement\",\"description\":\"p#late.a.b\",#}" },
        .{ "document.querySelector('p').firstChild", "{\"type\":\"object\",\"subtype\":\"node\",\"className\":\"Text\",\"description\":\"#text\",#}" },
        .{ "document.querySelectorAll('p')", "{\"type\":\"object\",\"className\":\"NodeList\",\"description\":\"NodeList\",#}" },
        .{ "window", "{\"type\":\"object\",\"className\":\"Window\",\"description\":\"Window\",#}" },
    });
}

test "values as JSON" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const chain = "\"error\":{\"code\":-32000,\"message\":\"Object reference chain is too long\"}";
    const none = "\"error\":{\"code\":-32000,\"message\":\"Object couldn't be returned by value\"}";
    try expectAnswers(&c, ",\"returnByValue\":true", &.{
        .{ "({ a: 1, b: undefined, c: [undefined, null, 0/0, 0.1], d: 'x', e() {}, f: new Map })", "{\"type\":\"object\",\"value\":{\"a\":1,\"c\":[null,null,null,0.1],\"d\":\"x\",\"e\":{},\"f\":{}}}" },
        .{ "({ get a() { return { made: true } } })", "{\"type\":\"object\",\"value\":{\"a\":{\"made\":true}}}" },
        .{ "Object.defineProperty({}, 'hidden', { value: 1 })", "{\"type\":\"object\",\"value\":{}}" },
        .{ "Object.create({ inherited: 1 }, { own: { value: 2, enumerable: true } })", "{\"type\":\"object\",\"value\":{\"own\":2}}" },
        .{ "[1, , 3]", "{\"type\":\"object\",\"value\":[1,null,3]}" },
        .{ "0/0", "{\"type\":\"number\",\"unserializableValue\":\"NaN\",\"description\":\"NaN\"}" },
        .{ "() => 1", "{\"type\":\"function\",\"value\":{}}" },
        .{ "'\\ud800'", "{\"type\":\"string\",\"value\":\"\u{fffd}\"}" },
        .{ "var ring = {}; ring.ring = ring", chain },
        .{ "Symbol()", none },
        .{ "[1n]", none },
        .{ "({ get a() { throw 1 } })", "\"error\":{\"code\":-32000,\"message\":\"A getter threw an exception\"}" },
    });
    // Nothing of the refused ones is left behind.
    try expectAnswers(&c, "", &.{.{ "1", "{\"type\":\"number\",\"value\":1,\"description\":\"1\"}" }});
}

test "arguments and handles of a function" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const a = c.arena.allocator();
    const made = try c.send("Runtime.evaluate {\"expression\":\"({ n: 40, add(x) { return this.n + x } })\"}");
    try testing.expectEqualStrings("\"result\":{\"result\":{\"type\":\"object\",\"className\":\"Object\",\"description\":\"Object\",\"objectId\":\"obj-1\"}}", made);
    const call = "Runtime.callFunctionOn {\"returnByValue\":true,\"functionDeclaration\":";
    try c.expect(call ++ "\"function(x) { return this.add(x) } // the end\",\"objectId\":\"obj-1\",\"arguments\":[{\"value\":2}]}", "\"result\":{\"result\":{\"type\":\"number\",\"value\":42,\"description\":\"42\"}}");
    try c.expect(
        call ++ "\"(...all) => all.map(x => typeof x + ':' + (Object.is(x, -0) ? '-0' : String(x))).join()\",\"arguments\":[{\"unserializableValue\":\"NaN\"},{\"unserializableValue\":\"-Infinity\"},{\"unserializableValue\":\"-0\"},{\"unserializableValue\":\"-7n\"},{},{\"value\":null},{\"value\":[1,{\"a\":2}]},{\"objectId\":\"obj-1\"}]}",
        "\"result\":{\"result\":{\"type\":\"string\",\"value\":\"number:NaN,number:-Infinity,number:-0,bigint:-7,undefined:undefined,object:null,object:1,[object Object],object:[object Object]\"}}",
    );
    try c.expect(call ++ "\"() => window === this\"}", "\"result\":{\"result\":{\"type\":\"boolean\",\"value\":true}}");

    const refused = "\"error\":{\"code\":-32000,\"message\":\"";
    try c.expect(call ++ "\"1\"}", refused ++ "Given expression does not evaluate to a function\"}");
    try c.expect(call ++ "\"x => x\",\"arguments\":[{\"unserializableValue\":\"12\"}]}", refused ++ "Couldn't parse value object in call argument\"}");
    try c.expect(call ++ "\"x => x\",\"arguments\":[{\"objectId\":\"obj-99\"}]}", refused ++ "Could not find object with given id\"}");
    try c.expect(call ++ "\"x => x\",\"objectId\":\"99\"}", refused ++ "Invalid remote object id\"}");
    try c.expect("Runtime.evaluate {\"expression\":\"1\",\"throwOnSideEffect\":true}", refused ++ "throwOnSideEffect is not supported\"}");
    const nested = @as([1001]u8, @splat('[')) ++ @as([1001]u8, @splat(']'));
    const deep = try std.mem.concat(a, u8, &.{ call, "\"x => 1\",\"arguments\":[{\"value\":", &nested, "}]}" });
    try c.expect(deep, refused ++ "Object reference chain is too long\"}");

    try c.expect("Runtime.releaseObject {\"objectId\":\"obj-1\"}", "\"result\":{}");
    try c.expect(call ++ "\"() => 1\",\"objectId\":\"obj-1\"}", refused ++ "Could not find object with given id\"}");
    const other = try c.send("Runtime.evaluate {\"expression\":\"({})\"}");
    try testing.expect(std.mem.indexOf(u8, other, "obj-2") != null);
    try c.engine.navigateHtml("https://site.example/", "");
    try c.expect(call ++ "\"() => 1\",\"objectId\":\"obj-2\"}", refused ++ "Cannot find context with specified id\"}");
}

test "a client can hold more handles than any old limit" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.expect("Runtime.evaluate {\"expression\":\"({ first: 'still here' })\"}", "\"result\":{\"result\":{\"type\":\"object\",\"className\":\"Object\",\"description\":\"Object\",\"objectId\":\"obj-1\"}}");
    for (0..600) |_| _ = try c.send("Runtime.evaluate {\"expression\":\"({})\"}");
    c.engine.state.js.inner.collect();
    try c.expect("Runtime.callFunctionOn {\"functionDeclaration\":\"function() { return this.first }\",\"objectId\":\"obj-1\"}", "\"result\":{\"result\":{\"type\":\"string\",\"value\":\"still here\"}}");
}

test "an answer waits for a promise" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const wait = "Runtime.evaluate {\"awaitPromise\":true,\"returnByValue\":true,\"expression\":";
    const five = "\"result\":{\"result\":{\"type\":\"number\",\"value\":5,\"description\":\"5\"}}";
    try c.expect(wait ++ "\"5\"}", five);
    try c.expect(wait ++ "\"Promise.resolve(5)\"}", five);
    try c.expect(wait ++ "\"({ then(done) { done(5) } })\"}", five);
    try c.expect(wait ++ "\"(async () => { await null; return 5 })()\"}", five);
    // Without the option the promise is the value.
    try c.expect("Runtime.evaluate {\"expression\":\"Promise.resolve(5)\",\"returnByValue\":true}", "\"result\":{\"result\":{\"type\":\"object\",\"value\":{}}}");

    try c.expect(wait ++ "\"new Promise(done => setTimeout(() => done({ late: [1] }), 50))\"}", "later");
    try c.expect("Runtime.callFunctionOn {\"awaitPromise\":true,\"functionDeclaration\":\"() => new Promise((_, no) => setTimeout(() => no('why'), 20))\"}", "later");
    try c.expectHeard("");
    try testing.expectEqual(0, c.engine.devtoolsEventCount());
    c.engine.state.js.inner.collect();
    _ = try c.engine.tickTimers(20);
    try testing.expectEqual(1, c.engine.devtoolsEventCount());
    try c.expectHeard("answer 7 \"result\":{\"result\":{\"type\":\"string\",\"value\":\"why\"},\"exceptionDetails\":{\"exceptionId\":1,\"text\":\"Uncaught (in promise)\",\"lineNumber\":0,\"columnNumber\":0,\"exception\":{\"type\":\"string\",\"value\":\"why\"}}}}\n");
    _ = try c.engine.tickTimers(30);
    try c.expectHeard("answer 7 \"result\":{\"result\":{\"type\":\"object\",\"value\":{\"late\":[1]}}}}\n");
}

test "a new document ends the wait for a promise" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.expect("Runtime.evaluate {\"awaitPromise\":true,\"expression\":\"new Promise(() => {})\"}", "later");
    try c.expect("Runtime.evaluate {\"awaitPromise\":true,\"expression\":\"new Promise(done => { window.done = done })\"}", "later");
    _ = try c.engine.evalJs("done('in time')");
    try c.engine.navigateHtml("https://site.example/", "");
    try c.expectHeard(
        \\answer 7 "result":{"result":{"type":"string","value":"in time"}}}
        \\answer 7 "error":{"code":-32000,"message":"Inspected target navigated or closed"}}
        \\
    );
}

test "answers stay when the events are too many" {
    var c: Client = try .init(.{ .limits = .{ .max_devtools_events = 4 } });
    defer c.deinit();
    const queue = &c.engine.state.devtools.events;
    _ = try c.send("Runtime.enable");
    try c.expectHeard("Runtime.executionContextCreated 1 ://\n");
    try queue.pushAnswer(try testing.allocator.dupe(u8, "{\"id\":1,\"result\":{}}"));
    try queue.push("Page.first", "{}");
    try queue.pushSpare("Page.spare", "{}");
    for ([_][]const u8{ "Page.second", "Page.third", "Page.fourth" }) |event| try queue.push(event, "{}");
    try c.expectHeard("answer 1 \"result\":{}}\nPage.second\nPage.third\nPage.fourth\n");
}

test "what a script throws" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const start = "\"result\":{\"result\":{\"type\":\"object\",\"subtype\":\"error\",\"className\":\"";
    const details = "\"},\"exceptionDetails\":{\"exceptionId\":";
    const rest = ",\"text\":\"Uncaught\",\"lineNumber\":0,\"columnNumber\":0,\"exception\":{\"type\":\"object\",\"subtype\":\"error\",\"className\":\"";
    try c.expect("Runtime.evaluate {\"expression\":\"throw new TypeError('mine')\",\"returnByValue\":true}", start ++ "TypeError\",\"description\":\"TypeError: mine\",\"objectId\":\"obj-1" ++ details ++ "1" ++ rest ++ "TypeError\",\"description\":\"TypeError: mine\",\"objectId\":\"obj-2\"}}}");
    const syntax = try c.send("Runtime.evaluate {\"expression\":\"1 +\"}");
    try testing.expectEqualStrings(start ++ "SyntaxError\"", syntax[0 .. start.len + "SyntaxError\"".len]);
    // A page finds nothing of it, and its jobs go on.
    try c.value("window.jobs = 0; '' + jobs", "0");
    _ = try c.send("Runtime.evaluate {\"expression\":\"Promise.resolve().then(() => jobs++); throw 1\"}");
    try c.value("'' + jobs", "1");
}

test "a script of a client may leave the page" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.addRoute("https://site.example/two", "<title>two</title>");
    try c.engine.navigateHtml("https://site.example/", "<title>one</title>");
    try c.expect("Runtime.evaluate {\"expression\":\"location.href = '/two'; ({ title: document.title })\",\"returnByValue\":true}", "\"result\":{\"result\":{\"type\":\"object\",\"value\":{\"title\":\"one\"}}}");
    try c.value("document.title", "two");
}

test "the properties of a handle" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const a = c.arena.allocator();
    _ = try c.send("Runtime.evaluate {\"expression\":\"window.ran = 0; class Up { get up() { ran++; return 1 } }; class Own extends Up { constructor() { super(); this.a = 1; this[Symbol('s')] = 2 } get b() { ran++ } }; new Own\"}");
    const Seen = struct {
        fn of(arena: std.mem.Allocator, answer: []const u8) ![]const u8 {
            const parsed = try std.json.parseFromSliceLeaky(std.json.Value, arena, try std.fmt.allocPrint(arena, "{{{s}}}", .{answer}), .{});
            var out: std.ArrayList(u8) = .empty;
            const result = parsed.object.get("result").?.object;
            for (result.get("result").?.array.items) |item| {
                const p = item.object;
                try out.print(arena, "{s}{s}{s}{s} ", .{
                    p.get("name").?.string,
                    if (p.get("isOwn").?.bool) "" else "^",
                    if (p.get("get") != null) "()" else "",
                    if (p.get("enumerable").?.bool) "" else "-",
                });
            }
            return out.items;
        }
    };
    const properties = "Runtime.getProperties {\"objectId\":\"obj-1\"";
    try testing.expectEqualStrings("a Symbol(s) ", try Seen.of(a, try c.send(properties ++ ",\"ownProperties\":true}")));
    const all = try Seen.of(a, try c.send(properties ++ "}"));
    try testing.expectEqualStrings("a Symbol(s) constructor^- b^()- up^()- ", all[0..@min(all.len, 39)]);
    const accessors = try Seen.of(a, try c.send(properties ++ ",\"accessorPropertiesOnly\":true}"));
    try testing.expectEqualStrings("b^()- up^()- ", accessors[0..@min(accessors.len, 13)]);
    try c.value("'' + ran", "0");

    _ = try c.send("Runtime.evaluate {\"expression\":\"['x']\"}");
    const list = try c.send("Runtime.getProperties {\"objectId\":\"obj-99\",\"ownProperties\":true}");
    try testing.expectEqualStrings("\"error\":{\"code\":-32000,\"message\":\"Could not find object with given id\"}", list);
}

const busy = [_][]const u8{
    "Runtime.evaluate {\"expression\":\"window.made = { list: [1, { deep: 'x' }], get now() { return { fresh: [2] } } }; made\"}",
    "Runtime.callFunctionOn {\"functionDeclaration\":\"function(a, b) { return [this.list, a, b, String(b)] }\",\"objectId\":\"obj-1\",\"arguments\":[{\"value\":{\"a\":[1,{\"b\":\"c\"}]}},{\"unserializableValue\":\"7n\"}]}",
    "Runtime.evaluate {\"expression\":\"made\",\"returnByValue\":true}",
    "Runtime.getProperties {\"objectId\":\"obj-1\",\"ownProperties\":true}",
    "Runtime.evaluate {\"expression\":\"throw new Error('x')\"}",
    "Runtime.evaluate {\"expression\":\"(async () => { await null; return { a: 1 } })()\",\"awaitPromise\":true,\"returnByValue\":true}",
    "Runtime.evaluate {\"expression\":\"new Promise(done => setTimeout(() => done({ b: 1 }), 0))\",\"awaitPromise\":true}",
};

fn answersOf(c: *Client) ![]const u8 {
    var all: std.ArrayList(u8) = .empty;
    for (busy) |message| {
        try all.print(c.arena.allocator(), "{s}\n", .{try c.send(message)});
        _ = try c.engine.tickTimers(1);
        try all.appendSlice(c.arena.allocator(), try c.heard());
    }
    return all.items;
}

test "the answers with a collection wherever one is possible" {
    var plain: Client = try .init(.{});
    defer plain.deinit();
    const expected = try answersOf(&plain);
    const last = "\nlater\nanswer 7 \"result\":{\"result\":{\"type\":\"object\",\"className\":\"Object\"";
    const at = std.mem.lastIndexOf(u8, expected, "\nlater\n") orelse 0;
    try testing.expectEqualStrings(last, expected[at..][0..@min(last.len, expected.len - at)]);
    var stressed: Client = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = true } } } });
    defer stressed.deinit();
    try testing.expectEqualStrings(expected, try answersOf(&stressed));
}

test "a message that runs out of memory leaves the engine usable" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{});
    var c: Client = try .initWith(failing.allocator(), .{});
    defer c.deinit();
    const a = c.arena.allocator();
    for (busy) |message| {
        const cut = std.mem.indexOfScalar(u8, message, ' ').?;
        const text = try std.fmt.allocPrint(a, "{{\"id\":7,\"method\":\"{s}\",\"params\":{s}}}", .{ message[0..cut], message[cut + 1 ..] });
        var at: usize = 0;
        while (true) : (at += 1) {
            failing.fail_index = failing.alloc_index + at;
            const result = c.engine.devtoolsDispatch(failing.allocator(), text);
            _ = c.engine.tickTimers(1) catch |err| if (err != error.OutOfMemory) return err;
            while (c.engine.popDevToolsEvent()) |event| failing.allocator().free(event);
            const was_short = failing.has_induced_failure;
            failing.fail_index = std.math.maxInt(usize);
            failing.has_induced_failure = false;
            if (result) |answer| {
                failing.allocator().free(answer);
            } else |err| try testing.expectEqual(error.OutOfMemory, err);
            // The answer to what waits comes once there is memory.
            while (c.engine.popDevToolsEvent()) |event| failing.allocator().free(event);
            if (!was_short) break;
        }
    }
    try c.expect("Runtime.evaluate {\"expression\":\"1\"}", "\"result\":{\"result\":{\"type\":\"number\",\"value\":1,\"description\":\"1\"}}");
}

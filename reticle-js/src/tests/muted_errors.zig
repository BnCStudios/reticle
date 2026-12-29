//! Which uncaught exceptions belong to a script whose errors the page may not see.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

const Page = struct {
    engine: js.Engine,

    fn init(muted: []const u8) !Page {
        var engine = try js.Engine.init(testing.allocator, .{ .heap = .{ .stress = true } });
        errdefer engine.deinit();
        engine.setCodePolicy(js.CodePolicy.always);
        _ = try engine.eval("var own = () => { throw new Error('own'); }, churn = () => { for (let i = 0; i < 4; i++) ({ i }); };");
        _ = try engine.evalFrom(muted, .{ .has_muted_errors = true });
        try engine.drainMicrotasks();
        return .{ .engine = engine };
    }

    /// `source` throws. Says whether the page may see what.
    fn expect(self: *Page, source: []const u8, is_muted: bool) !void {
        const vm = &self.engine.inner;
        errdefer std.debug.print("{s}\n", .{source});
        try testing.expectError(error.JsException, self.engine.eval(source));
        try testing.expectEqual(is_muted, vm.isMuted(vm.thrown.?));
        vm.thrown = null;
    }

    fn call(self: *Page, name: []const u8, is_muted: bool) !void {
        const vm = &self.engine.inner;
        const function = (try vm.getGlobal(name)).?;
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectError(error.JsException, vm.callVisible(function, .undefined, &.{}));
        try testing.expectEqual(is_muted, vm.isMuted(vm.thrown.?));
        vm.thrown = null;
    }
};

test "the script that throws decides whether its errors are muted" {
    var page = try Page.init(
        \\var secret = () => { throw new Error('secret'); }, missing = () => alice_9120, call = (f) => f();
        \\var text = () => (0, eval)('alice_9120'), made = new Function('alice_9120'), direct = () => eval('() => alice_9120')();
        \\var number = () => { throw 7; }, nan = () => { throw NaN; };
        \\var last = () => { try { call(own); } catch { } throw 7; };
        \\var cleaned = () => { try { missing(); } finally { churn(); } };
        \\var native = () => JSON.parse('alice'), list = () => [1].forEach(missing);
        \\var steps = function* () { yield 1; alice_9120; }, stepped = () => { for (const x of steps()); };
        \\class Field { static f = 1; x = alice_9120; }; var field = () => new Field();
    );
    defer page.engine.deinit();
    for ([_][]const u8{ "secret", "missing", "text", "made", "direct", "number", "nan", "last", "cleaned", "native", "list", "stepped", "field" }) |name| try page.call(name, true);
    try page.call("own", false);
    try page.expect("own()", false);
    try page.expect("missing()", true);
    // What a library of another origin calls is still the page's own.
    try page.expect("call(own)", false);
    try page.expect("call(() => call(own))", false);
    // The page has seen it already.
    try page.expect("try { secret(); } catch (e) { throw e; }", false);
    try page.expect("try { number(); } catch { } throw 7", false);
    try page.expect("eval('alice_9120')", false);
    try page.expect("own()", false);
}

test "an error in the syntax of a muted script is thrown like the others" {
    var page = try Page.init("");
    defer page.engine.deinit();
    const vm = &page.engine.inner;
    for ([_][]const u8{ "alice 9120", "break;" }) |source| {
        try testing.expectError(error.JsException, page.engine.evalFrom(source, .{ .has_muted_errors = true }));
        try testing.expectEqualStrings("SyntaxError", vm.thrown.?.err.name);
        try testing.expect(vm.isMuted(vm.thrown.?));
    }
    vm.thrown = null;
    try testing.expectError(error.InvalidSyntax, page.engine.eval("alice 9120"));
}

test "nobody hears of a promise that a muted script rejects" {
    var page = try Page.init(
        \\var fail = async () => { alice_9120; }, later = async () => { await 1; churn(); throw 7; };
        \\fail(); later(); Promise.reject(7); new Promise(() => { alice_9120; }); Promise.resolve().then(() => { alice_9120; });
        \\(async function* () { churn(); alice_9120; })().next(); (async () => { await Promise.reject(7); })();
    );
    defer page.engine.deinit();
    try testing.expectEqual(0, page.engine.unhandledRejections().len);
    _ = try page.engine.eval("later(); fail(); Promise.reject(1); (async () => { await 1; throw 2; })(); Promise.resolve().then(() => { throw 3; }); (async () => { await later(); })();");
    try page.engine.drainMicrotasks();
    const heard = page.engine.unhandledRejections();
    try testing.expectEqual(4, heard.len);
    var sum: f64 = 0;
    for (heard) |reason| sum += reason.number;
    try testing.expectEqual(1 + 2 + 3 + 7, sum);
}

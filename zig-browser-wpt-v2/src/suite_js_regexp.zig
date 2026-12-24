const std = @import("std");
const js = @import("js_v2");
const suite_js_language = @import("suite_js_language.zig");
const runner = @import("runner.zig");

const evalBool = suite_js_language.evalBool;
const expect = runner.expect;

pub fn testRegExpLiteralAndExec(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const re = new RegExp("^foo[0-9]+$");
        \\re.test("foo42") && !re.test("bar42")
    );
    try expect(ok);
}

pub fn testRegExpLiteralsAndDivisionDisambiguation(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const a = 20;
        \\const b = 4;
        \\const q = a / b / 2;
        \\const r = /foo[0-9]+/gi;
        \\const r2 = new RegExp(r);
        \\const slashInClass = /[/]ok/.test("/ok");
        \\q === 2.5 &&
        \\r instanceof RegExp &&
        \\r.source === "foo[0-9]+" &&
        \\r.flags === "gi" &&
        \\r.global === true &&
        \\r.ignoreCase === true &&
        \\r.multiline === false &&
        \\r.toString() === "/foo[0-9]+/gi" &&
        \\r2.source === r.source &&
        \\r2.flags === r.flags &&
        \\r.test("FOO7") &&
        \\slashInClass
    );
    try expect(ok);
}

pub fn testRegExpExecCapturesAndGlobalLastIndex(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const m = /(\w+)=(\d+)(?::(\w+))?/.exec("pre key=42 post");
        \\const singleOk = m !== null &&
        \\  m[0] === "key=42" &&
        \\  m[1] === "key" &&
        \\  m[2] === "42" &&
        \\  m[3] === undefined &&
        \\  m.index === 4 &&
        \\  m.input === "pre key=42 post";
        \\const g = /\d+/g;
        \\const first = g.exec("a10 b200 c3");
        \\const idx1 = g.lastIndex;
        \\const second = g.exec("a10 b200 c3");
        \\const idx2 = g.lastIndex;
        \\const third = g.exec("a10 b200 c3");
        \\const fourth = g.exec("a10 b200 c3");
        \\singleOk &&
        \\first[0] === "10" && idx1 === 3 &&
        \\second[0] === "200" && idx2 === 8 &&
        \\third[0] === "3" &&
        \\fourth === null &&
        \\g.lastIndex === 0
    );
    try expect(ok);
}

pub fn testRegExpStringMatchReplaceSplit(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const matched = "x1 y22 z333".match(/\d+/g);
        \\const matchSingle = "id=99".match(/id=(\d+)/);
        \\const replaced = "John Smith".replace(/(\w+)\s+(\w+)/, "$2, $1 ($& $$)");
        \\const replacedFn = "a1 b2 c3".replace(/\d+/g, (m) => String(Number(m) * 10));
        \\const parts = "one, two;  three".split(/[,;]\s*/);
        \\const partsLimit = "a-b-c-d".split(/-/, 2);
        \\const partsCap = "a1b2c".split(/(\d)/);
        \\matched.join(",") === "1,22,333" &&
        \\matchSingle[1] === "99" &&
        \\replaced === "Smith, John (John Smith $)" &&
        \\replacedFn === "a10 b20 c30" &&
        \\parts.join("|") === "one|two|three" &&
        \\partsLimit.join("|") === "a|b" &&
        \\partsCap.join("|") === "a|1|b|2|c"
    );
    try expect(ok);
}

pub fn testRegExpFlagsAnchorsLazyBoundaries(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\const ml = /^bar$/m.test("foo\nbar\nbaz") && !/^bar$/.test("foo\nbar\nbaz");
        \\const ds = /^a.b$/s.test("a\nb") && !/^a.b$/.test("a\nb");
        \\const wb = /\bcat\b/.test("the cat sat") && !/\bcat\b/.test("scatter");
        \\const lazy = /<.+?>/.exec("<a><b>")[0] === "<a>";
        \\const greedy = /<.+>/.exec("<a><b>")[0] === "<a><b>";
        \\const boundedLazy = /a{2,4}?/.exec("aaaaa")[0] === "aa";
        \\const altClass = /(?:red|blue)-[^0-9]+/i.test("BLUE-sky");
        \\ml && ds && wb && lazy && greedy && boundedLazy && altClass
    );
    try expect(ok);
}

pub fn testRegExpInvalidSyntaxErrors(allocator: std.mem.Allocator) !void {
    const ok = try evalBool(allocator,
        \\function throwsSyntax(fn) {
        \\  try { fn(); return false; } catch (e) { return e.name === "SyntaxError"; }
        \\}
        \\throwsSyntax(() => new RegExp("[unclosed")) &&
        \\throwsSyntax(() => new RegExp("(abc")) &&
        \\throwsSyntax(() => new RegExp("*bad")) &&
        \\throwsSyntax(() => new RegExp("a{5,2}")) &&
        \\throwsSyntax(() => new RegExp("a{100000}")) &&
        \\throwsSyntax(() => new RegExp("abc", "z")) &&
        \\throwsSyntax(() => new RegExp("abc", "gg"))
    );
    try expect(ok);
}

pub fn testRegExpRedosStepBudget(allocator: std.mem.Allocator) !void {
    var compiled = try js.regexp.compile(allocator, "(a+)+$", "");
    defer compiled.deinit(allocator);
    const direct_res = js.regexp.exec(
        allocator,
        &compiled,
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!",
        0,
        .{ .max_steps = 5_000, .max_backtrack_depth = 256 },
    );
    try expect(direct_res == error.RegExpBudgetExceeded);

    var eng = try js.Engine.init(allocator, .{
        .regexp = .{ .max_steps = 5_000, .max_backtrack_depth = 256 },
    });
    defer eng.deinit();
    const vm_res = eng.eval(
        \\try {
        \\  /(a+)+$/.test("aaaaaaaaaaaaaaaaaaaaaaaaaaaa!");
        \\} catch (e) {
        \\  "caught"
        \\}
    );
    try expect(vm_res == error.RegExpBudgetExceeded);
}

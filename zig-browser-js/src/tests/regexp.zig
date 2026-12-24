const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

test "RegExp constructor, literals, flags, properties, and division disambiguation" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\const r1 = new RegExp("^foo[0-9]+$");
        \\const r2 = /bar\/baz/mgi;
        \\const r3 = new RegExp(r2);
        \\const r4 = new RegExp("", "s");
        \\const divRes = 24 / 4 / 2;
        \\const afterExpr = (10 + 2) / 3;
        \\r1.test("foo42") &&
        \\!r1.test("foo") &&
        \\!r1.test("xfoo42") &&
        \\r1.source === "^foo[0-9]+$" &&
        \\r1.flags === "" &&
        \\r1.global === false &&
        \\r1 instanceof RegExp &&
        \\r2.flags === "gim" &&
        \\r2.global === true &&
        \\r2.ignoreCase === true &&
        \\r2.multiline === true &&
        \\r2.dotAll === false &&
        \\r2.test("BAR/baz") &&
        \\r2.lastIndex === 7 &&
        \\!r2.test("BAR/baz") &&
        \\r2.lastIndex === 0 &&
        \\r3.source === r2.source &&
        \\r3.flags === "gim" &&
        \\r4.source === "(?:)" &&
        \\r4.dotAll === true &&
        \\r4.toString() === "/(?:)/s" &&
        \\divRes === 3 &&
        \\afterExpr === 4
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "RegExp exec captures, anchors, classes, quantifiers, and alternation" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\const kv = /(\w+)\s*=\s*(\d+)(?::([a-z]+))?/;
        \\const m1 = kv.exec("  port = 8080  ");
        \\const m2 = kv.exec("host=443:tls");
        \\
        \\// Global exec stepping
        \\const g = /\d+/g;
        \\const nums = [];
        \\let cur;
        \\while ((cur = g.exec("a10b200c3")) !== null) {
        \\  nums.push(cur[0] + "@" + cur.index);
        \\}
        \\
        \\// Multiline & dotAll
        \\const ml = /^line\d$/m;
        \\const dotNoS = /a.b/;
        \\const dotS = /a.b/s;
        \\
        \\// Greedy vs lazy & {m,n}
        \\const greedy = /<.+>/.exec("<a><b>")[0];
        \\const lazy = /<.+?>/.exec("<a><b>")[0];
        \\const exact = /^a{2,4}$/;
        \\const lazyRange = /a{2,4}?/.exec("aaaaa")[0];
        \\
        \\// Alternation, negated case-insensitive class, word boundaries, escapes
        \\const alt = /^(?:cat|dog|bird)$/;
        \\const negI = /^[^a]+$/i;
        \\const wb = /\bfoo\b/;
        \\const esc = /^\x41\t\n\D\W\S$/;
        \\
        \\// Zero-width loop safety
        \\const zw = /(a*)*/.exec("aaa")[0];
        \\
        \\m1[0] === "port = 8080" &&
        \\m1[1] === "port" &&
        \\m1[2] === "8080" &&
        \\m1[3] === undefined &&
        \\m1.index === 2 &&
        \\m1.input === "  port = 8080  " &&
        \\m2[1] === "host" &&
        \\m2[2] === "443" &&
        \\m2[3] === "tls" &&
        \\nums.join(",") === "10@1,200@4,3@8" &&
        \\g.lastIndex === 0 &&
        \\ml.test("first\nline2\nlast") &&
        \\!dotNoS.test("a\nb") &&
        \\dotS.test("a\nb") &&
        \\greedy === "<a><b>" &&
        \\lazy === "<a>" &&
        \\exact.test("aa") &&
        \\exact.test("aaaa") &&
        \\!exact.test("a") &&
        \\!exact.test("aaaaa") &&
        \\lazyRange === "aa" &&
        \\alt.test("dog") &&
        \\!alt.test("fish") &&
        \\negI.test("xyz") &&
        \\!negI.test("xAz") &&
        \\wb.test("say foo bar") &&
        \\!wb.test("foobar") &&
        \\esc.test("A\t\nZ!#") &&
        \\zw === "aaa"
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "String.prototype match, replace, and split with RegExp" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\const mSingle = "id=42".match(/(\w+)=(\d+)/);
        \\const mGlobal = "a1 b22 c333".match(/\d+/g);
        \\const mNone = "abc".match(/\d+/g);
        \\
        \\const r1 = "foo-12 bar-34".replace(/(\w+)-(\d+)/, "$2:$1");
        \\const r2 = "foo-12 bar-34".replace(/(\w+)-(\d+)/g, "[$&=>$2/$1/$$]");
        \\const r3 = "a1b2c3".replace(/\d/g, (m, off) => String(Number(m) * 10 + off));
        \\
        \\const s1 = "one, two;  three ,four".split(/\s*[,;]\s*/);
        \\const s2 = "a1b2c".split(/(\d)/);
        \\const s3 = "a,b,c,d".split(/,/, 2);
        \\
        \\mSingle[0] === "id=42" &&
        \\mSingle[1] === "id" &&
        \\mSingle[2] === "42" &&
        \\mSingle.index === 0 &&
        \\mGlobal.join("|") === "1|22|333" &&
        \\mNone === null &&
        \\r1 === "12:foo bar-34" &&
        \\r2 === "[foo-12=>12/foo/$] [bar-34=>34/bar/$]" &&
        \\r3 === "a11b23c35" &&
        \\s1.join("|") === "one|two|three|four" &&
        \\s2.join("|") === "a|1|b|2|c" &&
        \\s3.join("|") === "a|b"
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "RegExp groups with names, indices and the sticky flag" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();

    const ok = try eng.eval(
        \\const date = /(?<y>\d+)-(?<m>\d+)(?<d>-\d+)?/;
        \\const m = date.exec("on 2024-12");
        \\const plain = /a(b)?/.exec("a");
        \\const either = /(?<x>a)|(?<x>b)/.exec("b").groups;
        \\const at = /b(?<c>c)(d)?/d.exec("abc").indices;
        \\const y = /a/y;
        \\const first = y.test("ab"), after = y.lastIndex, second = y.test("ab");
        \\let seen;
        \\"k=v".replace(/(?<key>\w)=/, (...args) => { seen = args[args.length - 1].key; return ""; });
        \\
        \\m.groups.y === "2024" && m.groups.m === "12" && "d" in m.groups && m.groups.d === undefined &&
        \\Object.keys(m.groups).join() === "y,m,d" && Object.getPrototypeOf(m.groups) === null &&
        \\Object.keys(m).join() === "0,1,2,3,index,input,groups" &&
        \\"groups" in plain && plain.groups === undefined && plain.indices === undefined &&
        \\Object.keys(either).join() === "x" && either.x === "b" &&
        \\at[0].join() === "1,3" && at[1].join() === "2,3" && at[2] === undefined && at.groups.c === at[1] &&
        \\first && after === 1 && !second && y.lastIndex === 0 &&
        \\y.sticky && y.flags === "y" && new RegExp("a", "yusmigd").flags === "dgimsuy" && /a/d.hasIndices &&
        \\"2024-12".replace(date, "$<m>/$<y>$<d>$<none>") === "12/2024" &&
        \\"ab".replace(/a/, "$<x>") === "$<x>b" &&
        \\seen === "k"
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "a pattern that needs properties of characters throws when it is reached" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const ok = try eng.eval(
        \\let thrown = 0;
        \\try { /\p{L}/u; } catch (e) { if (e instanceof SyntaxError) thrown++; }
        \\thrown === 1 && /\p{2}/.test("pp")
    );
    try testing.expect(ok == .bool_val and ok.bool_val);
}

test "RegExp invalid syntax and adversarial step budget enforcement" {
    // Invalid syntax and flags throw SyntaxError in JS.
    {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const ok = try eng.eval(
            \\function catchesSyntax(fn) {
            \\  try { fn(); return false; } catch (e) { return e.name === "SyntaxError"; }
            \\}
            \\catchesSyntax(() => new RegExp("[unclosed")) &&
            \\catchesSyntax(() => new RegExp("(abc")) &&
            \\catchesSyntax(() => new RegExp("*bad")) &&
            \\catchesSyntax(() => new RegExp("a{5,2}")) &&
            \\catchesSyntax(() => new RegExp("abc", "z")) &&
            \\catchesSyntax(() => new RegExp("abc", "gg")) &&
            \\catchesSyntax(() => new RegExp("(?<a>.)(?<a>.)")) &&
            \\!new RegExp("a{100000}").test("aaa")
        );
        try testing.expect(ok == .bool_val and ok.bool_val);
    }

    // Direct engine budget enforcement on catastrophic backtracking pattern.
    {
        var compiled = try js.regexp.compile(testing.allocator, "(a+)+$", "");
        defer compiled.deinit(testing.allocator);
        try testing.expectError(
            error.RegExpBudgetExceeded,
            js.regexp.exec(testing.allocator, &compiled, "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!", 0, .{
                .max_steps = 5_000,
                .max_backtrack_depth = 256,
            }),
        );
    }

    // JS VM budget enforcement is fail-closed and non-catchable.
    {
        var eng = try js.Engine.init(testing.allocator, .{
            .regexp = .{ .max_steps = 5_000, .max_backtrack_depth = 256 },
        });
        defer eng.deinit();
        try testing.expectError(
            error.RegExpBudgetExceeded,
            eng.eval(
                \\try {
                \\  /(a+)+$/.test("aaaaaaaaaaaaaaaaaaaaaaaaaaaa!");
                \\} catch (e) {
                \\  "should-not-catch";
                \\}
            ),
        );
    }
}

fn regexpOomWorkload(allocator: std.mem.Allocator) anyerror!void {
    var compiled = try js.regexp.compile(allocator, "^([a-z]+)-(\\d{1,3}|foo)$", "i");
    defer compiled.deinit(allocator);
    const m = try js.regexp.exec(allocator, &compiled, "Bar-42", 0, .{});
    try testing.expect(m != null);

    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\const r = /(\w+)=(\d+)/g;
        \\"x=1 y=2".replace(r, "$2:$1").split(/\s+/).join(",");
    );
    try testing.expect(res == .string);
    try testing.expectEqualStrings("1:x,2:y", res.string.bytes);
}

test "RegExp FailingAllocator OOM sweep has zero leaks" {
    try testing.checkAllAllocationFailures(testing.allocator, regexpOomWorkload, .{});
}

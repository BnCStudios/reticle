//! `RegExp.prototype` and the string methods that call it, as script sees them.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

/// Every line is a source and the text of its result. A function `name` that gives the
/// name of what a function throws is there already.
fn expectTexts(cases: []const [2][]const u8) !void {
    for (cases) |case| {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        _ = try eng.eval("function name(f) { try { f(); } catch (e) { return e.name; } return 'nothing'; }");
        const res = eng.eval(case[0]) catch |err| {
            std.debug.print("{s}\nfailed: {t}\n", .{ case[0], err });
            return err;
        };
        const text = try eng.inner.valueToString(res);
        testing.expectEqualStrings(case[1], text.bytes) catch |err| {
            std.debug.print("in: {s}\n", .{case[0]});
            return err;
        };
    }
}

test "the flags and the source are accessors of the prototype" {
    try expectTexts(&.{
        .{ "Object.getOwnPropertyNames(/a/g).join()", "lastIndex" },
        .{ "const d = Object.getOwnPropertyDescriptor(RegExp.prototype, 'sticky'); d.get.name + d.set + d.enumerable + d.configurable", "get stickyundefinedfalsetrue" },
        .{ "const p = RegExp.prototype; [p.global, p.source, p.flags, String(p)].join('|')", "|(?:)||/(?:)/" },
        .{ "const get = Object.getOwnPropertyDescriptor(RegExp.prototype, 'global').get; name(() => get.call({}))", "TypeError" },
        .{ "const get = Object.getOwnPropertyDescriptor(RegExp.prototype, 'flags').get; get.call({ global: 1, sticky: 'x', hasIndices: true, dotAll: 0 })", "dgy" },
        .{ "const r = /a/; Object.defineProperty(r, 'global', { value: true }); r.flags", "g" },
        .{ "RegExp.prototype.toString.call({ source: 'x', flags: 'yz' })", "/x/yz" },
        .{ "[new RegExp('/').source, new RegExp('[/]').source, new RegExp('\\n').source, new RegExp('').source, new RegExp('\\\\/').source].join()", "\\/,[/],\\n,(?:),\\/" },
        .{ "String(new RegExp('\\u2028', 'gim'))", "/\\u2028/gim" },
        .{ "Object.prototype.toString.call(/a/) + Object.prototype.toString.call(RegExp.prototype)", "[object RegExp][object Object]" },
    });
}

test "making a regular expression from another" {
    try expectTexts(&.{
        .{ "const a = /x/gi; [RegExp(a) === a, new RegExp(a) === a, String(new RegExp(a)), String(new RegExp(a, 'm')), String(RegExp(a, ''))].join()", "true,false,/x/gi,/x/m,/x/" },
        .{ "const like = { source: 'q', flags: 'y', [Symbol.match]: true }; String(new RegExp(like))", "/q/y" },
        .{ "const like = { [Symbol.match]: true, constructor: RegExp }; RegExp(like) === like", "true" },
        .{ "const a = /x/; a[Symbol.match] = false; RegExp(a) === a", "false" },
        .{ "class R extends RegExp { get extra() { return 1; } } const r = new R('b', 'g'); [r instanceof R, r.extra, r.test('abc'), r.lastIndex].join()", "true,1,true,2" },
        // The prototype is read after the source of the pattern and before it becomes a string.
        .{ "const log = []; const like = { [Symbol.match]: true, get source() { log.push('source'); return { toString() { log.push('text'); return 'a'; } }; }, flags: '' }; const T = new Proxy(function () {}, { get(t, k) { log.push(k); return Array.prototype; } }); const r = Reflect.construct(RegExp, [like], T); log.join() + (Object.getPrototypeOf(r) === Array.prototype)", "source,prototype,texttrue" },
        .{ "RegExp[Symbol.species] === RegExp && RegExp.length", "2" },
        .{ "const r = /a/g; r.lastIndex = 3; [r.compile('b', 'i') === r, r.lastIndex, String(r), r.test('B')].join()", "true,0,/b/i,true" },
        .{ "const r = /a/; [name(() => r.compile(/b/, 'g')), name(() => r.compile('(')), String(r), name(() => RegExp.prototype.compile.call({}))].join()", "TypeError,SyntaxError,/a/,TypeError" },
    });
}

test "RegExp.escape" {
    try expectTexts(&.{
        .{ "RegExp.escape('a.b*(c)/d')", "\\x61\\.b\\*\\(c\\)\\/d" },
        .{ "RegExp.escape('_1-2, \\n\\t')", "_1\\x2d2\\x2c\\x20\\n\\t" },
        .{ "RegExp.escape('\\u2028\\ud800\\u{1F600}\\u00a0')", "\\u2028\\ud800\u{1F600}\\xa0" },
        .{ "const s = '^$\\\\.*+?()[]{}|/ -\\u{1F600}9'; new RegExp('^' + RegExp.escape(s) + '$', 'u').test(s)", "true" },
        .{ "name(() => RegExp.escape(5))", "TypeError" },
    });
}

test "lastIndex is an ordinary property" {
    try expectTexts(&.{
        .{ "const r = /a/g; r.lastIndex = { valueOf() { return 1; } }; r.exec('aa').index", "1" },
        .{ "const r = /a/; r.lastIndex = 'x'; r.exec('a'); r.lastIndex", "x" },
        .{ "const r = /a/; let n = 0; r.lastIndex = { valueOf() { n++; return 0; } }; r.exec('a'); n", "1" },
        .{ "const r = /a/g; r.lastIndex = 5; [r.exec('aa'), r.lastIndex].join('|')", "|0" },
        .{ "const r = /a/g; Object.freeze(r); name(() => r.test('b')) + name(() => r.test('a')) + name(() => 'a'.replace(r, 'b'))", "TypeErrorTypeErrorTypeError" },
        .{ "const r = /a/; Object.freeze(r); name(() => r.test('b'))", "nothing" },
        .{ "const r = /b/y; [r.test('ab'), r.lastIndex, (r.lastIndex = 1, r.test('ab')), r.lastIndex].join()", "false,0,true,2" },
        .{ "const r = /b/g; r.lastIndex = { valueOf() { r.compile('a', 'g'); return 0; } }; r.exec('xa').index", "1" },
        .{ "const d = Object.getOwnPropertyDescriptor(/a/, 'lastIndex'); [d.value, d.writable, d.enumerable, d.configurable].join()", "0,true,false,false" },
    });
}

test "a pair is one character only with the flag u" {
    try expectTexts(&.{
        .{ "[/^.$/.test('\\u{1F600}'), /^.$/u.test('\\u{1F600}'), /^..$/.test('\\u{1F600}')].join()", "false,true,true" },
        .{ "const m = /\\ude00/.exec('\\u{1F600}'); m.index + ':' + m[0].length", "1:1" },
        .{ "/\\ude00/u.exec('\\u{1F600}')", "null" },
        .{ "const r = /./gu; r.lastIndex = 1; const m = r.exec('\\u{1F600}x'); [m.index, m[0].length, r.lastIndex].join()", "0,2,2" },
        .{ "'\\u{1F600}'.match(/(?:)/g).length + ':' + '\\u{1F600}'.match(/(?:)/gu).length", "3:2" },
        .{ "'\\u{1F600}'.split(/(?:)/).length + ':' + '\\u{1F600}'.split(/(?:)/u).length", "2:1" },
        .{ "/\\u00e9(.)/d.exec('a\\u00e9b').indices[1].join()", "2,3" },
        .{ "/[\\u{1F600}-\\u{1F64F}]+/u.exec('a\\u{1F601}\\u{1F602}b')[0].length", "4" },
    });
}

test "replacing" {
    try expectTexts(&.{
        .{ "'abcde'.replace(/(b)(c)/, \"[$$|$&|$`|$'|$1|$2|$3|$01|$10|$0|$\")", "a[$|bc|a|de|b|c|$3|b|b0|$0|$de" },
        .{ "'2026-12'.replace(/(?<y>\\d+)-(?<m>\\d+)/, '$<m>/$<y>/$<none>/$<m')", "12/2026//$<m" },
        .{ "'ab'.replace(/(b)/, '$<b>')", "a$<b>" },
        .{ "'abab'.replace(/(?<x>a)(z)?/g, (...a) => JSON.stringify(a))", "[\"a\",\"a\",null,0,\"abab\",{\"x\":\"a\"}]b[\"a\",\"a\",null,2,\"abab\",{\"x\":\"a\"}]b" },
        .{ "'aaa'.replace(/a/y, 'b') + 'aba'.replace(/a/gy, 'c')", "baacba" },
        .{ "'abc'.replace(/x*/g, '-')", "-a-b-c-" },
        .{ "const r = /a/g; r.lastIndex = 2; 'aaa'.replace(r, 'b') + r.lastIndex", "bbb0" },
        .{ "const by = { toString: () => '<$&>' }; ['ab'.replace(/b/, by), 'ab'.replace('b', by), 'ab'.replace(/(?:)/g, 5), 'ab'.replaceAll('a', null)].join()", "a<b>,a<b>,5a5b5,nullb" },
        // A text is searched by units too.
        .{ "const s = '\\u{1F600}'; [s.replace('\\ud83d', 'x') === 'x\\ude00', (s + s).replaceAll('\\ude00', 'x') === '\\ud83dx\\ud83dx', s.replaceAll('', '-') === '-\\ud83d-\\ude00-'].join()", "true,true,true" },
        .{ "const s = '\\u{1F600}'; let all = ''; s.replaceAll('', (_, at, whole) => { all += at + (whole === s ? ' ' : '?'); }); [s.replace('\\ude00', '\\ude01') === '\\u{1F601}', all, 'aaa'.replaceAll('aa', 'b')].join()", "true,0 1 2 ,ba" },
        // `exec` can give anything back.
        .{ "const r = /a/; r.exec = () => ({ index: 1, 0: 'bc', length: 2, 1: 7, groups: { k: 'K' } }); 'abcd'.replace(r, '<$&$1$<k>$\\'>')", "a<bc7Kd>d" },
        .{ "const r = /a/; r.exec = () => ({ index: 99, 0: 'long' }); 'ab'.replace(r, '!')", "ab!" },
        .{ "const r = /a/g; const at = [2, 0, 3]; r.exec = () => at.length ? { index: at.shift(), 0: 'x' } : null; 'abcd'.replace(r, '[$&]')", "ab[x][x]" },
        .{ "const r = /a/; r.exec = () => 5; name(() => 'a'.replace(r, ''))", "TypeError" },
        .{ "let n = 0; const old = RegExp.prototype.exec; RegExp.prototype.exec = function (s) { n++; return old.call(this, s); }; 'aba'.replace(/a/g, 'c') + n", "cbc3" },
        .{ "'a1b2'.replaceAll(/\\d/g, d => d * 2) + name(() => 'a'.replaceAll(/a/, ''))", "a2b4TypeError" },
    });
}

test "splitting" {
    try expectTexts(&.{
        .{ "JSON.stringify('a1b2c'.split(/\\d/)) + JSON.stringify('a1b'.split(/(\\d)(x)?/))", "[\"a\",\"b\",\"c\"][\"a\",\"1\",null,\"b\"]" },
        .{ "JSON.stringify(['a1b2c'.split(/(\\d)/, 2), 'abc'.split(/b/, 0), 'abc'.split(/(?:)/, 2), 'ab'.split(/b/, -1)])", "[[\"a\",\"1\"],[],[\"a\",\"b\"],[\"a\",\"\"]]" },
        .{ "'a12b34c'.split(/(\\d)(\\d)/, 2).join() + 'a12b34c'.split(new (class extends RegExp {})('(\\\\d)(\\\\d)'), 5).join()", "a,1a,1,2,b,3" },
        .{ "JSON.stringify([''.split(/a/), ''.split(/(?:)/), 'aXa'.split(/a/), 'abc'.split(/$/), 'ab'.split(/(?=b)/)])", "[[\"\"],[],[\"\",\"X\",\"\"],[\"abc\"],[\"a\",\"b\"]]" },
        .{ "const r = /b/y; r.lastIndex = 2; 'abcb'.split(r).length + ':' + r.lastIndex", "3:2" },
        // The slow way gives the same.
        .{ "class R extends RegExp {} JSON.stringify(['a1b2c'.split(new R('(\\\\d)')), 'abc'.split(new R('')), ''.split(new R('')), 'a1b2'.split(new R('(\\\\d)'), 2), 'ab'.split(new R('b'))])", "[[\"a\",\"1\",\"b\",\"2\",\"c\"],[\"a\",\"b\",\"c\"],[],[\"a\",\"1\"],[\"a\",\"\"]]" },
        .{ "let seen; const r = /b/i; r.constructor = { [Symbol.species]: function (p, f) { seen = f; return /x/y; } }; 'aBxc'.split(r).join() + seen", "aB,ciy" },
        .{ "const r = /b/; 'abc'.split(r, { valueOf() { r.compile('c'); return 9; } }).join()", "a,c" },
    });
}

test "matching and searching" {
    try expectTexts(&.{
        .{ "JSON.stringify(['abab'.match(/b/g), 'abab'.match(/c/g), 'abab'.match(/b/).index, 'ab'.match(/(?:)/g).length])", "[[\"b\",\"b\"],null,1,3]" },
        .{ "const r = /b/g; r.lastIndex = 7; 'ab'.search(r) + ':' + r.lastIndex + ':' + 'ab'.search(/c/)", "1:7:-1" },
        .{ "const r = /a/g; r.lastIndex = 1; const it = 'aaa'.matchAll(r); r.lastIndex = 0; [...it].map(m => m.index).join() + r.lastIndex", "1,20" },
        .{ "name(() => 'a'.matchAll(/a/)) + [.../a/[Symbol.matchAll]('aa')].length", "TypeError1" },
        .{ "[...'abc'.matchAll(/(?:)/g)].length", "4" },
        .{ "const it = 'a'.matchAll(/a/g); [Object.prototype.toString.call(it), it.next().done, it.next().done, it.next().done].join()", "[object RegExp String Iterator],false,true,true" },
        .{ "const o = { [Symbol.match](s) { return 'm' + s; }, [Symbol.search]: s => 's' + s, [Symbol.split]: (s, n) => s + n, [Symbol.replace]: (s, r) => s + r }; 'x'.match(o) + 'x'.search(o) + 'x'.split(o, 3) + 'x'.replace(o, 'y')", "mxsxx3xy" },
        .{ "'a.b'.match('.')[0] + 'a.b'.search('[.]') + 'undefined'.match(undefined)[0].length", "a10" },
        .{ "delete RegExp.prototype[Symbol.match]; name(() => 'a'.match(/a/))", "TypeError" },
        .{ "const m = /(?<a>x)|(?<b>y)/d.exec('zy'); [Object.keys(m.groups), m.groups.a, m.groups.b, m.indices.groups.b, Object.getPrototypeOf(m.groups)].join('|')", "a,b||y|1,2|" },
    });
}

test "a replacement cannot outgrow the largest string" {
    var eng = try js.Engine.init(testing.allocator, .{ .heap = .{ .max_string_bytes = 10_000 } });
    defer eng.deinit();
    try testing.expectError(error.StringLimitExceeded, eng.eval("'a'.repeat(200).replace(/a/g, '$`$`$&')"));
}

test "script that ends no replacement or split runs out of instructions" {
    for ([_][]const u8{
        "const r = /a/g; r.exec = () => ({ 0: 'x', index: 0 }); 'aa'.replace(r, 'b')",
        "const r = /a/; r.exec = () => ({ length: 1e15, 0: 'x', index: 0 }); 'a'.replace(r, 'b')",
        "const r = /a/; r.constructor = { [Symbol.species]: function () { return { exec() { this.lastIndex = 1; return { length: 1e15 }; } }; } }; 'aa'.split(r)",
    }) |source| {
        var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 200_000 });
        defer eng.deinit();
        if (eng.eval(source)) |_| {
            std.debug.print("ended: {s}\n", .{source});
            return error.TestUnexpectedResult;
        } else |err| switch (err) {
            error.InstructionLimitExceeded, error.HeapLimitExceeded => {},
            else => return err,
        }
    }
}

fn methodsWorkload(allocator: std.mem.Allocator) anyerror!void {
    var eng = try js.Engine.init(allocator, .{});
    defer eng.deinit();
    const res = try eng.eval(
        \\class R extends RegExp {}
        \\const text = "x=1, y=2";
        \\[text.replace(/(?<k>\w)=/g, "$<k>:"), text.replace(new R("\\d", "g"), n => n + n), text.split(new R(", ")).length,
        \\ [...text.matchAll(/\d/dg)].length, text.match(/\w/g).length, RegExp.escape("a b")].join(";")
    );
    try testing.expectEqualStrings("x:1, y:2;x=11, y=22;2;2;4;\\x61\\x20b", res.string.bytes);
}

test "a failed allocation in a method leaks nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, methodsWorkload, .{});
}

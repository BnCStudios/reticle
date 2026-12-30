//! Strings as sequences of UTF-16 units.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

/// Every line must give `true`.
fn expectAll(lines: []const []const u8) !void {
    for (lines) |line| {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const res = eng.eval(line) catch |err| {
            std.debug.print("{s}\nfailed: {s}\n", .{ line, @errorName(err) });
            return err;
        };
        if (res != .bool_val or !res.bool_val) {
            const got = try res.formatAlloc(testing.allocator);
            defer testing.allocator.free(got);
            std.debug.print("{s}\ngave {s}\n", .{ line, got });
            return error.TestUnexpectedResult;
        }
    }
}

test "short string parts and Latin-1 boundaries" {
    try expectAll(&.{
        "'a-a-'.split('-').join(':') === 'a:a:' && 'xx::yy::xx'.split('::', 2).join() === 'xx,yy'",
        "'abc'.concat('def', '', 'ghi') === 'abcdefghi' && 'abcdef'.startsWith('cd', 2) && 'abcabc'.indexOf('bc', 2) === 4",
        "'x\\u0080\\u00ffy'.slice(1,-1) === '\\u0080\\u00ff' && 'x\\u00ff'.indexOf('\\u00ff') === 1",
        "'\\ud83d'.concat('\\ude00') === '\\u{1f600}' && 'a\\u{1f600}b'.split('\\ude00').join() === 'a\\ud83d,b'",
        "var log = ''; 'a'.concat({toString(){log+='1';return 'b'}}, {toString(){log+='2';return 'c'}}) === 'abc' && log === '12'",
        "var sep = {[Symbol.split](s,n){return [s,n]}}; 'abc'.split(sep, 2).join() === 'abc,2'",
    });
}

test "length and indices count units" {
    try expectAll(&.{
        "'a\u{1F600}\u{e9}'.length === 4",
        "'a\u{1F600}'[1] === '\\ud83d' && 'a\u{1F600}'[2] === '\\ude00' && 'a\u{1F600}'[3] === undefined",
        "'\u{e9}\u{20ac}'[1] === '\u{20ac}'",
        "'\u{1F600}'.charCodeAt(0) === 0xD83D && '\u{1F600}'.charCodeAt(1) === 0xDE00 && isNaN('\u{1F600}'.charCodeAt(2))",
        "'x\u{1F600}'.codePointAt(1) === 0x1F600 && 'x\u{1F600}'.codePointAt(2) === 0xDE00 && 'x'.codePointAt(1) === undefined",
        "'\u{e9}\u{1F600}'.at(-1) === '\\ude00' && '\u{e9}'.charAt(0) === '\u{e9}' && '\u{e9}'.charAt(1) === ''",
        "Object.keys('\u{1F600}').join() === '0,1' && Object.keys(new String('\u{1F600}')).join() === '0,1'",
        "new String('\u{e9}\u{e8}')[1] === '\u{e8}' && new String('\u{1F600}').length === 2",
    });
}

test "a pair can be cut and joined" {
    try expectAll(&.{
        "var s = '\u{1F600}'; s.slice(0, 1) + s.slice(1) === s && (s[0] + s[1]).length === 2",
        "'\u{1F600}'.slice(0, 1).length === 1 && '\u{1F600}'.slice(1) === '\\ude00'",
        "'\u{1F600}'.split('').join('') === '\u{1F600}' && '\u{1F600}'.split('').length === 2",
        "['\\ud83d', '\\ude00'].join('') === '\u{1F600}' && `${'\\ud83d'}\\ude00` === '\u{1F600}'",
        "'\\ud83d'.concat('\\ude00') === '\u{1F600}' && '\\ude00\\ud83d'.length === 2",
        "String.fromCharCode(0xD83D, 0xDE00) === '\u{1F600}' && String.fromCharCode(0xD83D).charCodeAt(0) === 0xD83D",
        "'\\u{D83D}\\u{DE00}' === '\u{1F600}' && '\\ud83dx'.length === 2 && '\\ud83d\\ud83d\\ude00'.length === 3",
        "var o = {}; o['\\ud83d' + '\\ude00'] = 1; o['\u{1F600}'] === 1 && Object.keys(o)[0].length === 2",
        "'\\ud83d'.repeat(2).length === 2 && '\\ude00\\ud83d'.repeat(2) === '\\ude00\u{1F600}\\ud83d'",
        "'\\ude00'.padStart(2, '\u{1F600}') === '\u{1F600}' && 'a'.padEnd(4, '\u{1F600}') === 'a\u{1F600}\\ud83d'",
    });
}

test "searches find units" {
    try expectAll(&.{
        "'\u{e9}ab'.indexOf('b') === 2 && '\u{1F600}b'.indexOf('b') === 2 && '\u{1F600}'.indexOf('\\ude00') === 1",
        "'\u{1F600}'.startsWith('\\ud83d') && '\u{1F600}'.endsWith('\\ude00') && !'ab'.startsWith('\u{e9}')",
        "'\u{1F600}'.includes('\\ud83d') && !'ab'.includes('\u{161}') && 'ab'.indexOf('\u{161}') === -1",
        "'abcabc'.indexOf('c', -5) === 2 && 'abc'.indexOf('', 9) === 3 && 'abc'.startsWith('a', -1)",
        "'\u{e9}a\u{e9}a'.lastIndexOf('a') === 3 && 'abab'.lastIndexOf('ab', 1) === 0 && 'ab'.lastIndexOf('c') === -1",
        "'ab'.lastIndexOf('b', NaN) === 1 && 'ab'.lastIndexOf('') === 2 && 'aa'.lastIndexOf('a', -1) === 0",
        "'\u{e9},\u{1F600},'.split(',').length === 3 && 'a,b,c'.split(',', -1).length === 3 && 'ab'.split('', 1).length === 1",
        "var r; try { 'a'.includes(/a/); } catch (e) { r = e.name; } r === 'TypeError'",
        "'\u{e9}xa'.search(/a/) === 2 && /a/.exec('\u{1F600}a').index === 2",
        "'\u{e9}a'.replace(/(?:)/g, '-') === '-\u{e9}-a-' && '\u{e9}\u{1F600}'.replace(/./g, c => c + '|') === '\u{e9}|\\ud83d|\\ude00|' && '\u{1F600}'.replace(/./gu, c => c + '|') === '\u{1F600}|'",
    });
}

test "strings compare by units" {
    try expectAll(&.{
        "'\u{1F600}' < '\u{ffff}' && '\\ud83d' < '\u{1F600}' && '\u{e9}' > 'z'",
        "['\u{ffff}', '\u{1F600}', 'z'].sort().join() === 'z,\u{1F600},\u{ffff}'",
        "'\\ud800' !== '\\ud801' && '\\ud800' !== '\u{fffd}'",
    });
}

test "iteration goes by characters" {
    try expectAll(&.{
        "[...'a\u{1F600}\\ud83d'].length === 3 && [...'\\ude00\u{1F600}'][1] === '\u{1F600}'",
        "new Set('\u{e9}\u{1F600}\u{e9}').size === 2 && Array.from('\u{1F600}').length === 1",
        "var n = 0; for (const c of '\\ud83d\\ud83d\\ude00') n += c.length; n === 3",
    });
}

test "well-formed strings" {
    try expectAll(&.{
        "'\u{1F600}'.isWellFormed() && !'a\\ud83d'.isWellFormed() && 'a'.isWellFormed()",
        "'\\ude00a\\ud83d'.toWellFormed() === '\u{fffd}a\u{fffd}' && '\u{1F600}'.toWellFormed() === '\u{1F600}'",
        "JSON.stringify('\\ud83d') === '\"\\\\ud83d\"' && JSON.stringify('\\ud83d\\ude00') === '\"\u{1F600}\"'",
        "JSON.stringify({ '\\udc00': 'a\\ud7ff\\udfffb' }) === '{\"\\\\udc00\":\"a\\ud7ff\\\\udfffb\"}'",
        "JSON.parse('\"\\\\ud83d\"') === '\\ud83d' && JSON.parse('\"\\\\ud83d\\\\ude00\"') === '\u{1F600}'",
        "JSON.stringify([1], null, '\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}').split('\\n')[1] === '\u{1F600}'.repeat(5) + '1'",
        "var r; try { JSON.parse('\"\\\\u+041\"'); } catch (e) { r = e.name; } r === 'SyntaxError'",
        "String.fromCodePoint(0x1F600, 65, 0xD83D) === '\u{1F600}A\\ud83d'",
        "var r; try { String.fromCodePoint(1.5); } catch (e) { r = e.name; } r === 'RangeError'",
    });
}

test "text that leaves script is well formed" {
    try expectAll(&.{
        "new TextEncoder().encode('a\\ud83d').join() === '97,239,191,189' && new TextEncoder().encode('\u{1F600}').length === 4",
        "new TextEncoder().encodeInto('\\ude00', new Uint8Array(3)).read === 1",
        "new URLSearchParams([['a', '\\ud83d']]).toString() === 'a=%EF%BF%BD'",
        "new URLSearchParams([['a', '\\ud83d']]).get('a') === '\u{fffd}'",
    });
}

test "a searched string is replaced by units" {
    try expectAll(&.{
        "'\u{1F600}'.replace('\\ud83d', 'x') === 'x\\ude00'",
        "'a\u{1F600}b\u{1F600}'.replaceAll('\\ude00', 'x') === 'a\\ud83dxb\\ud83dx'",
        "'\u{1F600}'.replace('\\ude00', '\\ude01') === '\u{1F601}'",
        "'\u{1F600}'.replaceAll('', '-') === '-\\ud83d-\\ude00-'",
        "var at = []; '\u{1F600}'.replaceAll('', (m, i, s) => { at.push(m.length + i + s.length); return ''; }) === '\u{1F600}' && at.join() === '2,3,4'",
        "'a\u{e9}a'.replaceAll('a', (m, i) => m + i) === 'a0\u{e9}a2' && 'aaa'.replaceAll('aa', 'b') === 'ba' && 'abc'.replace('x', 'y') === 'abc'",
        "'abc'.replace('', '-') === '-abc' && ''.replaceAll('', 'x') === 'x' && 'abab'.replace('b', '') === 'aab'",
    });
}

test "bytes are decoded as the Encoding standard says" {
    try expectAll(&.{
        "var d = (...b) => new TextDecoder().decode(new Uint8Array(b)); d(0xED, 0xA0, 0x80) === '\\ufffd\\ufffd\\ufffd'",
        "var d = (...b) => new TextDecoder().decode(new Uint8Array(b)); d(0xED, 0xA0, 0xBD, 0xED, 0xB8, 0x80) === '\\ufffd'.repeat(6)",
        "var d = (...b) => new TextDecoder().decode(new Uint8Array(b)); d(0xED, 0xA0) === '\\ufffd\\ufffd' && d(0xED, 0xA0, 0x41) === '\\ufffd\\ufffdA' && d(0xED) === '\\ufffd' && d(0xED, 0x9F) === '\\ufffd'",
        "var d = (...b) => new TextDecoder().decode(new Uint8Array(b)); d(97, 0xE2, 0x82, 98, 0xF0, 0x9F, 0x98) === 'a\\ufffdb\\ufffd'",
        "var r; try { new TextDecoder('utf-8', { fatal: true }).decode(new Uint8Array([0xED, 0xA0, 0x80])); } catch (e) { r = e.name; } r === 'TypeError'",
    });
}

test "keys of a URLSearchParams record are well formed" {
    try expectAll(&.{
        "var p = new URLSearchParams({ '\\ud800': 'v' }); p.get('\\ufffd') === 'v' && p.get('\\ud800') === 'v' && p.toString() === '%EF%BF%BD=v'",
        "new URLSearchParams({ '\\ud835x': '1', xx: '2', '\\ud83dx': '3' }).toString() === '%EF%BF%BDx=3&xx=2'",
    });
}

test "parts of strings" {
    try expectAll(&.{
        "'a, b, , c'.split(', ').join('|') === 'a|b||c' && 'x--y--'.split('--').length === 3",
        "'\\u00e9--\\u4e2d--z'.split('--', 2).join() === '\\u00e9,\\u4e2d'",
        "'abcdef'.substr(-3, 2) === 'de' && 'abc'.substr(1) === 'bc' && 'abc'.substr(0, -1) === ''",
        "'abc'.substring(2, 0) === 'ab' && 'abc'.slice(2, 1) === '' && 'abc'.slice(-2) === 'bc'",
        "'\\u00a0\\u2003a \\ufeff'.trim() === 'a' && ' a '.trimEnd() === ' a' && ' a '.trimStart() === 'a '",
        "String.prototype.trimLeft === String.prototype.trimStart && String.raw`a\\n${1}` === 'a\\\\n1'",
        "var r; try { String.prototype.slice.call(null); } catch (e) { r = e.name; } r === 'TypeError'",
    });
}

test "text from outside is made well formed or kept" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    try eng.setGlobal("bad", try eng.makeString("a\xFF\xE2\x82"));
    try eng.setGlobal("half", try eng.makeString("\xED\xA0\xBD"));
    try testing.expect((try eng.eval("bad === 'a\\ufffd\\ufffd' && half === '\\ud83d'")).bool_val);
    // So is source text.
    try testing.expect((try eng.eval("var \u{e9}\u{e8} = '\xFF'; \u{e9}\u{e8} === '\\ufffd'")).bool_val);
}

test "units are charged and survive running out of memory" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 300_000, .heap = .{ .max_heap_objects = 1 << 30 } });
    defer eng.deinit();
    _ = try eng.eval("var long = '\u{e9}'.repeat(1 << 20), rest = 'x'.repeat(1 << 20);");
    eng.resetInstructionCount();
    try testing.expectError(error.InstructionLimitExceeded, eng.eval("for (var i = 0; i < 200; i++) long.lastIndexOf('b');"));
    eng.resetInstructionCount();
    try testing.expectError(error.InstructionLimitExceeded, eng.eval("for (var i = 0; i < 1000; i++) long.indexOf('\u{e8}');"));

    var fail_at: usize = 0;
    while (fail_at < 400) : (fail_at += 7) {
        var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = std.math.maxInt(usize) });
        var vm = try js.Engine.init(failing.allocator(), .{});
        defer vm.deinit();
        failing.fail_index = failing.alloc_index + fail_at / 7;
        const src = "var s = '\u{1F600}\u{e9}'.repeat(3000); s.slice(1, -1).padStart(9000, s).split('').length";
        if (vm.eval(src)) |_| {} else |err| try testing.expectEqual(error.OutOfMemory, err);
        failing.fail_index = std.math.maxInt(usize);
        try testing.expectEqual(9000, (try vm.eval(src)).number);
    }
}

test "letter case" {
    try expectAll(&.{
        "'Stra\u{df}e \u{fb01}x \u{149}'.toUpperCase() === 'STRASSE FIX \u{2bc}N'",
        "'\u{c9}\u{130}\u{10400}'.toLowerCase() === '\u{e9}i\u{307}\u{10428}'",
        "'\u{3a3} A\u{3a3} A\u{3a3}B A.\u{3a3}. A\u{3a3}\u{301}b'.toLowerCase() === '\u{3c3} a\u{3c2} a\u{3c3}b a.\u{3c2}. a\u{3c3}\u{301}b'",
        "'\\ud83dA\u{e9}'.toLowerCase() === '\\ud83da\u{e9}' && 'I'.toLocaleLowerCase() === 'i' && 'abc'.toLocaleUpperCase() === 'ABC'",
    });
}

test "a final sigma is found past marks" {
    try expectAll(&.{
        "'A\u{3a3}\\u0345'.toLowerCase() === 'a\u{3c2}\\u0345' && '\\u0345\u{3a3}'.toLowerCase() === '\\u0345\u{3c3}'",
        "'\\u0345\u{3a3} A\\u0345\u{3a3} A\u{3a3}\\u0345B'.toLowerCase() === '\\u0345\u{3c3} a\\u0345\u{3c2} a\u{3c3}\\u0345b'",
    });
}

test "letter case of a language" {
    try expectAll(&.{
        "'I'.toLocaleLowerCase('tr') === '\u{131}' && 'i'.toLocaleUpperCase('tr') === '\u{130}' && 'I'.toLocaleLowerCase('en') === 'i'",
        "['az', 'TR-Latn-TR', 'aze', ['tr', 'en'], { length: 1, 0: new String('tr') }].every((l) => 'I'.toLocaleLowerCase(l) === '\u{131}')",
        "'I\\u0307 I\\u0323\\u0307 I\\u0301\\u0307 \u{130} a\\u0307'.toLocaleLowerCase('tr') === 'i i\\u0323 \u{131}\\u0301\\u0307 i a\\u0307'",
        "'I\\u0301 J\\u0323\\u0300 I \u{12e}\\u0303 \u{cc}\u{cd}\u{128}'.toLocaleLowerCase('lt') === 'i\\u0307\\u0301 j\\u0307\\u0323\\u0300 i \u{12f}\\u0307\\u0303 i\\u0307\\u0300i\\u0307\\u0301i\\u0307\\u0303'",
        "'i\\u0307\\u0301 j\\u0323\\u0307\\u0307 a\\u0307'.toLocaleUpperCase('lt') === 'I\\u0301 J\\u0323\\u0307 A\\u0307'",
        "'I\\u0307'.toLocaleLowerCase(['en', 'tr']) === 'i\\u0307' && 'Ii'.toLocaleLowerCase([]) === 'ii' && 'i'.toLocaleUpperCase(5) === 'I'",
        "var e = (f) => { try { f(); } catch (x) { return x.name; } }; e(() => 'a'.toLocaleLowerCase('a')) + e(() => ''.toLocaleUpperCase(['tr', 'x_'])) + e(() => 'a'.localeCompare('b', 'en_US')) === 'RangeError'.repeat(3)",
        "var e = (f) => { try { f(); } catch (x) { return x.name; } }; e(() => 'a'.toLocaleLowerCase(null)) + e(() => 'a'.toLocaleUpperCase([5])) + e(() => 'a'.localeCompare('b', null)) === 'TypeError'.repeat(3)",
    });
}

test "changed text can be as long as the limit" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const vm = &eng.inner;
    const long = try eng.eval("var long = '\u{c9}'.repeat(100); long");
    const form = try eng.eval("var form = 'NFD'; form");
    for ([_][]const u8{ "String.prototype.toLowerCase", "String.prototype.normalize" }, [_]usize{ 200, 300 }) |source, len| {
        const method = try eng.eval(source);
        for ([_]usize{ len, len - 1 }) |limit| {
            // The text so far does not count here.
            vm.heap.string_bytes = 0;
            vm.heap.limits.max_string_bytes = limit;
            defer vm.heap.limits.max_string_bytes = 1 << 20;
            const res = vm.callValue(method, long, &.{form});
            if (limit < len) try testing.expectError(error.StringLimitExceeded, res) else try testing.expectEqual(len, (try res).string.bytes.len);
        }
    }
}

test "normalize" {
    try expectAll(&.{
        "'\u{1e9b}\u{323}'.normalize() === '\u{1e9b}\u{323}' && '\u{1e9b}\u{323}'.normalize('NFKC') === '\u{1e69}'",
        "'\u{1e9b}\u{323}'.normalize('NFD') === '\u{17f}\u{323}\u{307}' && '\u{1e9b}\u{323}'.normalize('NFKD') === 's\u{323}\u{307}'",
        "'\\ud800e\u{301}'.normalize() === '\\ud800\u{e9}' && 'abc'.normalize() === 'abc' && '\u{ac01}'.normalize('NFD').length === 3",
        "var r; try { 'a'.normalize('nfc'); } catch (e) { r = e.name; } r === 'RangeError'",
    });
}

test "localeCompare" {
    try expectAll(&.{
        "'o\u{308}'.localeCompare('\u{f6}') === 0 && '\u{1100}\u{1161}'.localeCompare('\u{ac00}') === 0",
        "['b', 'B', 'a', 'A', '\u{e9}', 'f', 'e', '10', '-', ' '].sort((a, b) => a.localeCompare(b)).join('') === ' -10aAbBe\u{e9}f'",
        "'cote'.localeCompare('cot\u{e9}') === -1 && 'cot\u{e9}'.localeCompare('cote') === 1 && 'cot\u{e9}s'.localeCompare('cotf') === -1",
        "'a'.localeCompare('A') === -1 && 'aB'.localeCompare('Ab') === -1 && 'ab'.localeCompare('abc') === -1 && 'x'.localeCompare() === 1",
    });
}

test "URI functions" {
    try expectAll(&.{
        "encodeURIComponent('a b&\u{e9}\u{1F600}') === 'a%20b%26%C3%A9%F0%9F%98%80' && encodeURI('a?b=c#d e') === 'a?b=c#d%20e'",
        "decodeURI('%41%23%2f%E4%B8%AD') === 'A%23%2f\u{4e2d}' && decodeURIComponent('%23%2f%F0%9F%98%80x') === '#/\u{1F600}x'",
        "['%', '%4', '%zz', '%80', '%C3', '%C3x%A9', '%C0%80', '%ED%A0%80', '%F4%90%80%80'].every((s) => { try { decodeURIComponent(s); } catch (e) { return e instanceof URIError; } })",
        "['\\ud83d', '\\ude00x', 'a\\ude00\\ud83d'].every((s) => { try { encodeURI(s); } catch (e) { return e instanceof URIError; } })",
        "encodeURI() === 'undefined' && decodeURI('') === '' && encodeURI.length === 1 && !('prototype' in encodeURI)",
    });
}

test "source text" {
    try expectAll(&.{
        "#!/usr/bin/env js \u{1F600}\nvar \u{4e2d}\u{6587} = 1, a\u{301} = 2; \u{4e2d}\u{6587} + a\u{301} === 3",
        "var \\u{61}\\u0062c = 5; abc === 5 && 1_000.5_0e1_0 === 10005000000000 && 0b1_0 === 2",
        "1000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000 === 1e147",
    });
    for ([_][]const u8{ "\u{2E2F}", "a\u{2E2F}", "var \u{301}a;", "var \\u{2E2F};", " #!x", "3in []", "1_", "1__0", "0_1", "3\u{e9}", "\u{1F600} = 1" }) |source| {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        try testing.expectError(error.InvalidSyntax, eng.eval(source));
    }
}

test "String Iterator" {
    try expectAll(&.{
        "var it = 'a\u{1F600}\\ud83d'[Symbol.iterator](); [it.next().value, it.next().value, it.next().value].join('|') === 'a|\u{1F600}|\\ud83d' && it.next().done && it.next().value === undefined",
        "var p = Object.getPrototypeOf(''[Symbol.iterator]()); p[Symbol.toStringTag] === 'String Iterator' && Object.getPrototypeOf(p) === Object.getPrototypeOf(Object.getPrototypeOf([][Symbol.iterator]()))",
        "var r; try { ''[Symbol.iterator]().next.call({}); } catch (e) { r = e.name; } r === 'TypeError' && [...new String('ab')].join() === 'a,b'",
    });
}

test "Symbol.prototype" {
    try expectAll(&.{
        "var s = Symbol('d'), o = Object(s); o.description === 'd' && o.toString() === 'Symbol(d)' && o.valueOf() === s && o[Symbol.toPrimitive]('number') === s",
        "Symbol().description === undefined && Symbol('').description === '' && Symbol.prototype[Symbol.toStringTag] === 'Symbol' && !Symbol().hasOwnProperty('description')",
        "Symbol.dispose.toString() === 'Symbol(Symbol.dispose)' && typeof Symbol.asyncDispose === 'symbol' && Symbol.keyFor(Symbol.dispose) === undefined",
        "var r; try { Symbol.prototype.valueOf.call('x'); } catch (e) { r = e.name; } r === 'TypeError'",
        "(1e-21).toPrecision(16) === '9.999999999999999e-22' && (1000).toPrecision(2) === '1.0e+3' && (0.1).toPrecision(1) === '0.1' && (99.99).toPrecision(3) === '100'",
    });
}

test "long strings that grow survive collections" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 20_000_000, .heap = .{ .max_string_bytes = 16 << 20 } });
    defer eng.deinit();
    const grown = try eng.eval(
        \\var all = '', kept = [];
        \\for (var i = 0; i < 200000; i++) { all += 'line ' + i % 10 + ';'; if (i % 50000 === 0) kept.push(all + '!'); }
        \\[all.length, all.slice(-14), kept.map((s) => s.length), kept.every((s) => s.endsWith('line 0;!'))].join(' ')
    );
    try testing.expectEqualStrings("1400000 line 8;line 9; 8,350008,700008,1050008 true", grown.string.bytes);
    try testing.expect(eng.inner.heap.collections != 0);
}

test "text that strings share counts once, with the room behind it" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 20_000_000, .heap = .{ .max_string_bytes = 1 << 20 } });
    defer eng.deinit();
    const heap = &eng.inner.heap;
    eng.inner.collect();
    const start = heap.string_bytes;
    const grow = "s = 'a'.repeat(1024); for (var i = 0; i < 2000; i++) { s += 'b'; kept.push(s); }";
    _ = try eng.eval("var s, kept = [];" ++ grow);
    // Without a collection in between nothing is copied but when the room runs out.
    try testing.expect(heap.string_bytes - start < 32 * 1024);
    eng.inner.collect();
    const live = heap.string_bytes;
    try testing.expect(live - start >= 3024 and live - start < 32 * 1024);
    eng.inner.collect();
    try testing.expectEqual(live, heap.string_bytes);
    _ = try eng.eval("for (var j = 0; j < 100; j++) { kept = []; " ++ grow ++ " }");
    try testing.expectEqualStrings("3024 aabbb", (try eng.eval("kept[1999].length + ' ' + kept[1999].slice(1022, 1027)")).string.bytes);

    // What is still in use goes on growing where it is after a collection.
    eng.inner.collect();
    const grown = heap.string_bytes;
    _ = try eng.eval("s += 'e'");
    try testing.expect(heap.string_bytes - grown < 1024);

    // A short beginning keeps all of the text, but not what it was copied from.
    _ = try eng.eval("kept = 0; s = 'c'.repeat(100000); s += 'd'; s += 'd'; var first = s; s += 'd'.repeat(90000); s = 0;");
    eng.inner.collect();
    try testing.expect(heap.string_bytes - start > 200_000 and heap.string_bytes - start < 220_000);
    const before = heap.string_bytes;
    _ = try eng.eval("first = 0");
    eng.inner.collect();
    try testing.expect(heap.string_bytes < before - 200_000);
    // Other text can be in its place now, so nothing may be written there.
    for (&heap.growing) |*growing| try testing.expectEqual(0, growing.text.len);
}

test "the same is counted when text is made and when it is found alive" {
    var eng = try js.Engine.init(testing.allocator, .{ .heap = .{ .max_string_bytes = 8 << 20 } });
    defer eng.deinit();
    const heap = &eng.inner.heap;
    var kept: [18]js.value.Value = undefined;
    eng.inner.collect();
    var start = heap.string_bytes;
    var made: usize = 0;
    for ([_]usize{ 2, 30, 700, 1000, 1024, 1500, 5000, 9000, 300_000 }, 0..) |len, i| {
        const text = try testing.allocator.alloc(u8, len);
        defer testing.allocator.free(text);
        @memset(text, 'x');
        kept[2 * i] = .{ .string = try heap.newString(text) };
        kept[2 * i + 1] = .{ .symbol = try heap.newSymbol(text) };
        made += 2 * len;
    }
    const counted = heap.string_bytes - start;
    try testing.expect(counted >= made and counted < made + made / 16);
    const array = try heap.newArray();
    try array.items.appendSlice(heap.alloc(), &kept);
    try eng.inner.setGlobal("kept", .{ .array = array });
    eng.inner.collect();
    // The name of the variable is no text of a string.
    start += counted;
    try testing.expectEqual(start, heap.string_bytes);
}

test "copies of long strings are charged" {
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 100_000 });
    defer eng.deinit();
    _ = try eng.eval("var s = 'a'.repeat(1000000);");
    try testing.expectError(error.InstructionLimitExceeded, eng.eval("for (var i = 0; i < 900; i++) 'x' + s;"));

    // Nothing is copied when one of them is empty.
    var other = try js.Engine.init(testing.allocator, .{ .max_instructions = 100_000 });
    defer other.deinit();
    _ = try other.eval("var s = 'a'.repeat(1000000); for (var i = 0; i < 900; i++) { '' + s; s + ''; }");
}

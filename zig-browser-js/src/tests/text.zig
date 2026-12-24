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
    var eng = try js.Engine.init(testing.allocator, .{ .max_instructions = 20_000, .heap = .{ .max_heap_objects = 1 << 30 } });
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

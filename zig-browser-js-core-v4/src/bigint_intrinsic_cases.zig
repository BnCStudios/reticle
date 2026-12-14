//! Actual VM semantics, not replacements for the unchanged Test262 suite.
const std = @import("std");
const vm = @import("vm.zig");

fn check(script: []const u8) !void {
    var state: vm.State = .{};
    const actual = try state.run(script, null);
    try std.testing.expect(actual == .boolean and actual.boolean);
}

test "BigInt width native roots expose stable callable properties and do not construct" {
    try check(
        "const narrow = BigInt['asIntN']; const wrap = BigInt.asUintN; " ++
            "let rejected = 0; " ++
            "try { new BigInt(); } catch (e) { if (e instanceof TypeError) rejected++; } " ++
            "try { new BigInt.asIntN(4, 8n); } catch (e) { if (e instanceof TypeError) rejected++; } " ++
            "try { Reflect.construct(function(){}, [], wrap); } catch (e) { if (e instanceof TypeError) rejected++; } " ++
            "typeof BigInt === 'function' && narrow === BigInt.asIntN && narrow.name === 'asIntN' && narrow.length === 2 && " ++
            "Reflect.apply(narrow, null, [4, 8n]) === -8n && wrap.call({}, 4, -1n) === 15n && rejected === 3;",
    );
}

test "BigInt width runs exact number hint once in order and still coerces zero-width input" {
    try check(
        "let trace = ''; const bits = { [Symbol.toPrimitive](hint) { trace += hint + '1'; return -0.9; } }; " ++
            "const value = { valueOf() { trace += '2'; return true; } }; " ++
            "const a = BigInt.asIntN(bits, value); const b = BigInt.asUintN([4], ['17']); " ++
            "let called = false; const unreachable = { valueOf() { called = true; return 0n; } }; " ++
            "let range = false; try { BigInt.asUintN(Infinity, unreachable); } catch(e) { range = e instanceof RangeError; } " ++
            "a === 0n && b === 1n && trace === 'number12' && range && !called;",
    );
}

test "BigInt width throws real language classes and propagates a user exception unchanged" {
    try check(
        "let mask = 0; const unrelated = {}; const throwing = { get valueOf() { throw unrelated; } }; " ++
            "try { BigInt.asIntN(8, throwing); } catch(e) { if (e === unrelated) mask += 1; } " ++
            "try { BigInt.asIntN(Symbol(), 0n); } catch(e) { if (e instanceof TypeError) mask += 2; } " ++
            "try { BigInt.asIntN(0, 1); } catch(e) { if (e instanceof TypeError) mask += 4; } " ++
            "try { BigInt.asUintN(1, '1_0'); } catch(e) { if (e instanceof SyntaxError) mask += 8; } " ++
            "try { BigInt(NaN); } catch(e) { if (e instanceof RangeError) mask += 16; } " ++
            "mask === 31 && BigInt(1) === 1n && BigInt.asUintN(8, Object(-1n)) === 255n;",
    );
}

test "BigInt native prototype separates receiver branding and exact radix from locale support" {
    try check(
        "const wrapped = Object(-255n); const render = BigInt.prototype.toString; let bad = false; " ++
            "try { render.call(BigInt.prototype, {valueOf() { throw 'unreached'; }}); } catch(e) { bad = e instanceof TypeError; } " ++
            "wrapped.valueOf() === -255n && render.call(wrapped, {valueOf() { return 16; }}) === '-ff' && " ++
            "(-255n).toString(2) === '-11111111' && BigInt.prototype.constructor === BigInt && bad;",
    );
}

test "BigInt width uses transaction-owned results and leaves resource errors non-language" {
    var state: vm.State = .{};
    const before = try state.run("var saved = BigInt.asUintN(64, -1n); saved;", null);
    var digits: [64]u8 = undefined;
    try std.testing.expectEqualStrings("18446744073709551615", try state.formatBigInt(before, &digits));
    try std.testing.expectError(error.BigIntLimit, state.run("saved = BigInt.asUintN(5000, -1n);", null));
    const after = try state.run("saved", null);
    try std.testing.expectEqualStrings("18446744073709551615", try state.formatBigInt(after, &digits));
    try std.testing.expectError(error.StaleBigInt, state.formatBigInt(before, &digits));
}

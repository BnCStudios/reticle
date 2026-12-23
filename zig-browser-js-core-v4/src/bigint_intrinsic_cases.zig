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

test "BigInt arithmetic RangeError is catchable and preserves failed compound targets" {
    try check(
        "let hits = 0; " ++
            "try { 1n / 0n; } catch (e) { if (e instanceof RangeError) hits += 1; } " ++
            "try { 1n % 0n; } catch (e) { if (e instanceof RangeError) hits += 2; } " ++
            "try { 2n ** (-1n); } catch (e) { if (e instanceof RangeError) hits += 4; } " ++
            "try { (-1n) ** (-1n); } catch (e) { if (e instanceof RangeError) hits += 8; } " ++
            "let x = 7n; try { x /= 0n; } catch (e) { if (e instanceof RangeError && x === 7n) hits += 16; } " ++
            "hits === 31;",
    );
}

test "boxed BigInt unary update parseInt and literal postfix work without panicking" {
    try check(
        "let plus_err = false; " ++
            "try { +Object(1n); } catch (e) { plus_err = e instanceof TypeError; } " ++
            "let x = Object(10n); const post = x++; const pre = ++x; const dec = --x; " ++
            "plus_err && -Object(5n) === -5n && ~Object(5n) === -6n && " ++
            "post === 10n && pre === 12n && dec === 11n && x === 11n && " ++
            "parseInt(Object(123n)) === 123 && parseFloat(Object(123n)) === 123 && " ++
            "10n.toString() === '10' && 0xffn.toString(16) === 'ff' && 10n.valueOf() === 10n;",
    );
}

test "boxed BigInt survives cross-transaction compaction and rolls back on exhaustion" {
    var state: vm.State = .{};
    _ = try state.run("var boxed = Object(123456789012345678901234567890n);", null);
    const v1 = try state.run("boxed.valueOf() === 123456789012345678901234567890n && boxed + 1n === 123456789012345678901234567891n;", null);
    try std.testing.expect(v1 == .boolean and v1.boolean);

    const before_epoch = state.bigints.epoch;
    var phase: ?vm.FailurePhase = null;
    try std.testing.expectError(error.BigIntLimit, state.runBudgetWithPhase("boxed = Object(1n); 1n << 4096n;", null, 4096, &phase));
    try std.testing.expectEqual(@as(?vm.FailurePhase, .runtime), phase);
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);

    try std.testing.expectError(error.WorkLimit, state.runBudgetWithPhase("boxed = Object(2n); while (true) {}", null, 32, &phase));
    try std.testing.expectEqual(@as(?vm.FailurePhase, .runtime), phase);
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);

    try std.testing.expectError(error.InvalidSyntax, state.runBudgetWithPhase("01n", null, 256, &phase));
    try std.testing.expectEqual(@as(?vm.FailurePhase, .parse), phase);
    try std.testing.expectError(error.InvalidSyntax, state.runBudgetWithPhase("-2n ** 3n", null, 256, &phase));
    try std.testing.expectEqual(@as(?vm.FailurePhase, .parse), phase);

    const v2 = try state.run("boxed.valueOf() === 123456789012345678901234567890n;", null);
    try std.testing.expect(v2 == .boolean and v2.boolean);
}

test "BigInt.prototype.toString arity and own intrinsic descriptors match ECMA-262" {
    try check(
        "const dTag = Object.getOwnPropertyDescriptor(BigInt.prototype, Symbol.toStringTag); " ++
            "const dProto = Object.getOwnPropertyDescriptor(BigInt, 'prototype'); " ++
            "const dStr = Object.getOwnPropertyDescriptor(BigInt.prototype, 'toString'); " ++
            "const dVal = Object.getOwnPropertyDescriptor(BigInt.prototype, 'valueOf'); " ++
            "BigInt.name === 'BigInt' && BigInt.length === 1 && " ++
            "BigInt.asIntN.length === 2 && BigInt.asUintN.length === 2 && " ++
            "BigInt.prototype.toString.length === 0 && BigInt.prototype.valueOf.length === 0 && " ++
            "dTag.value === 'BigInt' && !dTag.writable && !dTag.enumerable && dTag.configurable && " ++
            "!dProto.writable && !dProto.enumerable && !dProto.configurable && " ++
            "dStr.writable && !dStr.enumerable && dStr.configurable && " ++
            "dVal.writable && !dVal.enumerable && dVal.configurable;",
    );
}

test "ordinary objects and overridden wrappers coerce to BigInt with exact ToPrimitive hints" {
    try check(
        "let hints = ''; " ++
            "const mk = (v) => ({ [Symbol.toPrimitive](h) { hints += h + ';'; return v; } }); " ++
            "const sum = mk(2n) + mk(3n); " ++
            "const diff = mk(9n) - mk(4n); " ++
            "const lt = mk(1n) < mk(2n); " ++
            "const eq = mk(5n) == 5n; " ++
            "const neg = -({ valueOf() { return 6n; } }); " ++
            "const not = ~({ valueOf() { return 6n; } }); " ++
            "let plus_err = false; try { +({ valueOf() { return 1n; } }); } catch (e) { plus_err = e instanceof TypeError; } " ++
            "let x = { valueOf() { return 4n; } }; const post = x++; " ++
            "const box = Object(1n); box[Symbol.toPrimitive] = () => 99n; " ++
            "const box_add = box + 1n; " ++
            "const str_add = ({ valueOf() { return 2n; }, toString() { return 'bad'; } }) + 'x'; " ++
            "sum === 5n && diff === 5n && lt && eq && neg === -6n && not === -7n && plus_err && " ++
            "post === 4n && x === 5n && box_add === 100n && str_add === '2x' && " ++
            "hints === 'default;default;number;number;number;number;default;';",
    );
}

test "ordinary object ToPrimitive returning BigInt rolls back cleanly on fuel and storage exhaustion" {
    var state: vm.State = .{};
    _ = try state.run("var keeper = 42n;", null);
    const before_epoch = state.bigints.epoch;
    var phase: ?vm.FailurePhase = null;
    try std.testing.expectError(
        error.BigIntLimit,
        state.runBudgetWithPhase("keeper = 1n; ({ valueOf() { return 1n; } }) << ({ valueOf() { return 4096n; } });", null, 4096, &phase),
    );
    try std.testing.expectEqual(@as(?vm.FailurePhase, .runtime), phase);
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);

    try std.testing.expectError(
        error.WorkLimit,
        state.runBudgetWithPhase("keeper = 2n; ({ valueOf() { while (true) {} } }) + 1n;", null, 48, &phase),
    );
    try std.testing.expectEqual(@as(?vm.FailurePhase, .runtime), phase);
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);

    const after = try state.run("keeper === 42n;", null);
    try std.testing.expect(after == .boolean and after.boolean);
}

test "ToPrimitive recomputes prototype roots after user valueOf or toString mutates prototype" {
    try check(
        "let threw_plain = false; " ++
            "try { var o = { valueOf() { Object.setPrototypeOf(o, null); return {}; } }; o + ''; } " ++
            "catch (e) { threw_plain = e instanceof TypeError; } " ++
            "let threw_box = false; " ++
            "try { var b = Object(42); b.valueOf = function() { Object.setPrototypeOf(b, null); return {}; }; b + ''; } " ++
            "catch (e) { threw_box = e instanceof TypeError; } " ++
            "let threw_getter = false; " ++
            "try { var g = {}; Object.defineProperty(g, 'valueOf', { get() { Object.setPrototypeOf(g, null); return 1; } }); g + ''; } " ++
            "catch (e) { threw_getter = e instanceof TypeError; } " ++
            "threw_plain && threw_box && threw_getter;",
    );
}

test "State.compact remaps BigInt values in iterator wrappers and iterator helpers" {
    var state: vm.State = .{};
    _ = try state.run(
        "var w = Iterator.from({ next: 123456789012345678901234567890n }); " ++
            "var h = Iterator.from({ next: 987654321098765432109876543210n }).take(1);",
        null,
    );
    _ = try state.run("var bump = 1n + 2n;", null);
    for (state.iterator_wrappers) |slot| if (slot) |record| {
        if (record.next == .bigint) {
            try std.testing.expectEqual(state.bigints.epoch, record.next.bigint.epoch);
            _ = try state.bigints.get(record.next.bigint);
        }
    };
    for (state.iterator_helpers) |slot| if (slot) |helper| {
        if (helper.underlying.next == .bigint) {
            try std.testing.expectEqual(state.bigints.epoch, helper.underlying.next.bigint.epoch);
            _ = try state.bigints.get(helper.underlying.next.bigint);
        }
    };
    const threw = try state.run(
        "let a = false, b = false; " ++
            "try { w.next(); } catch (e) { a = e instanceof TypeError; } " ++
            "try { h.next(); } catch (e) { b = e instanceof TypeError; } " ++
            "a && b;",
        null,
    );
    try std.testing.expect(threw == .boolean and threw.boolean);
}

test "boxed BigInt conversion reads Symbol.toPrimitive exactly once" {
    const setup =
        "let reads = 0; const box = Object(2n); " ++
        "Object.defineProperty(box, Symbol.toPrimitive, { get() { reads += 1; return undefined; } }); ";
    try check(setup ++ "const n = new Number(box); reads === 1 && n.valueOf() === 2;");
    try check(setup ++ "Number(box) === 2 && reads === 1;");
    try check(setup ++ "`${box}` === '2' && reads === 1;");
}

test "Symbol.toPrimitive runs before a wrapper's methods are resolved" {
    const install =
        "const arm = (box, result) => Object.defineProperty(box, Symbol.toPrimitive, " ++
        "{ get() { this.valueOf = () => result; return undefined; } }); ";
    try check(install ++ "const box = Object(1n); arm(box, 9n); box + 1n === 10n;");
    try check(install ++ "const box = Object(1n); arm(box, 9n); -box === -9n;");
    try check(install ++ "const box = Object(1); arm(box, 9); box + 1 === 10;");
    // A callable hook wins without reading an own accessor.
    const accessor =
        "let reads = 0; const box = Object(1n); " ++
        "Object.defineProperty(box, 'valueOf', { get() { reads += 1; return () => 5n; } }); ";
    try check(accessor ++ "box[Symbol.toPrimitive] = () => 41n; box + 1n === 42n && reads === 0;");
    try check(accessor ++ "box + 1n === 6n && reads === 1;");
}

test "boxed BigInt coercion observes a replaced prototype" {
    try check(
        "const box = Object(1n); Object.setPrototypeOf(box, null); let hits = 0; " ++
            "for (const f of [() => box + 1n, () => -box, () => box < 2n, () => box == 1n, () => Number(box), () => `${box}`, () => parseInt(box), () => Math.abs(box)]) " ++
            "try { f(); } catch (e) { if (e instanceof TypeError) hits += 1; } hits === 8;",
    );
    try check("const c = Object(1n); Object.setPrototypeOf(c, { valueOf() { return 99n; } }); c + 1n === 100n && new Number(c).valueOf() === 99;");
    // Object.prototype supplies the methods; there is no BigInt fallback.
    try check("const c = Object(1n); Object.setPrototypeOf(c, {}); c + '!' === '[object Object]!' && ({ '[object Object]': 7 })[c] === 7 && Number.isNaN(Math.abs(c));");
    // Array.prototype.toString on a non-Array is refused, not approximated.
    var state: vm.State = .{};
    try std.testing.expectError(error.UnsupportedSyntax, state.run("const c = Object(1n); Object.setPrototypeOf(c, []); c + '!';", null));
}

test "boxed BigInt coercion observes patched BigInt.prototype methods" {
    try check("BigInt.prototype.valueOf = () => 7n; Object(1n) + 1n === 8n && Number(Object(1n)) === 7 && 1n + 1n === 2n;");
    try check("BigInt.prototype.valueOf = () => 2; (1).toFixed(Object(1n)) === '1.00' && (5).toString(Object(1n)) === '101';");
    try check("BigInt.prototype.toString = () => '12'; parseInt(Object(1n)) === 12 && Object(1n) + 1n === 2n;");
    try check("delete BigInt.prototype.valueOf; Object(1n) + '!' === '1!';");
    try check("delete BigInt.prototype.valueOf; delete BigInt.prototype.toString; Object(1n) + '!' === '[object BigInt]!';");
}

test "a materialized Object.prototype does not hide the virtual Array.prototype" {
    try check("const root = Object.prototype; [1, 2] + '!' === '1,2!';");
}

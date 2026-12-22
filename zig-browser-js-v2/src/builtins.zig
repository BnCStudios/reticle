//! Built-in ES2020+ standard library objects, prototypes, and global functions.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");
const bigint = @import("bigint.zig");
const regexp = @import("regexp.zig");
const json = @import("json.zig");
const url = @import("url.zig");
const binary = @import("binary.zig");
const es6_builtins = @import("es6_builtins.zig");
const es2024_builtins = @import("es2024_builtins.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

fn addNative(vm: *Vm, obj: *value.JsObject, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const nf = try vm.heap.newNativeFn(name, func, null);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn addFnStatic(vm: *Vm, nf: *value.JsNativeFn, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
    const child = try vm.heap.newNativeFn(name, func, null);
    try nf.props.?.set(vm.heap.alloc(), name, .{ .native_fn = child });
}

fn addFnStaticVal(vm: *Vm, nf: *value.JsNativeFn, name: []const u8, val: Value) vm_mod.Error!void {
    if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
    try nf.props.?.set(vm.heap.alloc(), name, val);
}

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Global constants & helpers
    try vm.setGlobal("undefined", .undefined);
    try vm.setGlobal("NaN", .{ .number = std.math.nan(f64) });
    try vm.setGlobal("Infinity", .{ .number = std.math.inf(f64) });
    try vm.defineHostFn("parseInt", null, globalParseInt);
    try vm.defineHostFn("parseFloat", null, globalParseFloat);
    try vm.defineHostFn("isNaN", null, globalIsNaN);
    try vm.defineHostFn("isFinite", null, globalIsFinite);
    try vm.defineHostFn("Boolean", null, globalBoolean);

    // Object.prototype
    try addNative(vm, vm.object_proto, "hasOwnProperty", objectHasOwnProperty);
    try addNative(vm, vm.object_proto, "toString", objectToString);

    // Function.prototype
    try addNative(vm, vm.function_proto, "call", functionCall);
    try addNative(vm, vm.function_proto, "apply", functionApply);

    // Object constructor + statics
    const object_ctor = try vm.heap.newNativeFn("Object", objectCtor, null);
    try addFnStaticVal(vm, object_ctor, "prototype", .{ .object = vm.object_proto });
    try addFnStatic(vm, object_ctor, "keys", objectKeys);
    try addFnStatic(vm, object_ctor, "values", objectValues);
    try addFnStatic(vm, object_ctor, "entries", objectEntries);
    try addFnStatic(vm, object_ctor, "fromEntries", objectFromEntries);
    try addFnStatic(vm, object_ctor, "assign", objectAssign);
    try addFnStatic(vm, object_ctor, "create", objectCreate);
    try addFnStatic(vm, object_ctor, "hasOwn", objectHasOwn);
    try addFnStatic(vm, object_ctor, "getOwnPropertySymbols", objectGetOwnPropertySymbols);
    try vm.setGlobal("Object", .{ .native_fn = object_ctor });

    // Array.prototype
    try addNative(vm, vm.array_proto, "map", arrayMap);
    try addNative(vm, vm.array_proto, "filter", arrayFilter);
    try addNative(vm, vm.array_proto, "reduce", arrayReduce);
    try addNative(vm, vm.array_proto, "reduceRight", arrayReduceRight);
    try addNative(vm, vm.array_proto, "forEach", arrayForEach);
    try addNative(vm, vm.array_proto, "find", arrayFind);
    try addNative(vm, vm.array_proto, "findIndex", arrayFindIndex);
    try addNative(vm, vm.array_proto, "findLast", arrayFindLast);
    try addNative(vm, vm.array_proto, "findLastIndex", arrayFindLastIndex);
    try addNative(vm, vm.array_proto, "some", arraySome);
    try addNative(vm, vm.array_proto, "every", arrayEvery);
    try addNative(vm, vm.array_proto, "flat", arrayFlat);
    try addNative(vm, vm.array_proto, "flatMap", arrayFlatMap);
    try addNative(vm, vm.array_proto, "at", arrayAt);
    try addNative(vm, vm.array_proto, "slice", arraySlice);
    try addNative(vm, vm.array_proto, "splice", arraySplice);
    try addNative(vm, vm.array_proto, "push", arrayPush);
    try addNative(vm, vm.array_proto, "pop", arrayPop);
    try addNative(vm, vm.array_proto, "shift", arrayShift);
    try addNative(vm, vm.array_proto, "unshift", arrayUnshift);
    try addNative(vm, vm.array_proto, "join", arrayJoin);
    try addNative(vm, vm.array_proto, "toString", arrayToString);
    try addNative(vm, vm.array_proto, "includes", arrayIncludes);
    try addNative(vm, vm.array_proto, "indexOf", arrayIndexOf);
    try addNative(vm, vm.array_proto, "concat", arrayConcat);
    try addNative(vm, vm.array_proto, "sort", arraySort);

    // Array constructor + statics
    const array_ctor = try vm.heap.newNativeFn("Array", arrayCtor, null);
    try addFnStaticVal(vm, array_ctor, "prototype", .{ .object = vm.array_proto });
    try addFnStatic(vm, array_ctor, "isArray", arrayIsArray);
    try addFnStatic(vm, array_ctor, "from", arrayFrom);
    try addFnStatic(vm, array_ctor, "of", arrayOf);
    try vm.setGlobal("Array", .{ .native_fn = array_ctor });

    // String.prototype
    try addNative(vm, vm.string_proto, "slice", stringSlice);
    try addNative(vm, vm.string_proto, "substring", stringSubstring);
    try addNative(vm, vm.string_proto, "split", stringSplit);
    try addNative(vm, vm.string_proto, "trim", stringTrim);
    try addNative(vm, vm.string_proto, "trimStart", stringTrimStart);
    try addNative(vm, vm.string_proto, "trimEnd", stringTrimEnd);
    try addNative(vm, vm.string_proto, "replace", stringReplace);
    try addNative(vm, vm.string_proto, "replaceAll", stringReplaceAll);
    try addNative(vm, vm.string_proto, "match", stringMatch);
    try addNative(vm, vm.string_proto, "matchAll", stringMatchAll);
    try addNative(vm, vm.string_proto, "search", stringSearch);
    try addNative(vm, vm.string_proto, "startsWith", stringStartsWith);
    try addNative(vm, vm.string_proto, "endsWith", stringEndsWith);
    try addNative(vm, vm.string_proto, "includes", stringIncludes);
    try addNative(vm, vm.string_proto, "indexOf", stringIndexOf);
    try addNative(vm, vm.string_proto, "toLowerCase", stringToLowerCase);
    try addNative(vm, vm.string_proto, "toUpperCase", stringToUpperCase);
    try addNative(vm, vm.string_proto, "charAt", stringCharAt);
    try addNative(vm, vm.string_proto, "at", stringAt);
    try addNative(vm, vm.string_proto, "padStart", stringPadStart);
    try addNative(vm, vm.string_proto, "padEnd", stringPadEnd);
    try addNative(vm, vm.string_proto, "repeat", stringRepeat);

    // String constructor + statics
    const string_ctor = try vm.heap.newNativeFn("String", stringCtor, null);
    try addFnStaticVal(vm, string_ctor, "prototype", .{ .object = vm.string_proto });
    try addFnStatic(vm, string_ctor, "fromCharCode", stringFromCharCode);
    try vm.setGlobal("String", .{ .native_fn = string_ctor });

    // Number constructor + statics
    const number_ctor = try vm.heap.newNativeFn("Number", numberCtor, null);
    try addFnStatic(vm, number_ctor, "isNaN", numberIsNaN);
    try addFnStatic(vm, number_ctor, "isFinite", numberIsFinite);
    try addFnStatic(vm, number_ctor, "isInteger", numberIsInteger);
    try addFnStatic(vm, number_ctor, "parseInt", globalParseInt);
    try addFnStatic(vm, number_ctor, "parseFloat", globalParseFloat);
    try addFnStaticVal(vm, number_ctor, "MAX_SAFE_INTEGER", .{ .number = 9007199254740991.0 });
    try addFnStaticVal(vm, number_ctor, "MIN_SAFE_INTEGER", .{ .number = -9007199254740991.0 });
    try addFnStaticVal(vm, number_ctor, "NaN", .{ .number = std.math.nan(f64) });
    try addFnStaticVal(vm, number_ctor, "POSITIVE_INFINITY", .{ .number = std.math.inf(f64) });
    try addFnStaticVal(vm, number_ctor, "NEGATIVE_INFINITY", .{ .number = -std.math.inf(f64) });
    try vm.setGlobal("Number", .{ .native_fn = number_ctor });

    // Math object
    const math_obj = try vm.heap.newObject(vm.object_proto);
    try math_obj.set(vm.heap.alloc(), "PI", .{ .number = std.math.pi });
    try math_obj.set(vm.heap.alloc(), "E", .{ .number = std.math.e });
    try math_obj.set(vm.heap.alloc(), "LN2", .{ .number = std.math.ln2 });
    try math_obj.set(vm.heap.alloc(), "SQRT2", .{ .number = std.math.sqrt2 });
    try addNative(vm, math_obj, "abs", mathAbs);
    try addNative(vm, math_obj, "floor", mathFloor);
    try addNative(vm, math_obj, "ceil", mathCeil);
    try addNative(vm, math_obj, "round", mathRound);
    try addNative(vm, math_obj, "trunc", mathTrunc);
    try addNative(vm, math_obj, "min", mathMin);
    try addNative(vm, math_obj, "max", mathMax);
    try addNative(vm, math_obj, "pow", mathPow);
    try addNative(vm, math_obj, "sqrt", mathSqrt);
    try addNative(vm, math_obj, "sin", mathSin);
    try addNative(vm, math_obj, "cos", mathCos);
    try addNative(vm, math_obj, "tan", mathTan);
    try addNative(vm, math_obj, "log", mathLog);
    try addNative(vm, math_obj, "exp", mathExp);
    try addNative(vm, math_obj, "sign", mathSign);
    try vm.setGlobal("Math", .{ .object = math_obj });

    // JSON object (strict RFC 8259)
    const json_obj = try vm.heap.newObject(vm.object_proto);
    try addNative(vm, json_obj, "parse", json.parse);
    try addNative(vm, json_obj, "stringify", json.stringify);
    try vm.setGlobal("JSON", .{ .object = json_obj });

    // Map
    try addNative(vm, vm.map_proto, "get", mapGet);
    try addNative(vm, vm.map_proto, "set", mapSet);
    try addNative(vm, vm.map_proto, "has", mapHas);
    try addNative(vm, vm.map_proto, "delete", mapDelete);
    try addNative(vm, vm.map_proto, "clear", mapClear);
    try addNative(vm, vm.map_proto, "forEach", mapForEach);
    try addNative(vm, vm.map_proto, "keys", mapKeys);
    try addNative(vm, vm.map_proto, "values", mapValues);
    try addNative(vm, vm.map_proto, "entries", mapEntries);
    const map_ctor = try vm.heap.newNativeFn("Map", mapCtor, null);
    try addFnStaticVal(vm, map_ctor, "prototype", .{ .object = vm.map_proto });
    try vm.setGlobal("Map", .{ .native_fn = map_ctor });

    // Set
    try addNative(vm, vm.set_proto, "add", setAdd);
    try addNative(vm, vm.set_proto, "has", setHas);
    try addNative(vm, vm.set_proto, "delete", setDelete);
    try addNative(vm, vm.set_proto, "clear", setClear);
    try addNative(vm, vm.set_proto, "forEach", setForEach);
    try addNative(vm, vm.set_proto, "keys", setValues);
    try addNative(vm, vm.set_proto, "values", setValues);
    try addNative(vm, vm.set_proto, "entries", setEntries);
    const set_ctor = try vm.heap.newNativeFn("Set", setCtor, null);
    try addFnStaticVal(vm, set_ctor, "prototype", .{ .object = vm.set_proto });
    try vm.setGlobal("Set", .{ .native_fn = set_ctor });

    // Promise
    try addNative(vm, vm.promise_proto, "then", promiseThen);
    try addNative(vm, vm.promise_proto, "catch", promiseCatch);
    try addNative(vm, vm.promise_proto, "finally", promiseFinally);
    const promise_ctor = try vm.heap.newNativeFn("Promise", promiseCtor, null);
    try addFnStaticVal(vm, promise_ctor, "prototype", .{ .object = vm.promise_proto });
    try addFnStatic(vm, promise_ctor, "resolve", promiseResolve);
    try addFnStatic(vm, promise_ctor, "reject", promiseReject);
    try addFnStatic(vm, promise_ctor, "all", promiseAll);
    try addFnStatic(vm, promise_ctor, "allSettled", promiseAllSettled);
    try addFnStatic(vm, promise_ctor, "race", promiseRace);
    try addFnStatic(vm, promise_ctor, "any", promiseAny);
    try vm.setGlobal("Promise", .{ .native_fn = promise_ctor });

    // RegExp
    try addNative(vm, vm.regexp_proto, "test", regExpTest);
    try addNative(vm, vm.regexp_proto, "exec", regExpExec);
    try addNative(vm, vm.regexp_proto, "toString", regExpToString);
    const regexp_ctor = try vm.heap.newNativeFn("RegExp", regExpCtor, null);
    try addFnStaticVal(vm, regexp_ctor, "prototype", .{ .object = vm.regexp_proto });
    try vm.setGlobal("RegExp", .{ .native_fn = regexp_ctor });

    // URLSearchParams
    try addNative(vm, vm.url_search_params_proto, "get", uspGet);
    try addNative(vm, vm.url_search_params_proto, "getAll", uspGetAll);
    try addNative(vm, vm.url_search_params_proto, "has", uspHas);
    try addNative(vm, vm.url_search_params_proto, "set", uspSet);
    try addNative(vm, vm.url_search_params_proto, "append", uspAppend);
    try addNative(vm, vm.url_search_params_proto, "delete", uspDelete);
    try addNative(vm, vm.url_search_params_proto, "sort", uspSort);
    try addNative(vm, vm.url_search_params_proto, "keys", uspKeys);
    try addNative(vm, vm.url_search_params_proto, "values", uspValues);
    try addNative(vm, vm.url_search_params_proto, "entries", uspEntries);
    try addNative(vm, vm.url_search_params_proto, "forEach", uspForEach);
    try addNative(vm, vm.url_search_params_proto, "toString", uspToString);
    const usp_ctor = try vm.heap.newNativeFn("URLSearchParams", uspCtor, null);
    try addFnStaticVal(vm, usp_ctor, "prototype", .{ .object = vm.url_search_params_proto });
    try vm.setGlobal("URLSearchParams", .{ .native_fn = usp_ctor });

    // URL
    try addNative(vm, vm.url_proto, "toString", urlToString);
    try addNative(vm, vm.url_proto, "toJSON", urlToString);
    const url_ctor = try vm.heap.newNativeFn("URL", urlCtor, null);
    try addFnStaticVal(vm, url_ctor, "prototype", .{ .object = vm.url_proto });
    try vm.setGlobal("URL", .{ .native_fn = url_ctor });

    // Date (deterministic virtual-clock hook)
    const date_obj = try vm.heap.newObject(vm.object_proto);
    try addNative(vm, date_obj, "now", dateNow);
    try vm.setGlobal("Date", .{ .object = date_obj });

    // Error constructors (with prototype chain for instanceof)
    try addNative(vm, vm.error_proto, "toString", errorToString);
    const error_ctor = try vm.heap.newNativeFn("Error", errorCtor, null);
    try addFnStaticVal(vm, error_ctor, "prototype", .{ .object = vm.error_proto });
    try vm.setGlobal("Error", .{ .native_fn = error_ctor });

    const type_error_ctor = try vm.heap.newNativeFn("TypeError", typeErrorCtor, null);
    try addFnStaticVal(vm, type_error_ctor, "prototype", .{ .object = vm.type_error_proto });
    try vm.setGlobal("TypeError", .{ .native_fn = type_error_ctor });

    const range_error_ctor = try vm.heap.newNativeFn("RangeError", rangeErrorCtor, null);
    try addFnStaticVal(vm, range_error_ctor, "prototype", .{ .object = vm.range_error_proto });
    try vm.setGlobal("RangeError", .{ .native_fn = range_error_ctor });

    const ref_error_ctor = try vm.heap.newNativeFn("ReferenceError", referenceErrorCtor, null);
    try addFnStaticVal(vm, ref_error_ctor, "prototype", .{ .object = vm.reference_error_proto });
    try vm.setGlobal("ReferenceError", .{ .native_fn = ref_error_ctor });

    const syntax_error_ctor = try vm.heap.newNativeFn("SyntaxError", syntaxErrorCtor, null);
    try addFnStaticVal(vm, syntax_error_ctor, "prototype", .{ .object = vm.syntax_error_proto });
    try vm.setGlobal("SyntaxError", .{ .native_fn = syntax_error_ctor });

    const agg_error_ctor = try vm.heap.newNativeFn("AggregateError", aggregateErrorCtor, null);
    try addFnStaticVal(vm, agg_error_ctor, "prototype", .{ .object = vm.aggregate_error_proto });
    try vm.setGlobal("AggregateError", .{ .native_fn = agg_error_ctor });

    // console
    const console_obj = try vm.heap.newObject(vm.object_proto);
    try addNative(vm, console_obj, "log", consoleLog);
    try addNative(vm, console_obj, "info", consoleLog);
    try addNative(vm, console_obj, "warn", consoleLog);
    try addNative(vm, console_obj, "error", consoleLog);
    try vm.setGlobal("console", .{ .object = console_obj });

    // Symbol.prototype & Symbol constructor
    try addNative(vm, vm.symbol_proto, "toString", symbolToString);
    try addNative(vm, vm.symbol_proto, "valueOf", symbolValueOf);
    const symbol_ctor = try vm.heap.newNativeFn("Symbol", symbolCtor, null);
    try addFnStaticVal(vm, symbol_ctor, "prototype", .{ .object = vm.symbol_proto });
    try addFnStatic(vm, symbol_ctor, "for", symbolFor);
    try addFnStatic(vm, symbol_ctor, "keyFor", symbolKeyFor);
    try addFnStaticVal(vm, symbol_ctor, "iterator", .{ .symbol = vm.sym_iterator });
    try addFnStaticVal(vm, symbol_ctor, "asyncIterator", .{ .symbol = vm.sym_async_iterator });
    try addFnStaticVal(vm, symbol_ctor, "toStringTag", .{ .symbol = vm.sym_to_string_tag });
    try addFnStaticVal(vm, symbol_ctor, "toPrimitive", .{ .symbol = vm.sym_to_primitive });
    try vm.setGlobal("Symbol", .{ .native_fn = symbol_ctor });

    // Default [Symbol.iterator] methods on built-in iterables
    const iter_nf = try vm.heap.newNativeFn("[Symbol.iterator]", defaultSymbolIterator, null);
    try vm.array_proto.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = iter_nf });
    try vm.string_proto.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = iter_nf });
    try vm.map_proto.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = iter_nf });
    try vm.set_proto.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = iter_nf });
    try vm.url_search_params_proto.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = iter_nf });

    // Binary data & text coding (ArrayBuffer, DataView, TypedArrays, TextEncoder/TextDecoder)
    try binary.install(vm);
    try es6_builtins.install(vm, object_ctor);
    try es2024_builtins.install(vm);
}

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------

fn globalParseInt(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = std.mem.trimStart(u8, s.bytes, " \t\n\r\x0c\x0b");
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    var radix: u8 = 10;
    if (args.len >= 2 and !args[1].isNullish()) {
        const r = args[1].toInt32();
        if (r != 0) {
            if (r < 2 or r > 36) return .{ .number = std.math.nan(f64) };
            radix = @intCast(r);
        }
    }

    var slice = trimmed;
    var neg = false;
    if (slice[0] == '-') {
        neg = true;
        slice = slice[1..];
    } else if (slice[0] == '+') {
        slice = slice[1..];
    }

    if ((args.len < 2 or args[1].isNullish() or args[1].toInt32() == 0 or radix == 16) and
        slice.len >= 2 and slice[0] == '0' and (slice[1] == 'x' or slice[1] == 'X'))
    {
        radix = 16;
        slice = slice[2..];
    }

    var acc: f64 = 0.0;
    var digits: usize = 0;
    for (slice) |ch| {
        const d: u8 = if (ch >= '0' and ch <= '9')
            ch - '0'
        else if (ch >= 'a' and ch <= 'z')
            ch - 'a' + 10
        else if (ch >= 'A' and ch <= 'Z')
            ch - 'A' + 10
        else
            break;
        if (d >= radix) break;
        acc = acc * @as(f64, @floatFromInt(radix)) + @as(f64, @floatFromInt(d));
        digits += 1;
    }
    if (digits == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = if (neg) -acc else acc };
}

fn globalParseFloat(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = std.mem.trimStart(u8, s.bytes, " \t\n\r\x0c\x0b");
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    var end: usize = 0;
    if (end < trimmed.len and (trimmed[end] == '+' or trimmed[end] == '-')) end += 1;
    var has_digit = false;
    while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    if (end < trimmed.len and trimmed[end] == '.') {
        end += 1;
        while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    }
    if (!has_digit) return .{ .number = std.math.nan(f64) };
    if (end < trimmed.len and (trimmed[end] == 'e' or trimmed[end] == 'E')) {
        const exp_start = end;
        end += 1;
        if (end < trimmed.len and (trimmed[end] == '+' or trimmed[end] == '-')) end += 1;
        var exp_digits: usize = 0;
        while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) exp_digits += 1;
        if (exp_digits == 0) end = exp_start;
    }
    const parsed = std.fmt.parseFloat(f64, trimmed[0..end]) catch std.math.nan(f64);
    return .{ .number = parsed };
}

fn globalIsNaN(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    return .{ .bool_val = std.math.isNan(args[0].toNumber()) };
}

fn globalIsFinite(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    const n = args[0].toNumber();
    return .{ .bool_val = !std.math.isNan(n) and !std.math.isInf(n) };
}

fn globalBoolean(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = args[0].isTruthy() };
}

// ---------------------------------------------------------------------------
// Object
// ---------------------------------------------------------------------------

fn objectCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len > 0 and args[0] == .object) return args[0];
    if (args.len > 0 and args[0] == .bigint) return try es2024_builtins.boxBigInt(vm, args[0].bigint);
    return .{ .object = try vm.heap.newObject(vm.object_proto) };
}

fn objectHasOwnProperty(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .bool_val = false };
    const key = try vm.valueToString(args[0]);
    if (this_val == .object) {
        return .{ .bool_val = this_val.object.getOwn(key.bytes) != null };
    }
    return .{ .bool_val = false };
}

fn objectHasOwn(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    }
    const key = if (args.len > 1) (try vm.valueToString(args[1])).bytes else "undefined";
    const found = switch (args[0]) {
        .object => |o| o.getOwn(key) != null,
        .array => |a| blk: {
            if (std.mem.eql(u8, key, "length")) break :blk true;
            if (std.fmt.parseInt(usize, key, 10)) |idx| {
                break :blk idx < a.items.items.len;
            } else |_| {}
            if (a.props) |pr| break :blk pr.getOwn(key) != null;
            break :blk false;
        },
        .string => |s| blk: {
            if (std.mem.eql(u8, key, "length")) break :blk true;
            if (std.fmt.parseInt(usize, key, 10)) |idx| {
                break :blk idx < s.bytes.len;
            } else |_| {}
            break :blk false;
        },
        else => false,
    };
    return .{ .bool_val = found };
}

fn objectToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    switch (this_val) {
        .undefined => return .{ .string = try vm.heap.newString("[object Undefined]") },
        .null_val => return .{ .string = try vm.heap.newString("[object Null]") },
        else => {},
    }
    const tag_val = try vm.getSymbolProperty(this_val, vm.sym_to_string_tag);
    if (tag_val == .string) {
        const formatted = try std.fmt.allocPrint(vm.backing, "[object {s}]", .{tag_val.string.bytes});
        defer vm.backing.free(formatted);
        return .{ .string = try vm.heap.newString(formatted) };
    }
    const default_tag: []const u8 = switch (this_val) {
        .undefined => "Undefined",
        .null_val => "Null",
        .bool_val => "Boolean",
        .number => "Number",
        .string => "String",
        .symbol => "Symbol",
        .array => "Array",
        .function, .native_fn => "Function",
        .map => "Map",
        .set => "Set",
        .promise => "Promise",
        .regexp => "RegExp",
        .err => "Error",
        .url => "URL",
        .url_search_params => "URLSearchParams",
        .array_buffer => "ArrayBuffer",
        .data_view => "DataView",
        .typed_array => |ta| ta.kind.tagName(),
        .text_encoder => "TextEncoder",
        .text_decoder => "TextDecoder",
        .weak_map => "WeakMap",
        .weak_set => "WeakSet",
        .proxy => "Object",
        .generator => "Generator",
        .async_generator => "AsyncGenerator",
        .bigint => "BigInt",
        .object => "Object",
    };
    const formatted = try std.fmt.allocPrint(vm.backing, "[object {s}]", .{default_tag});
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn objectGetOwnPropertySymbols(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            for (o.symbol_props.items) |p| {
                try out.items.append(vm.heap.alloc(), .{ .symbol = p.sym });
            }
        },
        .function => |f| {
            if (f.props) |o| {
                for (o.symbol_props.items) |p| {
                    try out.items.append(vm.heap.alloc(), .{ .symbol = p.sym });
                }
            }
        },
        .native_fn => |nf| {
            if (nf.props) |o| {
                for (o.symbol_props.items) |p| {
                    try out.items.append(vm.heap.alloc(), .{ .symbol = p.sym });
                }
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectKeys(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            for (o.props.items) |p| {
                if (!p.enumerable) continue;
                try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(p.key) });
            }
        },
        .array => |a| {
            for (0..a.items.items.len) |i| {
                const s = try std.fmt.allocPrint(vm.backing, "{d}", .{i});
                defer vm.backing.free(s);
                try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s) });
            }
        },
        .proxy => {
            const keys = try vm.ownKeys(args[0]);
            for (keys.items.items) |k| {
                if (k == .string) try out.items.append(vm.heap.alloc(), k);
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectValues(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            for (o.props.items) |p| {
                if (!p.enumerable) continue;
                const v = if (p.getter) |g| try vm.callValue(g, args[0], &.{}) else p.val;
                try out.items.append(vm.heap.alloc(), v);
            }
        },
        .array => |a| {
            for (a.items.items) |it| {
                try out.items.append(vm.heap.alloc(), it);
            }
        },
        .proxy => {
            const keys = try vm.ownKeys(args[0]);
            for (keys.items.items) |k| {
                if (k == .string) {
                    const v = try vm.getProperty(args[0], k);
                    try out.items.append(vm.heap.alloc(), v);
                }
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectEntries(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            for (o.props.items) |p| {
                if (!p.enumerable) continue;
                const v = if (p.getter) |g| try vm.callValue(g, args[0], &.{}) else p.val;
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(p.key) });
                try pair.items.append(vm.heap.alloc(), v);
                try out.items.append(vm.heap.alloc(), .{ .array = pair });
            }
        },
        .array => |a| {
            var buf: [32]u8 = undefined;
            for (a.items.items, 0..) |it, i| {
                const k = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(k) });
                try pair.items.append(vm.heap.alloc(), it);
                try out.items.append(vm.heap.alloc(), .{ .array = pair });
            }
        },
        .proxy => {
            const keys = try vm.ownKeys(args[0]);
            for (keys.items.items) |k| {
                if (k == .string) {
                    const v = try vm.getProperty(args[0], k);
                    const pair = try vm.heap.newArray();
                    try pair.items.append(vm.heap.alloc(), k);
                    try pair.items.append(vm.heap.alloc(), v);
                    try out.items.append(vm.heap.alloc(), .{ .array = pair });
                }
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectFromEntries(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Object.fromEntries requires an iterable");
    }
    const obj = try vm.heap.newObject(vm.object_proto);
    switch (args[0]) {
        .array => |arr| {
            for (arr.items.items) |entry| {
                if (entry == .array) {
                    const k_val = if (entry.array.items.items.len > 0) entry.array.items.items[0] else .undefined;
                    const v_val = if (entry.array.items.items.len > 1) entry.array.items.items[1] else .undefined;
                    const ks = try vm.valueToString(k_val);
                    try obj.set(vm.heap.alloc(), ks.bytes, v_val);
                } else if (entry == .object) {
                    const k_val = entry.object.get("0") orelse .undefined;
                    const v_val = entry.object.get("1") orelse .undefined;
                    const ks = try vm.valueToString(k_val);
                    try obj.set(vm.heap.alloc(), ks.bytes, v_val);
                } else {
                    return vm.throwJsError("TypeError", "Iterator value is not an entry object");
                }
            }
        },
        .map => |m| {
            for (m.entries.items) |e| {
                const ks = try vm.valueToString(e.key);
                try obj.set(vm.heap.alloc(), ks.bytes, e.val);
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                try obj.set(vm.heap.alloc(), e.key, .{ .string = try vm.heap.newString(e.val) });
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |entry| {
                if (entry == .array) {
                    const k_val = if (entry.array.items.items.len > 0) entry.array.items.items[0] else .undefined;
                    const v_val = if (entry.array.items.items.len > 1) entry.array.items.items[1] else .undefined;
                    const ks = try vm.valueToString(k_val);
                    try obj.set(vm.heap.alloc(), ks.bytes, v_val);
                } else if (entry == .object) {
                    const k_val = entry.object.get("0") orelse .undefined;
                    const v_val = entry.object.get("1") orelse .undefined;
                    const ks = try vm.valueToString(k_val);
                    try obj.set(vm.heap.alloc(), ks.bytes, v_val);
                } else {
                    return vm.throwJsError("TypeError", "Iterator value is not an entry object");
                }
            }
        },
    }
    return .{ .object = obj };
}

fn objectAssign(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] != .object) {
        return vm.throwJsError("TypeError", "Object.assign target must be an object");
    }
    const target = args[0].object;
    for (args[1..]) |src| {
        if (src == .object) {
            for (src.object.props.items) |p| {
                if (!p.enumerable) continue;
                const v = if (p.getter) |g| try vm.callValue(g, src, &.{}) else p.val;
                try target.set(vm.heap.alloc(), p.key, v);
            }
            for (src.object.symbol_props.items) |sp| {
                if (!sp.enumerable) continue;
                const v = if (sp.getter) |g| try vm.callValue(g, src, &.{}) else sp.val;
                try target.setSymbol(vm.heap.alloc(), sp.sym, v);
            }
        }
    }
    return .{ .object = target };
}

fn objectCreate(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const proto: ?*value.JsObject = if (args.len > 0 and args[0] == .object)
        args[0].object
    else if (args.len > 0 and args[0] == .null_val)
        null
    else
        return vm.throwJsError("TypeError", "Object.create prototype must be an object or null");
    const obj = try vm.heap.newObject(proto);
    const res = Value{ .object = obj };
    if (args.len > 1 and args[1] != .undefined) {
        try es6_builtins.definePropertiesOnTarget(vm, res, args[1]);
    }
    return res;
}

// ---------------------------------------------------------------------------
// Array
// ---------------------------------------------------------------------------

fn arrayCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try vm.heap.newArray();
    if (args.len == 1 and args[0] == .number) {
        const n = args[0].number;
        if (n < 0 or @trunc(n) != n or std.math.isNan(n) or std.math.isInf(n)) {
            return vm.throwJsError("RangeError", "Invalid array length");
        }
        const len: usize = @intFromFloat(n);
        if (len > vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
        for (0..len) |_| try arr.items.append(vm.heap.alloc(), .undefined);
        return .{ .array = arr };
    }
    for (args) |a| try arr.items.append(vm.heap.alloc(), a);
    return .{ .array = arr };
}

fn arrayIsArray(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return .{ .bool_val = args.len > 0 and args[0] == .array };
}

fn arrayFrom(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .array = try vm.heap.newArray() };
    const out = vm.collectIterable(args[0]) catch |err| switch (err) {
        error.JsException => blk: {
            // Check array-like object ({ length: N, ... })
            if (args[0] == .object) {
                if (args[0].object.get("length")) |len_v| {
                    vm.thrown = null;
                    const arr = try vm.heap.newArray();
                    const n_f = len_v.toNumber();
                    if (!std.math.isNan(n_f) and n_f > 0) {
                        const n: usize = @intFromFloat(@min(n_f, @as(f64, @floatFromInt(vm.limits.max_collection_entries))));
                        for (0..n) |i| {
                            var buf: [32]u8 = undefined;
                            const k = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                            try arr.items.append(vm.heap.alloc(), args[0].object.get(k) orelse .undefined);
                        }
                    }
                    break :blk arr;
                }
            }
            vm.thrown = null;
            break :blk try vm.heap.newArray();
        },
        else => return err,
    };
    if (args.len >= 2 and (args[1] == .function or args[1] == .native_fn)) {
        for (out.items.items, 0..) |*it, i| {
            it.* = try vm.callValue(args[1], .undefined, &.{ it.*, .{ .number = @floatFromInt(i) } });
        }
    }
    return .{ .array = out };
}

fn arrayOf(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    for (args) |a| try out.items.append(vm.heap.alloc(), a);
    return .{ .array = out };
}

fn requireArray(vm: *Vm, this_val: Value) vm_mod.Error!*value.JsArray {
    if (this_val != .array) return vm.throwJsError("TypeError", "Expected Array receiver");
    return this_val.array;
}

fn normalizeIndex(val: Value, len: usize) usize {
    const n = val.toNumber();
    if (std.math.isNan(n)) return 0;
    if (n < 0) {
        const offset: f64 = @as(f64, @floatFromInt(len)) + @trunc(n);
        if (offset <= 0) return 0;
        return @intFromFloat(offset);
    }
    const clamped: usize = if (n >= @as(f64, @floatFromInt(len))) len else @intFromFloat(@trunc(n));
    return clamped;
}

fn resolveAtIndex(val: Value, len: usize) ?usize {
    const n = val.toNumber();
    if (std.math.isNan(n)) return if (len > 0) 0 else null;
    if (std.math.isInf(n)) return null;
    const tr = @trunc(n);
    const k = if (tr >= 0) tr else @as(f64, @floatFromInt(len)) + tr;
    if (k < 0 or k >= @as(f64, @floatFromInt(len))) return null;
    return @intFromFloat(k);
}

fn arrayAt(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const idx_val = if (args.len > 0) args[0] else Value{ .number = 0.0 };
    const idx = resolveAtIndex(idx_val, arr.items.items.len) orelse return .undefined;
    return arr.items.items[idx];
}

fn arrayMap(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.map requires a callback");
    const cb = args[0];
    const out = try vm.heap.newArray();
    const len = arr.items.items.len;
    for (0..len) |i| {
        const res = try vm.callValue(cb, .undefined, &.{
            arr.items.items[i],
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        try out.items.append(vm.heap.alloc(), res);
    }
    return .{ .array = out };
}

fn arrayFilter(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.filter requires a callback");
    const cb = args[0];
    const out = try vm.heap.newArray();
    const len = arr.items.items.len;
    for (0..len) |i| {
        const item = arr.items.items[i];
        const keep = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (keep.isTruthy()) try out.items.append(vm.heap.alloc(), item);
    }
    return .{ .array = out };
}

fn arrayReduce(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.reduce requires a callback");
    const cb = args[0];
    const items = arr.items.items;
    var acc: Value = undefined;
    var start: usize = 0;
    if (args.len >= 2) {
        acc = args[1];
    } else {
        if (items.len == 0) return vm.throwJsError("TypeError", "Reduce of empty array with no initial value");
        acc = items[0];
        start = 1;
    }
    var i = start;
    while (i < items.len) : (i += 1) {
        acc = try vm.callValue(cb, .undefined, &.{
            acc,
            items[i],
            .{ .number = @floatFromInt(i) },
            this_val,
        });
    }
    return acc;
}

fn arrayReduceRight(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.reduceRight requires a callback");
    const cb = args[0];
    const items = arr.items.items;
    var acc: Value = undefined;
    var idx: usize = items.len;
    if (args.len >= 2) {
        acc = args[1];
    } else {
        if (items.len == 0) return vm.throwJsError("TypeError", "Reduce of empty array with no initial value");
        idx -= 1;
        acc = items[idx];
    }
    while (idx > 0) {
        idx -= 1;
        acc = try vm.callValue(cb, .undefined, &.{
            acc,
            items[idx],
            .{ .number = @floatFromInt(idx) },
            this_val,
        });
    }
    return acc;
}

fn arrayForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.forEach requires a callback");
    const cb = args[0];
    const len = arr.items.items.len;
    for (0..len) |i| {
        _ = try vm.callValue(cb, .undefined, &.{
            arr.items.items[i],
            .{ .number = @floatFromInt(i) },
            this_val,
        });
    }
    return .undefined;
}

fn arrayFind(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.find requires a callback");
    const cb = args[0];
    for (arr.items.items, 0..) |item, i| {
        const res = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (res.isTruthy()) return item;
    }
    return .undefined;
}

fn arrayFindIndex(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.findIndex requires a callback");
    const cb = args[0];
    for (arr.items.items, 0..) |item, i| {
        const res = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (res.isTruthy()) return .{ .number = @floatFromInt(i) };
    }
    return .{ .number = -1.0 };
}

fn arrayFindLast(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Array.prototype.findLast requires a callback");
    }
    const cb = args[0];
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = arr.items.items.len;
    while (i > 0) {
        i -= 1;
        const item = arr.items.items[i];
        const res = try vm.callValue(cb, this_arg, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (res.isTruthy()) return item;
    }
    return .undefined;
}

fn arrayFindLastIndex(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Array.prototype.findLastIndex requires a callback");
    }
    const cb = args[0];
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = arr.items.items.len;
    while (i > 0) {
        i -= 1;
        const item = arr.items.items[i];
        const res = try vm.callValue(cb, this_arg, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (res.isTruthy()) return .{ .number = @floatFromInt(i) };
    }
    return .{ .number = -1.0 };
}

fn arraySome(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.some requires a callback");
    const cb = args[0];
    for (arr.items.items, 0..) |item, i| {
        const res = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (res.isTruthy()) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn arrayEvery(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.every requires a callback");
    const cb = args[0];
    for (arr.items.items, 0..) |item, i| {
        const res = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (!res.isTruthy()) return .{ .bool_val = false };
    }
    return .{ .bool_val = true };
}

fn flattenInto(vm: *Vm, out: *value.JsArray, src: *const value.JsArray, depth: usize, cur_depth: usize) vm_mod.Error!void {
    if (cur_depth >= 64) return vm.throwJsError("RangeError", "Array.prototype.flat nesting too deep");
    for (src.items.items) |item| {
        if (item == .array and depth > 0) {
            try flattenInto(vm, out, item.array, depth - 1, cur_depth + 1);
        } else {
            if (out.items.items.len >= vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
            try out.items.append(vm.heap.alloc(), item);
        }
    }
}

fn arrayFlat(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    var depth: usize = 1;
    if (args.len > 0 and args[0] != .undefined) {
        const n = args[0].toNumber();
        if (std.math.isNan(n) or n <= 0) {
            depth = 0;
        } else if (std.math.isInf(n) or n > 64.0) {
            depth = 64;
        } else {
            depth = @intFromFloat(@trunc(n));
        }
    }
    const out = try vm.heap.newArray();
    try flattenInto(vm, out, arr, depth, 0);
    return .{ .array = out };
}

fn arrayFlatMap(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.flatMap requires a callback");
    const cb = args[0];
    const out = try vm.heap.newArray();
    const len = arr.items.items.len;
    for (0..len) |i| {
        const mapped = try vm.callValue(cb, .undefined, &.{
            arr.items.items[i],
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (mapped == .array) {
            for (mapped.array.items.items) |sub| {
                if (out.items.items.len >= vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
                try out.items.append(vm.heap.alloc(), sub);
            }
        } else {
            if (out.items.items.len >= vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
            try out.items.append(vm.heap.alloc(), mapped);
        }
    }
    return .{ .array = out };
}

fn arraySlice(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const len = arr.items.items.len;
    const start = if (args.len > 0 and args[0] != .undefined) normalizeIndex(args[0], len) else 0;
    const end = if (args.len > 1 and args[1] != .undefined) normalizeIndex(args[1], len) else len;
    const out = try vm.heap.newArray();
    if (end > start) {
        for (arr.items.items[start..end]) |it| try out.items.append(vm.heap.alloc(), it);
    }
    return .{ .array = out };
}

fn arraySplice(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.frozen) return vm.throwJsError("TypeError", "Cannot modify frozen array");
    const len = arr.items.items.len;
    const removed = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = removed };

    const start = normalizeIndex(args[0], len);
    const max_del = len - start;
    const del_count: usize = if (args.len >= 2) blk: {
        const n = args[1].toNumber();
        if (std.math.isNan(n) or n <= 0) break :blk 0;
        if (n >= @as(f64, @floatFromInt(max_del))) break :blk max_del;
        break :blk @intFromFloat(@trunc(n));
    } else max_del;

    for (0..del_count) |_| {
        const item = arr.items.orderedRemove(start);
        try removed.items.append(vm.heap.alloc(), item);
    }
    if (args.len > 2) {
        for (args[2..], 0..) |ins, offset| {
            try arr.items.insert(vm.heap.alloc(), start + offset, ins);
        }
    }
    return .{ .array = removed };
}

fn arrayPush(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.frozen) return vm.throwJsError("TypeError", "Cannot modify frozen array");
    for (args) |a| try arr.items.append(vm.heap.alloc(), a);
    return .{ .number = @floatFromInt(arr.items.items.len) };
}

fn arrayPop(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.frozen) return vm.throwJsError("TypeError", "Cannot modify frozen array");
    if (arr.items.items.len == 0) return .undefined;
    return arr.items.pop().?;
}

fn arrayShift(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.frozen) return vm.throwJsError("TypeError", "Cannot modify frozen array");
    if (arr.items.items.len == 0) return .undefined;
    return arr.items.orderedRemove(0);
}

fn arrayUnshift(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.frozen) return vm.throwJsError("TypeError", "Cannot modify frozen array");
    for (args, 0..) |a, i| {
        try arr.items.insert(vm.heap.alloc(), i, a);
    }
    return .{ .number = @floatFromInt(arr.items.items.len) };
}

pub fn arrayJoin(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const sep: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        ",";

    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);
    try vm.joinArray(&buf, arr, sep);
    return .{ .string = try vm.heap.newString(buf.items) };
}

pub fn arrayToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val.isNullish()) return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    if (!this_val.isObjectLike()) return try objectToString(vm_ptr, null, this_val, &.{});
    const join = try vm.getProperty(this_val, .{ .string = try vm.heap.newString("join") });
    if (join == .native_fn and join.native_fn.func == &arrayJoin) {
        if (this_val == .array) return .{ .string = try vm.valueToString(this_val) };
        // The built-in join only reads real arrays, not a proxy for one.
        return try objectToString(vm_ptr, null, this_val, &.{});
    }
    if (join.isCallable()) return try vm.callValue(join, this_val, &.{});
    return try objectToString(vm_ptr, null, this_val, &.{});
}

fn arrayIncludes(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const target = if (args.len > 0) args[0] else .undefined;
    const from = if (args.len > 1) normalizeIndex(args[1], arr.items.items.len) else 0;
    for (arr.items.items[from..]) |it| {
        if (it.sameValueZero(target)) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn arrayIndexOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const target = if (args.len > 0) args[0] else .undefined;
    const from = if (args.len > 1) normalizeIndex(args[1], arr.items.items.len) else 0;
    var i = from;
    while (i < arr.items.items.len) : (i += 1) {
        if (arr.items.items[i].strictEquals(target)) {
            return .{ .number = @floatFromInt(i) };
        }
    }
    return .{ .number = -1.0 };
}

fn arrayConcat(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const out = try vm.heap.newArray();
    for (arr.items.items) |it| try out.items.append(vm.heap.alloc(), it);
    for (args) |arg| {
        if (arg == .array) {
            for (arg.array.items.items) |it| try out.items.append(vm.heap.alloc(), it);
        } else {
            try out.items.append(vm.heap.alloc(), arg);
        }
    }
    return .{ .array = out };
}

fn arraySort(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.frozen) return vm.throwJsError("TypeError", "Cannot modify frozen array");
    const cmp_fn: ?Value = if (args.len > 0 and (args[0] == .function or args[0] == .native_fn)) args[0] else null;
    const items = arr.items.items;
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const key = items[i];
        var j: usize = i;
        while (j > 0) {
            const prev = items[j - 1];
            const gt = if (cmp_fn) |cf| blk: {
                const res = try vm.callValue(cf, .undefined, &.{ prev, key });
                break :blk res.toNumber() > 0.0;
            } else blk: {
                const a_str = try vm.valueToString(prev);
                const b_str = try vm.valueToString(key);
                break :blk std.mem.order(u8, a_str.bytes, b_str.bytes) == .gt;
            };
            if (!gt) break;
            items[j] = prev;
            j -= 1;
        }
        items[j] = key;
    }
    return this_val;
}

// ---------------------------------------------------------------------------
// String
// ---------------------------------------------------------------------------

fn stringCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .string = try vm.heap.newString("") };
    if (args[0] == .symbol) {
        const formatted = try args[0].symbol.formatAlloc(vm.backing);
        defer vm.backing.free(formatted);
        return .{ .string = try vm.heap.newString(formatted) };
    }
    return .{ .string = try vm.valueToString(args[0]) };
}

fn stringFromCharCode(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);
    for (args) |a| {
        const cp: u21 = @intCast(@as(u16, @truncate(@as(u32, @bitCast(a.toInt32())))));
        var enc: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &enc) catch 0;
        try buf.appendSlice(vm.backing, enc[0..n]);
    }
    return .{ .string = try vm.heap.newString(buf.items) };
}

fn requireString(vm: *Vm, this_val: Value) vm_mod.Error![]const u8 {
    return (try vm.valueToString(this_val)).bytes;
}

fn stringSlice(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const start = if (args.len > 0 and args[0] != .undefined) normalizeIndex(args[0], s.len) else 0;
    const end = if (args.len > 1 and args[1] != .undefined) normalizeIndex(args[1], s.len) else s.len;
    if (end <= start) return .{ .string = try vm.heap.newString("") };
    return .{ .string = try vm.heap.newString(s[start..end]) };
}

fn clampSubstringIdx(val: Value, len: usize) usize {
    const n = val.toNumber();
    if (std.math.isNan(n) or n <= 0) return 0;
    if (std.math.isInf(n) or n >= @as(f64, @floatFromInt(len))) return len;
    return @intFromFloat(@trunc(n));
}

fn stringSubstring(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    var start = if (args.len > 0 and args[0] != .undefined) clampSubstringIdx(args[0], s.len) else 0;
    var end = if (args.len > 1 and args[1] != .undefined) clampSubstringIdx(args[1], s.len) else s.len;
    if (start > end) {
        const tmp = start;
        start = end;
        end = tmp;
    }
    return .{ .string = try vm.heap.newString(s[start..end]) };
}

fn stringSplit(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const out = try vm.heap.newArray();
    if (args.len == 0 or args[0] == .undefined) {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s) });
        return .{ .array = out };
    }
    const limit: usize = if (args.len >= 2 and args[1] != .undefined) blk: {
        const n = args[1].toNumber();
        if (std.math.isNan(n) or n < 0) break :blk 0;
        if (std.math.isInf(n)) break :blk std.math.maxInt(usize);
        break :blk @intFromFloat(@trunc(n));
    } else std.math.maxInt(usize);

    if (limit == 0) return .{ .array = out };

    if (args[0] == .regexp) {
        const re = args[0].regexp;
        var search_pos: usize = 0;
        var last_end: usize = 0;
        while (search_pos <= s.len and out.items.items.len < limit) {
            const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, search_pos, vm.limits.regexp);
            const m = maybe_m orelse break;

            if (m.start == m.end and m.end == last_end) {
                if (search_pos >= s.len) break;
                search_pos += 1;
                continue;
            }

            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[last_end..m.start]) });
            if (out.items.items.len >= limit) return .{ .array = out };

            var g: usize = 1;
            while (g < m.capture_count and out.items.items.len < limit) : (g += 1) {
                const sp = m.captures[g];
                if (sp.isMatched()) {
                    try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[sp.start..sp.end]) });
                } else {
                    try out.items.append(vm.heap.alloc(), .undefined);
                }
            }

            last_end = m.end;
            if (m.start == m.end) {
                if (m.end >= s.len) break;
                search_pos = m.end + 1;
            } else {
                search_pos = m.end;
            }
        }
        if (out.items.items.len < limit) {
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[last_end..]) });
        }
        return .{ .array = out };
    }

    const sep = (try vm.valueToString(args[0])).bytes;
    if (sep.len == 0) {
        for (0..s.len) |i| {
            if (out.items.items.len >= limit) break;
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[i .. i + 1]) });
        }
        return .{ .array = out };
    }

    var it = std.mem.splitSequence(u8, s, sep);
    while (it.next()) |part| {
        if (out.items.items.len >= limit) break;
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(part) });
    }
    return .{ .array = out };
}

fn stringTrim(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const t = std.mem.trim(u8, s, " \t\n\r\x0c\x0b");
    return .{ .string = try vm.heap.newString(t) };
}

fn stringTrimStart(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const t = std.mem.trimStart(u8, s, " \t\n\r\x0c\x0b");
    return .{ .string = try vm.heap.newString(t) };
}

fn stringTrimEnd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const t = std.mem.trimEnd(u8, s, " \t\n\r\x0c\x0b");
    return .{ .string = try vm.heap.newString(t) };
}

fn appendExpandedReplacement(
    allocator: std.mem.Allocator,
    buf: *std.ArrayListUnmanaged(u8),
    input: []const u8,
    m: regexp.Match,
    repl: []const u8,
) !void {
    var i: usize = 0;
    while (i < repl.len) {
        if (repl[i] == '$' and i + 1 < repl.len) {
            const next = repl[i + 1];
            switch (next) {
                '$' => {
                    try buf.append(allocator, '$');
                    i += 2;
                    continue;
                },
                '&' => {
                    try buf.appendSlice(allocator, input[m.start..m.end]);
                    i += 2;
                    continue;
                },
                '`' => {
                    try buf.appendSlice(allocator, input[0..m.start]);
                    i += 2;
                    continue;
                },
                '\'' => {
                    try buf.appendSlice(allocator, input[m.end..]);
                    i += 2;
                    continue;
                },
                '1'...'9' => {
                    var idx: usize = next - '0';
                    var adv: usize = 2;
                    if (i + 2 < repl.len and repl[i + 2] >= '0' and repl[i + 2] <= '9') {
                        const two = idx * 10 + (repl[i + 2] - '0');
                        if (two < m.capture_count) {
                            idx = two;
                            adv = 3;
                        }
                    }
                    if (idx < m.capture_count) {
                        const sp = m.captures[idx];
                        if (sp.isMatched()) {
                            try buf.appendSlice(allocator, input[sp.start..sp.end]);
                        }
                        i += adv;
                        continue;
                    }
                },
                else => {},
            }
        }
        try buf.append(allocator, repl[i]);
        i += 1;
    }
}

fn stringReplace(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .string = try vm.heap.newString(s) };

    const repl_arg = if (args.len >= 2) args[1] else Value.undefined;
    const is_fn = repl_arg == .function or repl_arg == .native_fn;

    if (args[0] == .regexp) {
        const re = args[0].regexp;
        const global = re.compiled.flags.global;
        if (global) re.last_index = 0;

        const repl_str = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(vm.backing);

        var search_pos: usize = 0;
        var last_end: usize = 0;
        var matched_any = false;

        while (search_pos <= s.len) {
            const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, search_pos, vm.limits.regexp);
            const m = maybe_m orelse break;
            matched_any = true;

            try buf.appendSlice(vm.backing, s[last_end..m.start]);
            if (is_fn) {
                var cb_args: std.ArrayListUnmanaged(Value) = .empty;
                defer cb_args.deinit(vm.backing);
                try cb_args.append(vm.backing, .{ .string = try vm.heap.newString(s[m.start..m.end]) });
                var g: usize = 1;
                while (g < m.capture_count) : (g += 1) {
                    const sp = m.captures[g];
                    if (sp.isMatched()) {
                        try cb_args.append(vm.backing, .{ .string = try vm.heap.newString(s[sp.start..sp.end]) });
                    } else {
                        try cb_args.append(vm.backing, .undefined);
                    }
                }
                try cb_args.append(vm.backing, .{ .number = @floatFromInt(m.start) });
                try cb_args.append(vm.backing, .{ .string = try vm.heap.newString(s) });
                const cb_res = try vm.callValue(repl_arg, .undefined, cb_args.items);
                const cb_str = try vm.valueToString(cb_res);
                try buf.appendSlice(vm.backing, cb_str.bytes);
            } else {
                try appendExpandedReplacement(vm.backing, &buf, s, m, repl_str);
            }

            last_end = m.end;
            if (!global) break;
            if (m.start == m.end) {
                if (m.end >= s.len) break;
                search_pos = m.end + 1;
            } else {
                search_pos = m.end;
            }
        }

        if (!matched_any) return .{ .string = try vm.heap.newString(s) };
        try buf.appendSlice(vm.backing, s[last_end..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }

    const needle = (try vm.valueToString(args[0])).bytes;
    const repl = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

    if (std.mem.indexOf(u8, s, needle)) |idx| {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(vm.backing);
        try buf.appendSlice(vm.backing, s[0..idx]);
        if (is_fn) {
            const cb_args = [_]Value{
                .{ .string = try vm.heap.newString(needle) },
                .{ .number = @floatFromInt(idx) },
                .{ .string = try vm.heap.newString(s) },
            };
            const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
            const cb_str = try vm.valueToString(cb_res);
            try buf.appendSlice(vm.backing, cb_str.bytes);
        } else {
            try buf.appendSlice(vm.backing, repl);
        }
        try buf.appendSlice(vm.backing, s[idx + needle.len ..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }
    return .{ .string = try vm.heap.newString(s) };
}

fn stringReplaceAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .string = try vm.heap.newString(s) };

    if (args[0] == .regexp) {
        if (!args[0].regexp.compiled.flags.global) {
            return vm.throwJsError("TypeError", "String.prototype.replaceAll called with a non-global RegExp");
        }
        return try stringReplace(vm_ptr, null, this_val, args);
    }

    const repl_arg = if (args.len >= 2) args[1] else Value.undefined;
    const is_fn = repl_arg == .function or repl_arg == .native_fn;
    const needle = (try vm.valueToString(args[0])).bytes;
    const repl = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);

    if (needle.len == 0) {
        var pos: usize = 0;
        while (pos <= s.len) : (pos += 1) {
            if (is_fn) {
                const cb_args = [_]Value{
                    .{ .string = try vm.heap.newString("") },
                    .{ .number = @floatFromInt(pos) },
                    .{ .string = try vm.heap.newString(s) },
                };
                const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
                const cb_str = try vm.valueToString(cb_res);
                if (buf.items.len + cb_str.bytes.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
                try buf.appendSlice(vm.backing, cb_str.bytes);
            } else {
                if (buf.items.len + repl.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
                try buf.appendSlice(vm.backing, repl);
            }
            if (pos < s.len) try buf.append(vm.backing, s[pos]);
        }
        return .{ .string = try vm.heap.newString(buf.items) };
    }

    var pos: usize = 0;
    while (pos <= s.len) {
        if (std.mem.indexOfPos(u8, s, pos, needle)) |idx| {
            try buf.appendSlice(vm.backing, s[pos..idx]);
            if (is_fn) {
                const cb_args = [_]Value{
                    .{ .string = try vm.heap.newString(needle) },
                    .{ .number = @floatFromInt(idx) },
                    .{ .string = try vm.heap.newString(s) },
                };
                const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
                const cb_str = try vm.valueToString(cb_res);
                if (buf.items.len + cb_str.bytes.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
                try buf.appendSlice(vm.backing, cb_str.bytes);
            } else {
                if (buf.items.len + repl.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
                try buf.appendSlice(vm.backing, repl);
            }
            pos = idx + needle.len;
        } else {
            try buf.appendSlice(vm.backing, s[pos..]);
            break;
        }
    }
    return .{ .string = try vm.heap.newString(buf.items) };
}

fn stringMatch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const re: *value.JsRegExp = if (args.len > 0 and args[0] == .regexp)
        args[0].regexp
    else blk: {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        break :blk vm.heap.newRegExp(pat, "") catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.HeapLimitExceeded => return error.HeapLimitExceeded,
            error.StringLimitExceeded => return error.StringLimitExceeded,
            else => return vm.throwJsError("SyntaxError", "Invalid regular expression"),
        };
    };

    if (!re.compiled.flags.global) {
        const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, 0, vm.limits.regexp);
        const m = maybe_m orelse return .null_val;
        return try buildMatchArray(vm, s, m);
    }

    re.last_index = 0;
    const out = try vm.heap.newArray();
    var search_pos: usize = 0;
    while (search_pos <= s.len) {
        const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, search_pos, vm.limits.regexp);
        const m = maybe_m orelse break;
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[m.start..m.end]) });
        if (m.start == m.end) {
            if (m.end >= s.len) break;
            search_pos = m.end + 1;
        } else {
            search_pos = m.end;
        }
    }
    if (out.items.items.len == 0) return .null_val;
    return .{ .array = out };
}

fn stringSearch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const re: *value.JsRegExp = if (args.len > 0 and args[0] == .regexp)
        args[0].regexp
    else blk: {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        break :blk vm.heap.newRegExp(pat, "") catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.HeapLimitExceeded => return error.HeapLimitExceeded,
            error.StringLimitExceeded => return error.StringLimitExceeded,
            else => return vm.throwJsError("SyntaxError", "Invalid regular expression"),
        };
    };
    const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, 0, vm.limits.regexp);
    if (maybe_m) |m| return .{ .number = @floatFromInt(m.start) };
    return .{ .number = -1.0 };
}

fn matchAllNext(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .object) return vm.throwJsError("TypeError", "Invalid matchAll iterator");
    const state = this_val.object;
    const done_val = state.getOwn("__done") orelse Value{ .bool_val = true };
    if (done_val.isTruthy()) {
        const res = try vm.heap.newObject(vm.object_proto);
        try res.set(vm.heap.alloc(), "value", .undefined);
        try res.set(vm.heap.alloc(), "done", .{ .bool_val = true });
        return .{ .object = res };
    }
    const str_val = state.getOwn("__str") orelse return vm.throwJsError("TypeError", "Invalid matchAll iterator");
    const re_val = state.getOwn("__re") orelse return vm.throwJsError("TypeError", "Invalid matchAll iterator");
    const s = str_val.string.bytes;
    const re = re_val.regexp;

    const start_pos = re.last_index;
    if (start_pos > s.len) {
        try state.set(vm.heap.alloc(), "__done", .{ .bool_val = true });
        const res = try vm.heap.newObject(vm.object_proto);
        try res.set(vm.heap.alloc(), "value", .undefined);
        try res.set(vm.heap.alloc(), "done", .{ .bool_val = true });
        return .{ .object = res };
    }
    const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, start_pos, vm.limits.regexp);
    const m = maybe_m orelse {
        try state.set(vm.heap.alloc(), "__done", .{ .bool_val = true });
        const res = try vm.heap.newObject(vm.object_proto);
        try res.set(vm.heap.alloc(), "value", .undefined);
        try res.set(vm.heap.alloc(), "done", .{ .bool_val = true });
        return .{ .object = res };
    };
    if (m.start == m.end) {
        if (m.end >= s.len) {
            re.last_index = s.len + 1;
        } else if (re.compiled.flags.unicode) {
            const seq = std.unicode.utf8ByteSequenceLength(s[m.end]) catch 1;
            const step = if (m.end + seq <= s.len) seq else 1;
            re.last_index = m.end + step;
        } else {
            re.last_index = m.end + 1;
        }
    } else {
        re.last_index = m.end;
    }
    const match_arr = try buildMatchArray(vm, s, m);
    const res = try vm.heap.newObject(vm.object_proto);
    try res.set(vm.heap.alloc(), "value", match_arr);
    try res.set(vm.heap.alloc(), "done", .{ .bool_val = false });
    return .{ .object = res };
}

fn matchAllReturnThis(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return this_val;
}

fn stringMatchAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    var cloned: *value.JsRegExp = undefined;
    if (args.len > 0 and args[0] == .regexp) {
        const orig = args[0].regexp;
        if (!orig.compiled.flags.global) {
            return vm.throwJsError("TypeError", "String.prototype.matchAll called with a non-global RegExp");
        }
        cloned = vm.heap.newRegExp(orig.source, orig.flags_str) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.HeapLimitExceeded => return error.HeapLimitExceeded,
            error.StringLimitExceeded => return error.StringLimitExceeded,
            else => return vm.throwJsError("SyntaxError", "Invalid regular expression"),
        };
        cloned.last_index = orig.last_index;
    } else {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        cloned = vm.heap.newRegExp(pat, "g") catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.HeapLimitExceeded => return error.HeapLimitExceeded,
            error.StringLimitExceeded => return error.StringLimitExceeded,
            else => return vm.throwJsError("SyntaxError", "Invalid regular expression"),
        };
    }
    const iter = try vm.heap.newObject(vm.object_proto);
    try iter.set(vm.heap.alloc(), "__str", .{ .string = try vm.heap.newString(s) });
    try iter.set(vm.heap.alloc(), "__re", .{ .regexp = cloned });
    try iter.set(vm.heap.alloc(), "__done", .{ .bool_val = false });
    const next_fn = try vm.heap.newNativeFn("next", matchAllNext, null);
    try iter.set(vm.heap.alloc(), "next", .{ .native_fn = next_fn });
    const self_iter = try vm.heap.newNativeFn("[Symbol.iterator]", matchAllReturnThis, null);
    try iter.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = self_iter });
    return .{ .object = iter };
}

fn stringStartsWith(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const prefix = (try vm.valueToString(args[0])).bytes;
    const pos = if (args.len > 1) normalizeIndex(args[1], s.len) else 0;
    return .{ .bool_val = std.mem.startsWith(u8, s[pos..], prefix) };
}

fn stringEndsWith(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const suffix = (try vm.valueToString(args[0])).bytes;
    const end = if (args.len > 1 and args[1] != .undefined) normalizeIndex(args[1], s.len) else s.len;
    return .{ .bool_val = std.mem.endsWith(u8, s[0..end], suffix) };
}

fn stringIncludes(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const needle = (try vm.valueToString(args[0])).bytes;
    const pos = if (args.len > 1) normalizeIndex(args[1], s.len) else 0;
    return .{ .bool_val = std.mem.indexOf(u8, s[pos..], needle) != null };
}

fn stringIndexOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .number = -1.0 };
    const needle = (try vm.valueToString(args[0])).bytes;
    const pos = if (args.len > 1) normalizeIndex(args[1], s.len) else 0;
    if (std.mem.indexOf(u8, s[pos..], needle)) |rel| {
        return .{ .number = @floatFromInt(pos + rel) };
    }
    return .{ .number = -1.0 };
}

fn stringToLowerCase(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const buf = try vm.backing.alloc(u8, s.len);
    defer vm.backing.free(buf);
    for (s, 0..) |c, i| buf[i] = std.ascii.toLower(c);
    return .{ .string = try vm.heap.newString(buf) };
}

fn stringToUpperCase(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const buf = try vm.backing.alloc(u8, s.len);
    defer vm.backing.free(buf);
    for (s, 0..) |c, i| buf[i] = std.ascii.toUpper(c);
    return .{ .string = try vm.heap.newString(buf) };
}

fn stringCharAt(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const n = if (args.len > 0) args[0].toNumber() else 0.0;
    if (std.math.isNan(n) or n < 0) return .{ .string = try vm.heap.newString("") };
    const idx: usize = @intFromFloat(@trunc(n));
    if (idx >= s.len) return .{ .string = try vm.heap.newString("") };
    return .{ .string = try vm.heap.newString(s[idx .. idx + 1]) };
}

fn stringAt(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const idx_val = if (args.len > 0) args[0] else Value{ .number = 0.0 };
    const idx = resolveAtIndex(idx_val, s.len) orelse return .undefined;
    return .{ .string = try vm.heap.newString(s[idx .. idx + 1]) };
}

fn stringPadImpl(vm: *Vm, s: []const u8, args: []const Value, pad_start: bool) vm_mod.Error!Value {
    if (args.len == 0) return .{ .string = try vm.heap.newString(s) };
    const n = args[0].toNumber();
    if (std.math.isNan(n) or n <= @as(f64, @floatFromInt(s.len))) {
        return .{ .string = try vm.heap.newString(s) };
    }
    if (std.math.isInf(n)) return error.StringLimitExceeded;
    const target_len: usize = @intFromFloat(@trunc(n));
    if (vm.heap.string_bytes + target_len > vm.heap.limits.max_string_bytes) {
        return error.StringLimitExceeded;
    }

    const pad_str: []const u8 = if (args.len >= 2 and args[1] != .undefined)
        (try vm.valueToString(args[1])).bytes
    else
        " ";
    if (pad_str.len == 0) return .{ .string = try vm.heap.newString(s) };

    const pad_needed = target_len - s.len;
    const buf = try vm.backing.alloc(u8, target_len);
    defer vm.backing.free(buf);

    if (pad_start) {
        var i: usize = 0;
        while (i < pad_needed) : (i += 1) {
            buf[i] = pad_str[i % pad_str.len];
        }
        @memcpy(buf[pad_needed..], s);
    } else {
        @memcpy(buf[0..s.len], s);
        var i: usize = 0;
        while (i < pad_needed) : (i += 1) {
            buf[s.len + i] = pad_str[i % pad_str.len];
        }
    }
    return .{ .string = try vm.heap.newString(buf) };
}

fn stringPadStart(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    return try stringPadImpl(vm, s, args, true);
}

fn stringPadEnd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    return try stringPadImpl(vm, s, args, false);
}

fn stringRepeat(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const n = if (args.len > 0) args[0].toNumber() else 0.0;
    if (std.math.isNan(n) or n == 0.0) return .{ .string = try vm.heap.newString("") };
    if (n < 0 or std.math.isInf(n)) return vm.throwJsError("RangeError", "Invalid count value for String.prototype.repeat");
    const count: usize = @intFromFloat(@trunc(n));
    if (count == 0 or s.len == 0) return .{ .string = try vm.heap.newString("") };
    const total = std.math.mul(usize, s.len, count) catch return error.StringLimitExceeded;
    if (vm.heap.string_bytes + total > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;

    const buf = try vm.backing.alloc(u8, total);
    defer vm.backing.free(buf);
    var offset: usize = 0;
    for (0..count) |_| {
        @memcpy(buf[offset .. offset + s.len], s);
        offset += s.len;
    }
    return .{ .string = try vm.heap.newString(buf) };
}

// ---------------------------------------------------------------------------
// Number & Math
// ---------------------------------------------------------------------------

fn numberCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = 0.0 };
    const vm = vmFromOpaque(vm_ptr);
    const arg = if (Vm.bigIntData(args[0]) != null) try vm.toPrimitive(args[0], .number) else args[0];
    if (arg == .bigint) {
        try vm.chargeBigInt(bigint.linearCost(arg.bigint.limbs.len, 0));
        return .{ .number = arg.bigint.toF64() };
    }
    return .{ .number = arg.toNumber() };
}

fn numberIsNaN(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0 or args[0] != .number) return .{ .bool_val = false };
    return .{ .bool_val = std.math.isNan(args[0].number) };
}

fn numberIsFinite(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0 or args[0] != .number) return .{ .bool_val = false };
    const n = args[0].number;
    return .{ .bool_val = !std.math.isNan(n) and !std.math.isInf(n) };
}

fn numberIsInteger(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0 or args[0] != .number) return .{ .bool_val = false };
    const n = args[0].number;
    return .{ .bool_val = !std.math.isNan(n) and !std.math.isInf(n) and @trunc(n) == n };
}

fn mathAbs(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @abs(args[0].toNumber()) };
}

fn mathFloor(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @floor(args[0].toNumber()) };
}

fn mathCeil(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @ceil(args[0].toNumber()) };
}

fn mathRound(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const n = args[0].toNumber();
    if (std.math.isNan(n) or std.math.isInf(n)) return .{ .number = n };
    return .{ .number = @floor(n + 0.5) };
}

fn mathTrunc(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @trunc(args[0].toNumber()) };
}

fn mathMin(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.inf(f64) };
    var best = std.math.inf(f64);
    for (args) |a| {
        const n = a.toNumber();
        if (std.math.isNan(n)) return .{ .number = std.math.nan(f64) };
        if (n < best) best = n;
    }
    return .{ .number = best };
}

fn mathMax(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = -std.math.inf(f64) };
    var best = -std.math.inf(f64);
    for (args) |a| {
        const n = a.toNumber();
        if (std.math.isNan(n)) return .{ .number = std.math.nan(f64) };
        if (n > best) best = n;
    }
    return .{ .number = best };
}

fn mathPow(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len < 2) return .{ .number = std.math.nan(f64) };
    return .{ .number = std.math.pow(f64, args[0].toNumber(), args[1].toNumber()) };
}

fn mathSqrt(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @sqrt(args[0].toNumber()) };
}

fn mathSin(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @sin(args[0].toNumber()) };
}

fn mathCos(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @cos(args[0].toNumber()) };
}

fn mathTan(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @tan(args[0].toNumber()) };
}

fn mathLog(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @log(args[0].toNumber()) };
}

fn mathExp(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @exp(args[0].toNumber()) };
}

fn mathSign(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const n = args[0].toNumber();
    if (std.math.isNan(n) or n == 0.0) return .{ .number = n };
    return .{ .number = if (n > 0.0) 1.0 else -1.0 };
}

// ---------------------------------------------------------------------------
// Map & Set
// ---------------------------------------------------------------------------

fn mapSetEntryBounded(vm: *Vm, m: *value.JsMap, k: Value, v: Value) vm_mod.Error!void {
    m.setBounded(vm.heap.alloc(), k, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Map maximum size exceeded");
        },
    };
}

fn setAddItemBounded(vm: *Vm, s: *value.JsSet, v: Value) vm_mod.Error!void {
    s.addBounded(vm.heap.alloc(), v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Set maximum size exceeded");
        },
    };
}

fn insertMapEntryValue(vm: *Vm, m: *value.JsMap, entry: Value) vm_mod.Error!void {
    switch (entry) {
        .array => |a| {
            const k = if (a.items.items.len > 0) a.items.items[0] else .undefined;
            const v = if (a.items.items.len > 1) a.items.items[1] else .undefined;
            try mapSetEntryBounded(vm, m, k, v);
        },
        .object => |o| {
            const k = o.get("0") orelse .undefined;
            const v = o.get("1") orelse .undefined;
            try mapSetEntryBounded(vm, m, k, v);
        },
        else => {
            return vm.throwJsError("TypeError", "Iterator value is not an entry object");
        },
    }
}

fn mapCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const m = try vm.heap.newMap();
    if (args.len == 0 or args[0].isNullish()) return .{ .map = m };
    switch (args[0]) {
        .array => |arr| {
            for (arr.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
        .map => |other| {
            for (other.entries.items) |e| {
                try mapSetEntryBounded(vm, m, e.key, e.val);
            }
        },
        .set => |s| {
            for (s.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                const ks = Value{ .string = try vm.heap.newString(e.key) };
                const vs = Value{ .string = try vm.heap.newString(e.val) };
                try mapSetEntryBounded(vm, m, ks, vs);
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
    }
    return .{ .map = m };
}

fn mapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return this_val.map.get(k) orelse .undefined;
}

fn mapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    try mapSetEntryBounded(vm, this_val.map, k, v);
    return this_val;
}

fn mapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.map.get(k) != null };
}

fn mapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.map.delete(k) };
}

fn mapClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    this_val.map.entries.items.len = 0;
    return .undefined;
}

fn mapForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Map.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = 0;
    while (i < this_val.map.entries.items.len) : (i += 1) {
        const e = this_val.map.entries.items[i];
        _ = try vm.callValue(args[0], this_arg, &.{ e.val, e.key, this_val });
    }
    return .undefined;
}

fn mapKeys(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    for (this_val.map.entries.items) |e| try out.items.append(vm.heap.alloc(), e.key);
    return .{ .array = out };
}

fn mapValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    for (this_val.map.entries.items) |e| try out.items.append(vm.heap.alloc(), e.val);
    return .{ .array = out };
}

fn mapEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    for (this_val.map.entries.items) |e| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), e.key);
        try pair.items.append(vm.heap.alloc(), e.val);
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

fn setCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try vm.heap.newSet();
    if (args.len == 0 or args[0].isNullish()) return .{ .set = s };
    switch (args[0]) {
        .array => |arr| {
            for (arr.items.items) |it| try setAddItemBounded(vm, s, it);
        },
        .set => |other| {
            for (other.items.items) |it| try setAddItemBounded(vm, s, it);
        },
        .map => |m| {
            for (m.entries.items) |e| {
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), e.key);
                try pair.items.append(vm.heap.alloc(), e.val);
                try setAddItemBounded(vm, s, .{ .array = pair });
            }
        },
        .string => |str| {
            for (0..str.bytes.len) |i| {
                const ch = try vm.heap.newString(str.bytes[i .. i + 1]);
                try setAddItemBounded(vm, s, .{ .string = ch });
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
                try setAddItemBounded(vm, s, .{ .array = pair });
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |it| try setAddItemBounded(vm, s, it);
        },
    }
    return .{ .set = s };
}

fn setAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try setAddItemBounded(vm, this_val.set, v);
    return this_val;
}

fn setHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.set.has(v) };
}

fn setDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.set.delete(v) };
}

fn setClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    this_val.set.items.items.len = 0;
    return .undefined;
}

fn setForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Set.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = 0;
    while (i < this_val.set.items.items.len) : (i += 1) {
        const it = this_val.set.items.items[i];
        _ = try vm.callValue(args[0], this_arg, &.{ it, it, this_val });
    }
    return .undefined;
}

fn setValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const out = try vm.heap.newArray();
    for (this_val.set.items.items) |it| try out.items.append(vm.heap.alloc(), it);
    return .{ .array = out };
}

fn setEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const out = try vm.heap.newArray();
    for (this_val.set.items.items) |it| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), it);
        try pair.items.append(vm.heap.alloc(), it);
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

// ---------------------------------------------------------------------------
// Promise
// ---------------------------------------------------------------------------

fn promiseResolveCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    const val = if (args.len > 0) args[0] else .undefined;
    try vm.resolvePromise(p, val);
    return .undefined;
}

fn promiseRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    if (p.state != .pending or p.resolving) return .undefined;
    const reason = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(p, false, reason);
    return .undefined;
}

fn promiseCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Promise resolver must be a function");
    }
    const p = try vm.heap.newPromise();
    const resolve_fn = try vm.heap.newNativeFn("resolve", promiseResolveCb, @ptrCast(p));
    const reject_fn = try vm.heap.newNativeFn("reject", promiseRejectCb, @ptrCast(p));
    _ = vm.callValue(args[0], .undefined, &.{
        .{ .native_fn = resolve_fn },
        .{ .native_fn = reject_fn },
    }) catch |err| {
        if (err == error.JsException) {
            const exc = vm.thrown orelse .undefined;
            vm.thrown = null;
            if (p.state == .pending and !p.resolving) {
                try vm.settlePromise(p, false, exc);
            }
            return .{ .promise = p };
        }
        return err;
    };
    return .{ .promise = p };
}

fn promiseResolve(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const val = if (args.len > 0) args[0] else .undefined;
    if (val == .promise) return val;
    const p = try vm.heap.newPromise();
    try vm.settlePromise(p, true, val);
    return .{ .promise = p };
}

fn promiseReject(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const reason = if (args.len > 0) args[0] else .undefined;
    const p = try vm.heap.newPromise();
    try vm.settlePromise(p, false, reason);
    return .{ .promise = p };
}

fn collectIterableToArray(vm: *Vm, val: Value) vm_mod.Error!?*value.JsArray {
    return vm.collectIterable(val) catch |err| switch (err) {
        error.JsException => {
            vm.thrown = null;
            return null;
        },
        else => return err,
    };
}

const PromiseAllState = struct {
    out_p: *value.JsPromise,
    results: *value.JsArray,
    remaining: usize,
    settled: bool = false,
};

const PromiseAllSlot = struct {
    state: *PromiseAllState,
    index: usize,
};

fn promiseAllFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    if (st.settled) return .undefined;
    st.results.items.items[slot.index] = if (args.len > 0) args[0] else .undefined;
    st.remaining -= 1;
    if (st.remaining == 0) {
        st.settled = true;
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const st: *PromiseAllState = @ptrCast(@alignCast(ctx.?));
    if (st.settled) return .undefined;
    st.settled = true;
    const reason = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(st.out_p, false, reason);
    return .undefined;
}

fn promiseAll(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.all argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    const results = try vm.heap.newArray();
    if (items.len == 0) {
        try vm.settlePromise(out_p, true, .{ .array = results });
        return .{ .promise = out_p };
    }
    try results.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = results,
        .remaining = items.len,
        .settled = false,
    };
    const on_rej = try vm.heap.newNativeFn("allReject", promiseAllRejectCb, @ptrCast(st));

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_ful = try vm.heap.newNativeFn("allFulfill", promiseAllFulfillCb, @ptrCast(slot));
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseAnyFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const st: *PromiseAllState = @ptrCast(@alignCast(ctx.?));
    if (st.settled) return .undefined;
    st.settled = true;
    const val = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(st.out_p, true, val);
    return .undefined;
}

fn promiseAnyRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    if (st.settled) return .undefined;
    st.results.items.items[slot.index] = if (args.len > 0) args[0] else .undefined;
    st.remaining -= 1;
    if (st.remaining == 0) {
        st.settled = true;
        const agg = try vm.heap.newAggregateError(st.results, "All promises were rejected");
        try vm.settlePromise(st.out_p, false, .{ .err = agg });
    }
    return .undefined;
}

fn promiseAny(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.any argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    if (items.len > vm.limits.max_collection_entries) {
        const err_obj = try vm.heap.newError("RangeError", "Promise.any iterable exceeds collection limit");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    }
    const errors_arr = try vm.heap.newArray();
    if (items.len == 0) {
        const agg = try vm.heap.newAggregateError(errors_arr, "All promises were rejected");
        try vm.settlePromise(out_p, false, .{ .err = agg });
        return .{ .promise = out_p };
    }
    try errors_arr.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = errors_arr,
        .remaining = items.len,
        .settled = false,
    };
    const on_ful = try vm.heap.newNativeFn("anyFulfill", promiseAnyFulfillCb, @ptrCast(st));

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_rej = try vm.heap.newNativeFn("anyReject", promiseAnyRejectCb, @ptrCast(slot));
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseAllSettledFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    const entry = try vm.heap.newObject(vm.object_proto);
    try entry.set(vm.heap.alloc(), "status", .{ .string = try vm.heap.newString("fulfilled") });
    try entry.set(vm.heap.alloc(), "value", if (args.len > 0) args[0] else .undefined);
    st.results.items.items[slot.index] = .{ .object = entry };
    st.remaining -= 1;
    if (st.remaining == 0) {
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllSettledRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    const entry = try vm.heap.newObject(vm.object_proto);
    try entry.set(vm.heap.alloc(), "status", .{ .string = try vm.heap.newString("rejected") });
    try entry.set(vm.heap.alloc(), "reason", if (args.len > 0) args[0] else .undefined);
    st.results.items.items[slot.index] = .{ .object = entry };
    st.remaining -= 1;
    if (st.remaining == 0) {
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllSettled(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.allSettled argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    const results = try vm.heap.newArray();
    if (items.len == 0) {
        try vm.settlePromise(out_p, true, .{ .array = results });
        return .{ .promise = out_p };
    }
    try results.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = results,
        .remaining = items.len,
        .settled = false,
    };

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_ful = try vm.heap.newNativeFn("allSettledFulfill", promiseAllSettledFulfillCb, @ptrCast(slot));
        const on_rej = try vm.heap.newNativeFn("allSettledReject", promiseAllSettledRejectCb, @ptrCast(slot));
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseRace(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.race argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    if (items.len == 0) return .{ .promise = out_p };

    const on_ful = try vm.heap.newNativeFn("raceResolve", promiseResolveCb, @ptrCast(out_p));
    const on_rej = try vm.heap.newNativeFn("raceReject", promiseRejectCb, @ptrCast(out_p));
    for (items) |it| {
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn attachReactionKind(
    vm: *Vm,
    p: *value.JsPromise,
    kind: value.PromiseReactionKind,
    on_ful: Value,
    on_rej: Value,
) vm_mod.Error!Value {
    p.handled = true;
    const next_p = try vm.heap.newPromise();
    const reaction = value.PromiseReaction{
        .kind = kind,
        .on_fulfilled = on_ful,
        .on_rejected = on_rej,
        .next_promise = next_p,
    };
    if (p.state == .pending) {
        try p.reactions.append(vm.heap.alloc(), reaction);
    } else {
        try vm.enqueueMicrotask(.{
            .reaction = reaction,
            .fulfilled = p.state == .fulfilled,
            .arg = p.result,
        });
    }
    return .{ .promise = next_p };
}

fn attachReaction(vm: *Vm, p: *value.JsPromise, on_ful: Value, on_rej: Value) vm_mod.Error!Value {
    return try attachReactionKind(vm, p, .then, on_ful, on_rej);
}

fn promiseThen(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const on_ful = if (args.len > 0) args[0] else .undefined;
    const on_rej = if (args.len > 1) args[1] else .undefined;
    return try attachReaction(vm, this_val.promise, on_ful, on_rej);
}

fn promiseCatch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const on_rej = if (args.len > 0) args[0] else .undefined;
    return try attachReaction(vm, this_val.promise, .undefined, on_rej);
}

fn promiseFinally(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const cb = if (args.len > 0) args[0] else .undefined;
    return try attachReactionKind(vm, this_val.promise, .finally, cb, .undefined);
}

// ---------------------------------------------------------------------------
// Errors & Console
// ---------------------------------------------------------------------------

fn installErrorCause(vm: *Vm, err_obj: *value.JsError, opts: Value) vm_mod.Error!void {
    if (!opts.isObjectLike()) return;
    const cause_key = Value{ .string = try vm.heap.newString("cause") };
    if (try vm.hasProperty(opts, cause_key)) {
        err_obj.cause = try vm.getProperty(opts, cause_key);
    }
}

fn makeError(vm: *Vm, name: []const u8, args: []const Value) vm_mod.Error!Value {
    const msg: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        "";
    const err_obj = try vm.heap.newError(name, msg);
    if (args.len > 1) {
        try installErrorCause(vm, err_obj, args[1]);
    }
    return .{ .err = err_obj };
}

fn errorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "Error", args);
}

fn typeErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "TypeError", args);
}

fn rangeErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "RangeError", args);
}

fn referenceErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "ReferenceError", args);
}

fn syntaxErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "SyntaxError", args);
}

fn aggregateErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const iterable = if (args.len > 0) args[0] else .undefined;
    const errors_arr = (try collectIterableToArray(vm, iterable)) orelse {
        return vm.throwJsError("TypeError", "AggregateError errors argument is not iterable");
    };
    if (errors_arr.items.items.len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "AggregateError errors exceeds collection limit");
    }
    const msg: []const u8 = if (args.len > 1 and args[1] != .undefined)
        (try vm.valueToString(args[1])).bytes
    else
        "";
    const err_obj = try vm.heap.newAggregateError(errors_arr, msg);
    if (args.len > 2) {
        try installErrorCause(vm, err_obj, args[2]);
    }
    return .{ .err = err_obj };
}

fn errorToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    return .{ .string = try vm.valueToString(this_val) };
}

fn consoleLog(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var line: std.ArrayListUnmanaged(u8) = .empty;
    defer line.deinit(vm.backing);
    for (args, 0..) |a, i| {
        if (i > 0) try line.append(vm.backing, ' ');
        const s = try vm.valueToString(a);
        try line.appendSlice(vm.backing, s.bytes);
    }
    try vm.appendConsoleLine(line.items);
    return .undefined;
}

// ---------------------------------------------------------------------------
// RegExp
// ---------------------------------------------------------------------------

fn buildMatchArray(vm: *Vm, input: []const u8, m: regexp.Match) vm_mod.Error!Value {
    const arr = try vm.heap.newArray();
    var i: usize = 0;
    while (i < m.capture_count) : (i += 1) {
        const sp = m.captures[i];
        if (sp.isMatched()) {
            try arr.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(input[sp.start..sp.end]) });
        } else {
            try arr.items.append(vm.heap.alloc(), .undefined);
        }
    }
    const props = try vm.heap.newObject(vm.object_proto);
    try props.set(vm.heap.alloc(), "index", .{ .number = @floatFromInt(m.start) });
    try props.set(vm.heap.alloc(), "input", .{ .string = try vm.heap.newString(input) });
    arr.props = props;
    return .{ .array = arr };
}

fn regExpCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var pattern: []const u8 = "";
    var flags_str: []const u8 = "";

    if (args.len > 0 and args[0] == .regexp) {
        const src_re = args[0].regexp;
        pattern = src_re.source;
        if (args.len > 1 and args[1] != .undefined) {
            flags_str = (try vm.valueToString(args[1])).bytes;
        } else {
            flags_str = src_re.flags_str;
        }
    } else {
        if (args.len > 0 and args[0] != .undefined) {
            pattern = (try vm.valueToString(args[0])).bytes;
        }
        if (args.len > 1 and args[1] != .undefined) {
            flags_str = (try vm.valueToString(args[1])).bytes;
        }
    }

    const re_obj = vm.heap.newRegExp(pattern, flags_str) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.HeapLimitExceeded => return error.HeapLimitExceeded,
        error.StringLimitExceeded => return error.StringLimitExceeded,
        else => return vm.throwJsError("SyntaxError", "Invalid regular expression"),
    };
    return .{ .regexp = re_obj };
}

fn regExpExec(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .regexp) return vm.throwJsError("TypeError", "RegExp.prototype.exec called on non-RegExp");
    const re = this_val.regexp;
    const input = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "undefined";

    const global = re.compiled.flags.global;
    const start_pos: usize = if (global) re.last_index else 0;
    if (start_pos > input.len) {
        if (global) re.last_index = 0;
        return .null_val;
    }

    const maybe_m = try regexp.exec(vm.backing, &re.compiled, input, start_pos, vm.limits.regexp);
    const m = maybe_m orelse {
        if (global) re.last_index = 0;
        return .null_val;
    };

    if (global) {
        re.last_index = m.end;
    }
    return try buildMatchArray(vm, input, m);
}

fn regExpTest(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const res = try regExpExec(vm_ptr, null, this_val, args);
    return .{ .bool_val = res != .null_val };
}

fn regExpToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .regexp) return vm.throwJsError("TypeError", "RegExp.prototype.toString called on non-RegExp");
    return .{ .string = try vm.valueToString(this_val) };
}

// ---------------------------------------------------------------------------
// URL & URLSearchParams
// ---------------------------------------------------------------------------

fn appendParamChecked(vm: *Vm, p: *value.JsUrlSearchParams, key: []const u8, val: []const u8) vm_mod.Error!void {
    if (p.entries.items.len >= url.MAX_PARAMS) {
        return vm.throwJsError("RangeError", "URLSearchParams parameter limit exceeded");
    }
    try p.entries.append(vm.heap.alloc(), .{
        .key = try vm.heap.alloc().dupe(u8, key),
        .val = try vm.heap.alloc().dupe(u8, val),
    });
}

fn uspCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try vm.heap.newUrlSearchParams();
    if (args.len == 0 or args[0] == .undefined) return .{ .url_search_params = p };

    switch (args[0]) {
        .url_search_params => |src| {
            for (src.entries.items) |e| {
                try appendParamChecked(vm, p, e.key, e.val);
            }
        },
        .array => |arr| {
            for (arr.items.items) |pair| {
                if (pair != .array or pair.array.items.items.len != 2) {
                    return vm.throwJsError("TypeError", "URLSearchParams sequence entry must be a [key, value] pair");
                }
                const k = (try vm.valueToString(pair.array.items.items[0])).bytes;
                const v = (try vm.valueToString(pair.array.items.items[1])).bytes;
                try appendParamChecked(vm, p, k, v);
            }
        },
        .object => |obj| {
            for (obj.props.items) |prop| {
                const v = (try vm.valueToString(prop.val)).bytes;
                try appendParamChecked(vm, p, prop.key, v);
            }
        },
        else => {
            const raw = (try vm.valueToString(args[0])).bytes;
            const parsed = url.parseQuery(vm.backing, raw) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return vm.throwJsError("RangeError", "Invalid or oversized URLSearchParams input"),
            };
            defer url.freeParams(vm.backing, parsed);
            for (parsed) |entry| {
                try appendParamChecked(vm, p, entry.key, entry.val);
            }
        },
    }
    return .{ .url_search_params = p };
}

fn requireUsp(vm: *Vm, this_val: Value) vm_mod.Error!*value.JsUrlSearchParams {
    if (this_val != .url_search_params) return vm.throwJsError("TypeError", "Expected URLSearchParams receiver");
    return this_val.url_search_params;
}

fn uspGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .null_val;
    const key = (try vm.valueToString(args[0])).bytes;
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            return .{ .string = try vm.heap.newString(e.val) };
        }
    }
    return .null_val;
}

fn uspGetAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    const key = (try vm.valueToString(args[0])).bytes;
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
        }
    }
    return .{ .array = out };
}

fn uspHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const key = (try vm.valueToString(args[0])).bytes;
    const has_val_filter = args.len >= 2 and args[1] != .undefined;
    const val_filter = if (has_val_filter) (try vm.valueToString(args[1])).bytes else "";
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            if (!has_val_filter or std.mem.eql(u8, e.val, val_filter)) {
                return .{ .bool_val = true };
            }
        }
    }
    return .{ .bool_val = false };
}

fn uspAppend(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "URLSearchParams.prototype.append requires 2 arguments");
    const k = (try vm.valueToString(args[0])).bytes;
    const v = (try vm.valueToString(args[1])).bytes;
    try appendParamChecked(vm, p, k, v);
    return .undefined;
}

fn uspSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "URLSearchParams.prototype.set requires 2 arguments");
    const k = (try vm.valueToString(args[0])).bytes;
    const v = (try vm.valueToString(args[1])).bytes;
    const owned_v = try vm.heap.alloc().dupe(u8, v);

    var found = false;
    var i: usize = 0;
    while (i < p.entries.items.len) {
        if (std.mem.eql(u8, p.entries.items[i].key, k)) {
            if (!found) {
                p.entries.items[i].val = owned_v;
                found = true;
                i += 1;
            } else {
                _ = p.entries.orderedRemove(i);
            }
        } else {
            i += 1;
        }
    }
    if (!found) {
        try appendParamChecked(vm, p, k, v);
    }
    return .undefined;
}

fn uspDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .undefined;
    const k = (try vm.valueToString(args[0])).bytes;
    const has_val_filter = args.len >= 2 and args[1] != .undefined;
    const val_filter = if (has_val_filter) (try vm.valueToString(args[1])).bytes else "";
    var i: usize = 0;
    while (i < p.entries.items.len) {
        if (std.mem.eql(u8, p.entries.items[i].key, k) and
            (!has_val_filter or std.mem.eql(u8, p.entries.items[i].val, val_filter)))
        {
            _ = p.entries.orderedRemove(i);
        } else {
            i += 1;
        }
    }
    return .undefined;
}

fn uspSort(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const items = p.entries.items;
    // Stable insertion sort by key.
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const key_entry = items[i];
        var j: usize = i;
        while (j > 0 and std.mem.order(u8, items[j - 1].key, key_entry.key) == .gt) {
            items[j] = items[j - 1];
            j -= 1;
        }
        items[j] = key_entry;
    }
    return .undefined;
}

fn uspKeys(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
    }
    return .{ .array = out };
}

fn uspValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
    }
    return .{ .array = out };
}

fn uspEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
        try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

fn uspForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "URLSearchParams.prototype.forEach requires a callback");
    for (p.entries.items) |e| {
        _ = try vm.callValue(args[0], .undefined, &.{
            .{ .string = try vm.heap.newString(e.val) },
            .{ .string = try vm.heap.newString(e.key) },
            this_val,
        });
    }
    return .undefined;
}

fn uspToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const formatted = try p.formatAlloc(vm.backing);
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn urlCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return vm.throwJsError("TypeError", "URL constructor requires at least 1 argument");
    const input = (try vm.valueToString(args[0])).bytes;

    var base_parsed: ?url.ParsedUrl = null;
    defer if (base_parsed) |*bp| bp.deinit(vm.backing);

    if (args.len >= 2 and args[1] != .undefined) {
        const base_str = (try vm.valueToString(args[1])).bytes;
        base_parsed = url.parseUrl(vm.backing, base_str, null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("TypeError", "Invalid base URL"),
        };
    }

    var parsed = url.parseUrl(vm.backing, input, if (base_parsed) |*bp| bp else null) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return vm.throwJsError("TypeError", "Invalid URL"),
    };
    defer parsed.deinit(vm.backing);

    const params = try vm.heap.newUrlSearchParams();
    if (parsed.search.len > 0) {
        const qp = url.parseQuery(vm.backing, parsed.search) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("RangeError", "URL query exceeds budget"),
        };
        defer url.freeParams(vm.backing, qp);
        for (qp) |entry| {
            try appendParamChecked(vm, params, entry.key, entry.val);
        }
    }

    const u = try vm.heap.newUrl(&parsed, params);
    return .{ .url = u };
}

fn urlToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .url) return vm.throwJsError("TypeError", "Expected URL receiver");
    const href = try this_val.url.formatHrefAlloc(vm.backing);
    defer vm.backing.free(href);
    return .{ .string = try vm.heap.newString(href) };
}

// ---------------------------------------------------------------------------
// Date (deterministic virtual-clock hook)
// ---------------------------------------------------------------------------

fn dateNow(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    return .{ .number = @floatFromInt(vm.virtual_now_ms) };
}

// ---------------------------------------------------------------------------
// Symbol & Default Iterators
// ---------------------------------------------------------------------------

fn symbolCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const desc: ?[]const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        null;
    return .{ .symbol = try vm.heap.newSymbol(desc) };
}

fn symbolFor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const key_val = if (args.len > 0) args[0] else .undefined;
    const key = (try vm.valueToString(key_val)).bytes;
    for (vm.symbol_registry.items) |entry| {
        if (std.mem.eql(u8, entry.key, key)) {
            return .{ .symbol = entry.sym };
        }
    }
    const sym = try vm.heap.newSymbol(key);
    const key_copy = try vm.heap.alloc().dupe(u8, key);
    try vm.symbol_registry.append(vm.backing, .{ .key = key_copy, .sym = sym });
    return .{ .symbol = sym };
}

fn symbolKeyFor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] != .symbol) {
        return vm.throwJsError("TypeError", "Symbol.keyFor requires a symbol");
    }
    const target = args[0].symbol;
    for (vm.symbol_registry.items) |entry| {
        if (entry.sym.id == target.id) {
            return .{ .string = try vm.heap.newString(entry.key) };
        }
    }
    return .undefined;
}

fn symbolToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .symbol) {
        return vm.throwJsError("TypeError", "Symbol.prototype.toString requires a symbol");
    }
    const formatted = try this_val.symbol.formatAlloc(vm.backing);
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn symbolValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .symbol) {
        return vm.throwJsError("TypeError", "Symbol.prototype.valueOf requires a symbol");
    }
    return this_val;
}

fn defaultSymbolIterator(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try vm.collectIterable(this_val);
    return try vm.makeArrayIterator(arr);
}

fn functionCall(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const recv = if (args.len > 0) args[0] else .undefined;
    const call_args = if (args.len > 1) args[1..] else &[_]Value{};
    return try vm.callValue(this_val, recv, call_args);
}

fn functionApply(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const recv = if (args.len > 0) args[0] else .undefined;
    if (args.len <= 1 or args[1].isNullish()) {
        return try vm.callValue(this_val, recv, &.{});
    }
    if (args[1] == .array) {
        return try vm.callValue(this_val, recv, args[1].array.items.items);
    }
    return vm.throwJsError("TypeError", "CreateListFromArrayLike called on non-object");
}
